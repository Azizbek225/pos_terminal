import 'package:drift/drift.dart';

import '../core/branch.dart';
import '../core/constants.dart';
import '../core/currency.dart';
import '../core/formatters.dart';
import '../core/security.dart';
import '../data/database.dart';
import '../data/repositories/customer_repository.dart';
import '../data/repositories/sale_repository.dart';
import '../data/repositories/settings_repository.dart';
import '../data/repositories/stats_repository.dart';
import '../data/repositories/stock_repository.dart';
import '../data/repositories/user_repository.dart';
import '../state/cart.dart';
import 'alert_service.dart';

class CheckoutException implements Exception {
  CheckoutException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Savdoni yakunlash: chek, qatorlar, ombor harakatlari, mavsumiy statistika
/// va alertlar — barchasi bitta atomar tranzaksiyada.
class CheckoutService {
  CheckoutService({
    required this.db,
    required this.settings,
    required this.stock,
    required this.sales,
    required this.stats,
    required this.users,
    required this.alerts,
    this.customers,
  });

  final AppDatabase db;
  final SettingsRepository settings;
  final StockRepository stock;
  final SaleRepository sales;
  final StatsRepository stats;
  final UserRepository users;
  final AlertService alerts;
  final CustomerRepository? customers;

  /// To'lov turini kiritilgan summalardan aniqlash.
  static PaymentType resolvePaymentType(PaymentInput p) {
    if (p.debt > 0) return PaymentType.debt;
    final parts = [p.cash > 0 || p.usd > 0, p.card > 0, p.transfer > 0].where((x) => x).length;
    if (parts > 1) return PaymentType.mixed;
    if (p.card > 0) return PaymentType.card;
    if (p.transfer > 0) return PaymentType.transfer;
    return PaymentType.cash;
  }

  /// Chegirma qoidalarini tekshirish:
  /// * Kassir/Omborchi — maksimal 20%.
  /// * 20% dan yuqori — faqat Admin (o'zi yoki tasdiqlovchi Admin).
  /// * Doimiy mijozning bazadagi skidkasi ([customerPercent]) — tasdiqsiz: uni
  ///   Admin oldindan belgilagan.
  /// * Savatda qo'lda tushirilgan narx ham shu 20% ga kiradi.
  void validateDiscount(CartState cart, User cashier, {double customerPercent = 0}) =>
      validateDiscountIn(cart, cashier, stock.branch.id, customerPercent: customerPercent);

  static void validateDiscountIn(CartState cart, User cashier, String branchId, {double customerPercent = 0}) {
    bool isAdmin(User u) => u.roleIn(branchId) == UserRole.admin;
    if (cart.discountPercentEquivalent > kAbsoluteMaxDiscountPercent) {
      throw CheckoutException("Chegirma 100% dan oshmasligi kerak");
    }
    if (isAdmin(cashier)) return;
    final approvers = [cart.discountApprovedBy, for (final l in cart.lines) l.priceApprovedBy];
    if (approvers.any((u) => u != null && !isAdmin(u))) {
      throw CheckoutException("Chegirma yoki narxni faqat Admin tasdiqlay oladi");
    }
    final fromCustomer = cart.discountFromCustomer &&
        cart.discountType == DiscountType.percent &&
        cart.discountValue <= customerPercent;
    if (cart.unapprovedConcessionPercent(includeDiscount: !fromCustomer) > kCashierMaxDiscountPercent + 0.0001) {
      throw CheckoutException(cart.lines.any((l) => l.priceChanged)
          ? "Narx va chegirma birga 20% dan oshdi — buni faqat Admin bera oladi"
          : "20% dan yuqori chegirmani faqat Admin bera oladi");
    }
  }

