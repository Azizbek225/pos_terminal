import 'package:drift/drift.dart';

import '../../core/branch.dart';
import '../../core/constants.dart';
import '../../core/currency.dart';
import '../../core/formatters.dart';
import '../../core/security.dart';
import '../database.dart';
import 'activity_repository.dart';

/// Mijoz va uning qarzi (joriy filialda).
class CustomerBalance {
  const CustomerBalance({required this.customer, required this.debt, this.lastAt, this.saleCount = 0});
  final Customer customer;

  /// Musbat — mijoz bizga qarz; manfiy — oldindan to'lagan (avans).
  /// Mijoz valyutasida: so'm yoki sent ([currency]).
  final int debt;
  String get currency => customer.currency;
  final int? lastAt;
  final int saleCount;
}

class CustomerDebtSummary {
  const CustomerDebtSummary({
    this.totalDebt = 0,
    this.debtorCount = 0,
    this.paidToday = 0,
    this.debtToday = 0,
    this.totalDebtUsd = 0,
  });

  /// So'mdagi qarzlar (so'm hisobli mijozlar). Dollar qarzlar — [totalDebtUsd] (sentda).
  final int totalDebt;
  final int totalDebtUsd;
  final int debtorCount;
  final int paidToday;
  final int debtToday;
}

/// Mijoz qarzi daftari qatori (keyingi qoldiq bilan).
class CustomerLedgerEntry {
  const CustomerLedgerEntry(this.entry, this.balance, {this.receiptNo = ''});
  final CustomerDebt entry;
  final int balance;
  final String receiptNo;
  CustomerDebtKind get kind => CustomerDebtKind.fromCode(entry.kind);
}

class CustomerException implements Exception {
  CustomerException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Mijozlar (umumiy) va ularning nasiya qarzlari (har bir filialda alohida).
class CustomerRepository {
  CustomerRepository(this.db, this.deviceId, {BranchContext? branch, this.activity})
    : branch = branch ?? BranchContext();

  final AppDatabase db;
  final Future<String> Function() deviceId;
  final BranchContext branch;
  final ActivityRepository? activity;

  // --------------------------------------------------------------------------
  //  Mijozlar
  // --------------------------------------------------------------------------

  Stream<List<Customer>> watchCustomers() {
    final q = db.select(db.customers)
      ..where((c) => c.isDeleted.equals(false))
      ..orderBy([(c) => OrderingTerm.asc(c.name.collate(Collate.noCase))]);
    return q.watch();
  }

  Stream<Customer?> watchCustomer(String id) =>
      (db.select(db.customers)..where((c) => c.id.equals(id))).watchSingleOrNull();

  Future<Customer?> byId(String id) =>
      (db.select(db.customers)..where((c) => c.id.equals(id) & c.isDeleted.equals(false))).getSingleOrNull();

  /// Mijozni ID raqami (brelok shtrix-kodi) bo'yicha topish.
  Future<Customer?> findByCode(String code) {
    final c = code.trim();
    if (c.isEmpty) return Future.value();
    final q = db.select(db.customers)
      ..where((t) => t.isDeleted.equals(false) & t.isActive.equals(true) & t.cardCode.upper().equals(c.toUpperCase()))
      ..orderBy([(t) => OrderingTerm.asc(t.createdAt)])
      ..limit(1);
    return q.getSingleOrNull();
  }

