import '../data/database.dart';

/// Chegirma turi.
enum DiscountType { none, percent, amount }

/// Savatdagi bitta qator.
class CartLine {
  const CartLine({required this.product, required this.qty, this.customPrice, this.priceApprovedBy});

  final Product product;
  final double qty;

  /// Shu chek uchun qo'lda qo'yilgan narx (null — tovarning o'z narxi).
  /// Bazadagi tovar narxi o'zgarmaydi.
  final int? customPrice;

  /// Narxni 20% dan ko'p tushirishni tasdiqlagan Admin.
  final User? priceApprovedBy;

  int get price => customPrice ?? product.salePrice;

  bool get priceChanged => price != product.salePrice;

  /// Qo'lda tushirilgan qism (so'm, yaxlitlanmagan); narx oshirilgan bo'lsa 0.
  double get markdown => price < product.salePrice ? qty * (product.salePrice - price) : 0;

  double get markdownPercent =>
      price < product.salePrice ? (product.salePrice - price) * 100 / product.salePrice : 0;

  /// Qator summasi (chegirmasiz), so'mga yaxlitlangan.
  int get gross => (qty * price).round();

  CartLine copyWith({double? qty, Product? product}) => CartLine(
        product: product ?? this.product,
        qty: qty ?? this.qty,
        customPrice: customPrice,
        priceApprovedBy: priceApprovedBy,
      );

  /// Yangi narx (null — tovarning o'z narxiga qaytarish).
  CartLine withPrice(int? price, {User? approvedBy}) =>
      CartLine(product: product, qty: qty, customPrice: price, priceApprovedBy: price == null ? null : approvedBy);
}

/// Savat holati — o'zgarmas (immutable) obyekt; har o'zgarishda yangisi yaratiladi.
class CartState {
  const CartState({
    this.lines = const [],
    this.discountType = DiscountType.none,
    this.discountValue = 0,
    this.discountApprovedBy,
    this.customer,
    this.customerText = '',
    this.discountFromCustomer = false,
  });

  /// Doimiy mijoz (bazadan: brelok, ID raqam yoki ism bo'yicha topilgan).
  final Customer? customer;

  /// Bazada yo'q mijozning qo'lda yozilgan ism familiyasi — faqat chek uchun.
  final String customerText;

  /// Joriy chegirma mijozning doimiy skidkasidan kelganmi (qo'lda emas).
  final bool discountFromCustomer;

  /// Chekda chiqadigan ism familiya.
  String get customerName => customer?.name ?? customerText.trim();

  final List<CartLine> lines;
  final DiscountType discountType;

  /// Foiz (1..100) yoki summa (so'm).
  final double discountValue;

  /// 20% dan yuqori chegirmani tasdiqlagan Admin.
  final User? discountApprovedBy;

  bool get isEmpty => lines.isEmpty;

  int get subtotal => lines.fold(0, (s, l) => s + l.gross);

  double get itemCount => lines.fold(0.0, (s, l) => s + l.qty);

  int get discountAmount {
    final sub = subtotal;
    if (sub <= 0) return 0;
    switch (discountType) {
      case DiscountType.none:
        return 0;
      case DiscountType.percent:
        return (sub * discountValue / 100).round().clamp(0, sub);
      case DiscountType.amount:
        return discountValue.round().clamp(0, sub);
    }
  }

  /// Chegirmaning foizdagi ekvivalenti (summa chegirmasi uchun ham) —
  /// rol cheklovini tekshirishda ishlatiladi.
  double get discountPercentEquivalent {
    final sub = subtotal;
    if (sub <= 0) return 0;
    return discountAmount * 100 / sub;
  }

  /// Admin tasdiqlamagan jami yon berish foizi: qo'lda tushirilgan narxlar va
  /// chek chegirmasi birga. Kassirning 20% cheklovi shu bo'yicha tekshiriladi —
  /// aks holda narx va chegirma ustma-ust qo'yilib, cheklov aylanib o'tilardi.
  double unapprovedConcessionPercent({bool includeDiscount = true}) {
    final markdown = lines.fold(0.0, (s, l) => l.priceApprovedBy == null ? s + l.markdown : s);
    final base = subtotal + markdown;
    if (base <= 0) return 0;
    final discount = includeDiscount && discountApprovedBy == null ? discountAmount : 0;
    return (markdown + discount) * 100 / base;
  }

  int get total => subtotal - discountAmount;

  /// Chek chegirmasini qatorlarga proporsional taqsimlash
  /// (qoldiq oxirgi qatorga qo'shiladi — yig'indi aniq mos keladi).
  List<int> allocateDiscount() {
    final d = discountAmount;
    final sub = subtotal;
    if (d == 0 || sub == 0) return List.filled(lines.length, 0);
    final result = <int>[];
    var used = 0;
    for (var i = 0; i < lines.length; i++) {
      if (i == lines.length - 1) {
        result.add(d - used);
      } else {
        final part = (d * lines[i].gross / sub).floor();
        result.add(part);
        used += part;
      }
    }
    return result;
  }

  CartState copyWith({
    List<CartLine>? lines,
    DiscountType? discountType,
    double? discountValue,
    User? Function()? discountApprovedBy,
    Customer? Function()? customer,
    String? customerText,
    bool? discountFromCustomer,
  }) =>
      CartState(
        lines: lines ?? this.lines,
        discountType: discountType ?? this.discountType,
        discountValue: discountValue ?? this.discountValue,
        discountApprovedBy: discountApprovedBy != null ? discountApprovedBy() : this.discountApprovedBy,
        customer: customer != null ? customer() : this.customer,
        customerText: customerText ?? this.customerText,
        discountFromCustomer: discountFromCustomer ?? this.discountFromCustomer,
      );
}

/// To'lov ma'lumoti.
class PaymentInput {
  const PaymentInput({
    this.cash = 0,
    this.card = 0,
    this.transfer = 0,
    this.debt = 0,
    this.usd = 0,
    this.usdRate = 0,
    this.customerId = '',
    this.customerName = '',
  });

  final int cash;
  final int card;
  final int transfer;

  /// Nasiya: mijoz qarziga yoziladigan qism (so'mda; dollar qarzli mijozga
  /// kurs bo'yicha dollarga o'tkaziladi).
  final int debt;

  /// Mijoz bergan dollar (naqd) va kurs (so'm/$).
  final double usd;
  final int usdRate;
  final String customerId;
  final String customerName;

  /// Dollarning so'mdagi qiymati.
  int get usdInSum => usd <= 0 || usdRate <= 0 ? 0 : (usd * usdRate).round();

  int get totalPaid => cash + card + transfer + usdInSum;

  /// To'langan + qarzga yozilgan.
  int get covered => totalPaid + debt;
}