  Future<SaleWithItems> checkout({
    required CartState cart,
    required PaymentInput payment,
    required User cashier,
    String note = '',
  }) async {
    if (cart.isEmpty) throw CheckoutException("Savat bo'sh");
    if (cart.lines.any((l) => l.qty <= 0)) throw CheckoutException("Miqdor 0 dan katta bo'lishi kerak");
    if (cart.lines.any((l) => l.customPrice != null && l.customPrice! <= 0)) {
      throw CheckoutException("Narx 0 dan katta bo'lishi kerak");
    }
    final regular = cart.customer == null
        ? null
        : await (db.select(db.customers)..where((c) => c.id.equals(cart.customer!.id) & c.isDeleted.equals(false)))
            .getSingleOrNull();
    validateDiscount(cart, cashier, customerPercent: regular?.discountPercent ?? 0);

    final total = cart.total;
    if (payment.card + payment.transfer > total) {
      throw CheckoutException("Karta/o'tkazma summasi chek summasidan oshmasligi kerak");
    }
    if (payment.debt < 0 || payment.debt > total) throw CheckoutException("Qarz summasi noto'g'ri");
    if (payment.debt > 0 && (payment.customerId.isEmpty || customers == null)) {
      throw CheckoutException('Nasiya uchun mijozni tanlang');
    }
    if (payment.covered < total) {
      throw CheckoutException("To'lov yetarli emas");
    }
    if (payment.usd < 0) throw CheckoutException("Dollar summasi noto'g'ri");
    if (payment.usd > 0 && payment.usdRate <= 0) throw CheckoutException("Dollar kursi kiritilmagan");
    final change = payment.covered - total; // Qaytim naqddan (so'mda) beriladi
    if (change > payment.cash + payment.usdInSum) throw CheckoutException("Qaytim naqd summadan oshib ketdi");
    final customer = payment.debt > 0
        ? await (db.select(db.customers)..where((c) => c.id.equals(payment.customerId))).getSingleOrNull()
        : null;
    final usdDebt = customer != null && Currency.fromCode(customer.currency) == Currency.usd;
    if (usdDebt && payment.usdRate <= 0) {
      throw CheckoutException("Mijoz qarzi dollarda — avval dollar kursini kiriting");
    }

    final dev = await settings.deviceId();
    final now = Ids.nowMs();
    final saleId = Ids.newId();
    final discounts = cart.allocateDiscount();
    final costTotal = cart.lines.fold<int>(0, (s, l) => s + (l.qty * l.product.purchasePrice).round());

    late Sale sale;
    final items = <SaleItem>[];
    await db.transaction(() async {
      final receiptNo = await settings.nextReceiptNo();
      sale = Sale(
        id: saleId,
        receiptNo: receiptNo,
        cashierId: cashier.id,
        cashierName: cashier.fullName,
        subtotal: cart.subtotal,
        discountType: cart.discountType.name,
        discountValue: cart.discountValue,
        discountAmount: cart.discountAmount,
        discountApprovedBy: cart.discountApprovedBy?.id,
        total: total,
        paymentType: resolvePaymentType(payment).code,
        paidCash: payment.cash,
        paidCard: payment.card,
        paidTransfer: payment.transfer,
        changeAmount: change,
        itemCount: cart.itemCount,
        costTotal: costTotal,
        status: SaleStatus.completed.code,
        note: note,
        createdAt: now,
        updatedAt: now,
        version: 1,
        deviceId: dev,
        isDeleted: false,
        dirty: true,
        branchId: stock.branch.id,
        debtAmount: payment.debt,
        customerId: payment.debt > 0 ? payment.customerId : cart.customer?.id ?? payment.customerId,
        customerName: payment.debt > 0 && payment.customerName.isNotEmpty
            ? payment.customerName
            : cart.customerName.isNotEmpty
                ? cart.customerName
                : payment.customerName,
        customerCode: (payment.debt > 0 ? customer?.cardCode : cart.customer?.cardCode) ?? '',
        paidUsd: payment.usd,
        usdRate: payment.usdRate,
      );
      await db.into(db.sales).insert(sale);
      if (payment.debt > 0) {
        await customers!.addEntry(
          customerId: payment.customerId,
          kind: CustomerDebtKind.sale,
          // Dollar qarzli mijoz: so'm qarz kurs bo'yicha sentga o'tkaziladi.
          amount: usdDebt ? Money.sumToCents(payment.debt, payment.usdRate) : payment.debt,
          saleId: saleId,
          note: receiptNo,
          user: cashier,
          usdRate: payment.usdRate,
        );
      }

      for (var i = 0; i < cart.lines.length; i++) {
        final l = cart.lines[i];
        final item = SaleItem(
          id: Ids.newId(),
          saleId: saleId,
          productId: l.product.id,
          productName: l.product.shortName.isNotEmpty ? l.product.shortName : l.product.name,
          barcode: l.product.barcode,
          unit: l.product.unit,
          qty: l.qty,
          price: l.price,
          purchasePrice: l.product.purchasePrice,
          discountAmount: discounts[i],
          lineTotal: l.gross - discounts[i],
          createdAt: now + i, // tartibni saqlash uchun
          updatedAt: now,
          version: 1,
          deviceId: dev,
          isDeleted: false,
          dirty: true,
        );
        await db.into(db.saleItems).insert(item);
        items.add(item);
        await stats.addToSeasonal(
          productId: l.product.id,
          at: DateTime.fromMillisecondsSinceEpoch(now),
          qty: l.qty,
          revenue: item.lineTotal,
        );
      }

      await stock.addMovements(
        [
          for (final l in cart.lines)
            MovementInput(
              productId: l.product.id,
              type: MovementType.sale,
              qty: -l.qty,
              unitCost: l.product.purchasePrice,
              refId: saleId,
              note: sale.receiptNo,
            ),
        ],
        userId: cashier.id,
        userName: cashier.fullName,
      );

      for (final l in cart.lines.where((l) => l.priceChanged)) {
        await users.log(
            cashier,
            'cart_price_changed',
            '${sale.receiptNo}: ${l.product.name}, narx ${Fmt.money(l.product.salePrice)} → ${Fmt.money(l.price)}'
            '${l.priceApprovedBy != null ? ' (tasdiqladi: ${l.priceApprovedBy!.fullName})' : ''}');
      }
      if (cart.discountApprovedBy != null) {
        await users.log(cart.discountApprovedBy!, 'discount_approved',
            '${sale.receiptNo}: ${cart.discountPercentEquivalent.toStringAsFixed(1)}% (${cart.discountAmount} so\'m)');
      }
    });

    // Tranzaksiyadan keyin — alertlar (xatolik savdoni bekor qilmasligi kerak).
    try {
      await alerts.checkStock(cart.lines.map((l) => l.product.id));
      await alerts.checkAnomaly(sale);
    } catch (_) {}

    return SaleWithItems(sale, items);
  }