  /// [cardCode] va [discountPercent] null — o'zgarmaydi. Kassir berishi mumkin
  /// bo'lgandan ([kCashierMaxDiscountPercent]) yuqori skidkani faqat Admin
  /// belgilaydi ([byAdmin]).
  Future<Customer> save({
    String? id,
    required String name,
    String phone = '',
    String address = '',
    String note = '',
    String? currency,
    String? cardCode,
    double? discountPercent,
    bool byAdmin = false,
  }) async {
    final n = name.trim();
    if (n.isEmpty) throw CustomerException('Mijoz ismini kiriting');
    final old = id == null ? null : await (db.select(db.customers)..where((c) => c.id.equals(id))).getSingleOrNull();
    final code = cardCode?.trim();
    if (code != null && code.isNotEmpty) await _checkCode(code, id);
    if (discountPercent != null) {
      if (discountPercent < 0 || discountPercent > kAbsoluteMaxDiscountPercent) {
        throw CustomerException("Skidka 0 dan 100% gacha bo'lishi kerak");
      }
      if (discountPercent > kCashierMaxDiscountPercent && !byAdmin && discountPercent != old?.discountPercent) {
        throw CustomerException('20% dan yuqori skidkani faqat Admin belgilaydi');
      }
    }
    if (id != null && currency != null) {
      if (old != null && old.currency != currency && await hasEntries(id)) {
        throw CustomerException("Daftarida yozuv bor mijozning valyutasini o'zgartirib bo'lmaydi");
      }
    }
    final now = Ids.nowMs();
    final dev = await deviceId();
    final cid = id ?? Ids.newId();
    if (id == null) {
      await db.into(db.customers).insert(CustomersCompanion.insert(
            id: cid,
            name: n,
            phone: Value(phone.trim()),
            address: Value(address.trim()),
            note: Value(note.trim()),
            currency: Value(currency ?? Currency.uzs.code),
            cardCode: Value(code ?? ''),
            discountPercent: Value(discountPercent ?? 0),
            createdAt: now,
            updatedAt: now,
            deviceId: Value(dev),
          ));
      await activity?.log('customer_saved', details: n, refId: cid, global: true);
    } else {
      await (db.update(db.customers)..where((c) => c.id.equals(id))).write(CustomersCompanion(
        name: Value(n),
        phone: Value(phone.trim()),
        address: Value(address.trim()),
        note: Value(note.trim()),
        currency: currency == null ? const Value.absent() : Value(currency),
        cardCode: Value.absentIfNull(code),
        discountPercent: Value.absentIfNull(discountPercent),
        updatedAt: Value(now),
        deviceId: Value(dev),
        dirty: const Value(true),
      ));
    }
    return (await (db.select(db.customers)..where((c) => c.id.equals(cid))).getSingle());
  }

  /// Kod boshqa mijozda yoki tovarda bo'lmasligi kerak: skanerda adashmaslik uchun.
  Future<void> _checkCode(String code, String? id) async {
    final other = await (db.select(db.customers)
          ..where((c) =>
              c.isDeleted.equals(false) &
              c.cardCode.upper().equals(code.toUpperCase()) &
              (id == null ? const Constant(true) : c.id.equals(id).not()))
          ..limit(1))
        .getSingleOrNull();
    if (other != null) throw CustomerException('Bu ID raqam boshqa mijozga berilgan: ${other.name}');
    final product = await (db.select(db.products)
          ..where((p) =>
              p.isDeleted.equals(false) & (p.barcode.equals(code) | p.barcode2.equals(code) | p.sku.equals(code)))
          ..limit(1))
        .getSingleOrNull();
    if (product != null) throw CustomerException('Bu kod tovarga tegishli: ${product.name}');
  }

  /// O'chirish (faqat qarzi bo'lmasa).
  Future<void> delete(String id) async {
    if (await debtOf(id) != 0) throw CustomerException("Qarzi yopilmagan mijozni o'chirib bo'lmaydi");
    await (db.update(db.customers)..where((c) => c.id.equals(id))).write(CustomersCompanion(
      isDeleted: const Value(true),
      updatedAt: Value(Ids.nowMs()),
      deviceId: Value(await deviceId()),
      dirty: const Value(true),
    ));
  }

  // --------------------------------------------------------------------------
  //  Qarz va to'lovlar
  // --------------------------------------------------------------------------

  /// Mijoz daftarida (istalgan filialda) yozuv bormi.
  Future<bool> hasEntries(String customerId) async {
    final r = await db.customSelect(
      'SELECT 1 FROM customer_debts WHERE customer_id = ? AND is_deleted = 0 LIMIT 1',
      variables: [Variable.withString(customerId)],
    ).get();
    return r.isNotEmpty;
  }

  Future<int> debtOf(String customerId, {String? branchId}) async {
    final r = await db.customSelect(
      'SELECT COALESCE(SUM(amount), 0) d FROM customer_debts WHERE customer_id = ? AND branch_id = ? AND is_deleted = 0',
      variables: [Variable.withString(customerId), Variable.withString(branchId ?? branch.id)],
    ).getSingle();
    return r.read<int>('d');
  }