  /// Chekni to'liq qaytarish: tovarlar omborga qaytadi, statistika kamayadi.
  Future<void> refund(SaleWithItems s, User by, {String reason = ''}) async {
    if (by.roleIn(s.sale.branchId) != UserRole.admin) {
      throw CheckoutException('Qaytarishni faqat Admin amalga oshiradi');
    }
    if (s.sale.status == SaleStatus.refunded.code) {
      throw CheckoutException('Bu chek allaqachon qaytarilgan');
    }
    await db.transaction(() async {
      await sales.markRefunded(s.sale, by);
      if (s.sale.debtAmount > 0 && s.sale.customerId.isNotEmpty && customers != null) {
        // Nasiyaga yozilgan qism mijoz qarzidan chiqariladi — aynan daftarga
        // yozilgan summa (dollar qarzda — o'sha kursdagi sent).
        final rows = await (db.select(db.customerDebts)
              ..where((d) => d.saleId.equals(s.sale.id) & d.kind.equals(CustomerDebtKind.sale.code) & d.isDeleted.equals(false)))
            .get();
        final written = rows.isEmpty ? s.sale.debtAmount : rows.fold<int>(0, (a, d) => a + d.amount);
        await customers!.addEntry(
          customerId: s.sale.customerId,
          kind: CustomerDebtKind.refund,
          amount: -written,
          usdRate: rows.isEmpty ? 0 : rows.first.usdRate,
          saleId: s.sale.id,
          note: s.sale.receiptNo,
          user: by,
          branchId: s.sale.branchId,
        );
      }
      await stock.addMovements(
        [
          for (final i in s.items)
            MovementInput(
              productId: i.productId,
              type: MovementType.customerReturn,
              qty: i.qty,
              unitCost: i.purchasePrice,
              refId: s.sale.id,
              note: '${s.sale.receiptNo} ${reason.isEmpty ? '' : '— $reason'}',
            ),
        ],
        userId: by.id,
        userName: by.fullName,
        branchId: s.sale.branchId,
      );
      final at = DateTime.fromMillisecondsSinceEpoch(s.sale.createdAt);
      for (final i in s.items) {
        await stats.addToSeasonal(productId: i.productId, at: at, qty: -i.qty, revenue: -i.lineTotal, saleCount: -1);
      }
      await users.log(by, 'refund', '${s.sale.receiptNo}: ${s.sale.total} so\'m. $reason');
    });
    try {
      await alerts.checkStock(s.items.map((i) => i.productId));
    } catch (_) {}
  }
}