  Stream<int> watchDebt(String customerId) => watchInBranch(
        branch,
        (b) => db.customSelect(
          'SELECT COALESCE(SUM(amount), 0) d FROM customer_debts WHERE customer_id = ? AND branch_id = ? AND is_deleted = 0',
          variables: [Variable.withString(customerId), Variable.withString(b)],
          readsFrom: {db.customerDebts},
        ).watchSingle().map((r) => r.read<int>('d')),
      );

  /// Daftarga yozuv qo'shish (savdo tranzaksiyasi ichidan ham chaqiriladi).
  Future<CustomerDebt> addEntry({
    required String customerId,
    required CustomerDebtKind kind,
    required int amount,
    String saleId = '',
    String method = '',
    String note = '',
    User? user,
    String? branchId,
    int usdRate = 0,
  }) async {
    final now = Ids.nowMs();
    final e = CustomerDebt(
      id: Ids.newId(),
      customerId: customerId,
      kind: kind.code,
      amount: amount,
      saleId: saleId,
      method: method,
      note: note.trim(),
      userId: user?.id ?? '',
      userName: user?.fullName ?? '',
      branchId: branchId ?? branch.id,
      createdAt: now,
      updatedAt: now,
      version: 1,
      deviceId: await deviceId(),
      isDeleted: false,
      dirty: true,
      usdRate: usdRate,
    );
    await db.into(db.customerDebts).insert(e);
    return e;
  }

  /// Mijozdan qarz to'lovini qabul qilish. [amount] — mijoz valyutasida
  /// (so'm yoki sent). Dollar qarzga so'm bilan to'lansa — chaqiruvchi kurs
  /// bo'yicha o'tkazadi va [note] ga yozadi.
  Future<void> addPayment(String customerId, int amount,
      {String method = 'cash', String note = '', User? user, int usdRate = 0}) async {
    if (amount <= 0) throw CustomerException("To'lov summasi 0 dan katta bo'lishi kerak");
    await addEntry(
        customerId: customerId,
        kind: CustomerDebtKind.payment,
        amount: -amount,
        method: method,
        note: note,
        user: user,
        usdRate: usdRate);
    final (name, cur) = await _nameCur(customerId);
    await activity?.log('customer_payment', details: '$name: ${Money.fmt(amount, cur)}', refId: customerId, user: user);
  }

  /// Qo'lda qarz yozish (masalan, daftardagi eski qarzni kiritish). [amount] — mijoz valyutasida.
  Future<void> addManualDebt(String customerId, int amount, {String note = '', User? user, int usdRate = 0}) async {
    if (amount <= 0) throw CustomerException("Qarz summasi 0 dan katta bo'lishi kerak");
    await addEntry(
        customerId: customerId, kind: CustomerDebtKind.manual, amount: amount, note: note, user: user, usdRate: usdRate);
    final (name, cur) = await _nameCur(customerId);
    await activity?.log('customer_debt', details: '$name: ${Money.fmt(amount, cur)}', refId: customerId, user: user);
  }

  /// Xato kiritilgan to'lov yoki qo'lda yozilgan qarzni bekor qilish.
  Future<void> deleteEntry(String id) async {
    final e = await (db.select(db.customerDebts)..where((d) => d.id.equals(id))).getSingleOrNull();
    if (e == null) return;
    if (e.kind == CustomerDebtKind.sale.code || e.kind == CustomerDebtKind.refund.code) {
      throw CustomerException("Nasiya savdoni chekni qaytarish orqali bekor qiling");
    }
    await (db.update(db.customerDebts)..where((d) => d.id.equals(id))).write(CustomerDebtsCompanion(
      isDeleted: const Value(true),
      updatedAt: Value(Ids.nowMs()),
      deviceId: Value(await deviceId()),
      dirty: const Value(true),
    ));
  }

  Future<(String, String)> _nameCur(String id) async {
    final c = await (db.select(db.customers)..where((c) => c.id.equals(id))).getSingleOrNull();
    return (c?.name ?? '', c?.currency ?? Currency.uzs.code);
  }

  /// Mijoz daftari: eng yangisi tepada, har qatordan keyingi qoldiq bilan.
  Stream<List<CustomerLedgerEntry>> watchLedger(String customerId) => watchInBranch(
        branch,
        (b) => db.customSelect(
          'SELECT d.*, COALESCE(s.receipt_no, \'\') receipt_no FROM customer_debts d '
          'LEFT JOIN sales s ON s.id = d.sale_id '
          'WHERE d.customer_id = ? AND d.branch_id = ? AND d.is_deleted = 0 ORDER BY d.created_at',
          variables: [Variable.withString(customerId), Variable.withString(b)],
          readsFrom: {db.customerDebts, db.sales},
        ).watch().map((rows) {
          var bal = 0;
          final out = <CustomerLedgerEntry>[];
          for (final r in rows) {
            final e = db.customerDebts.map(r.data);
            bal += e.amount;
            out.add(CustomerLedgerEntry(e, bal, receiptNo: r.read<String>('receipt_no')));
          }
          return out.reversed.toList();
        }),
      );

  Stream<List<CustomerBalance>> watchBalances() => watchInBranch(
        branch,
        (b) => db.customSelect(
          'SELECT c.*, COALESCE(x.debt, 0) debt, x.last_at, COALESCE(x.sales, 0) sales FROM customers c '
          'LEFT JOIN (SELECT customer_id, SUM(amount) debt, MAX(created_at) last_at, '
          "SUM(CASE WHEN kind = 'sale' THEN 1 ELSE 0 END) sales FROM customer_debts "
          'WHERE branch_id = ? AND is_deleted = 0 GROUP BY customer_id) x ON x.customer_id = c.id '
          'WHERE c.is_deleted = 0 ORDER BY debt DESC, c.name COLLATE NOCASE',
          variables: [Variable.withString(b)],
          readsFrom: {db.customers, db.customerDebts},
        ).watch().map((rows) => [
              for (final r in rows)
                CustomerBalance(
                  customer: db.customers.map(r.data),
                  debt: r.read<int>('debt'),
                  lastAt: r.read<int?>('last_at'),
                  saleCount: r.read<int>('sales'),
                ),
            ]),
      );

  Stream<CustomerDebtSummary> watchSummary() => watchInBranch(branch, summaryOf);

  /// Istalgan filialning nasiya ko'rsatkichlari (monitoring uchun).
  Stream<CustomerDebtSummary> summaryOf(String b) {
    final today = DayRange.today();
    // Dollar hisobli mijozlarning daftari sentda: so'm ko'rsatkichlariga
    // qo'shilmaydi. Bugungi nasiya savdo esa chekdan (so'mda) olinadi.
    const usdIds = "(SELECT id FROM customers WHERE currency = 'USD')";
    return db.customSelect(
      "SELECT COALESCE(SUM(CASE WHEN debt > 0 AND cur <> 'USD' THEN debt ELSE 0 END), 0) total, "
      "COALESCE(SUM(CASE WHEN debt > 0 AND cur = 'USD' THEN debt ELSE 0 END), 0) total_usd, "
      'COALESCE(SUM(CASE WHEN debt > 0 THEN 1 ELSE 0 END), 0) debtors, '
      '(SELECT COALESCE(-SUM(amount), 0) FROM customer_debts WHERE branch_id = ?1 AND is_deleted = 0 '
      "AND kind = 'payment' AND created_at >= ?2 AND created_at < ?3 AND customer_id NOT IN $usdIds) paid_today, "
      '(SELECT COALESCE(SUM(debt_amount), 0) FROM sales WHERE branch_id = ?1 AND is_deleted = 0 '
      "AND status = 'completed' AND created_at >= ?2 AND created_at < ?3) debt_today "
      "FROM (SELECT d.customer_id, SUM(d.amount) debt, COALESCE(MAX(c.currency), 'UZS') cur FROM customer_debts d "
      'LEFT JOIN customers c ON c.id = d.customer_id WHERE d.branch_id = ?1 AND d.is_deleted = 0 '
      'GROUP BY d.customer_id)',
      variables: [Variable.withString(b), Variable.withInt(today.fromMs), Variable.withInt(today.toMs)],
      readsFrom: {db.customerDebts, db.customers, db.sales},
    ).watchSingle().map((r) => CustomerDebtSummary(
          totalDebt: r.read<int>('total'),
          totalDebtUsd: r.read<int>('total_usd'),
          debtorCount: r.read<int>('debtors'),
          paidToday: r.read<int>('paid_today'),
          debtToday: r.read<int>('debt_today'),
        ));
  }
}
