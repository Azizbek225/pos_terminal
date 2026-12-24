import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants.dart';
import '../../../core/formatters.dart';
import '../../../data/database.dart';
import '../../../state/cart.dart';
import '../../../state/providers.dart';
import 'admin_approval_dialog.dart';

/// Bundan katta narx — xato (masalan maydonga shtrix-kod skanerlangan).
const _maxPrice = 1000000000;

/// Savatdagi tovar narxini faqat shu chek uchun o'zgartirish.
/// Kassir narxni 20% gacha tushira oladi, undan ko'pi — Admin tasdig'i bilan.
Future<void> showCartPriceDialog(BuildContext context, WidgetRef ref, CartLine line) =>
    showDialog<void>(context: context, builder: (_) => _CartPriceDialog(line: line));

class _CartPriceDialog extends ConsumerStatefulWidget {
  const _CartPriceDialog({required this.line});
  final CartLine line;

  @override
  ConsumerState<_CartPriceDialog> createState() => _CartPriceDialogState();
}

class _CartPriceDialogState extends ConsumerState<_CartPriceDialog> {
  late final TextEditingController _price;
  String? _error;

  Product get _product => widget.line.product;

  @override
  void initState() {
    super.initState();
    final text = '${widget.line.price}';
    // Matn belgilangan holda ochiladi — yangi narx darhol yoziladi.
    _price = TextEditingController.fromValue(
      TextEditingValue(text: text, selection: TextSelection(baseOffset: 0, extentOffset: text.length)),
    );
  }

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  int? get _parsed => Fmt.parseNum(_price.text)?.round();

  CartLine _changed(int price, {User? approvedBy}) => widget.line.withPrice(price, approvedBy: approvedBy);

  /// Tasdiq talab qiladigan foiz: shu qatorning o'zi yoki chek chegirmasi bilan birga.
  double _concessionOf(int price) {
    final cart = ref.read(cartProvider);
    final line = _changed(price);
    if (line.markdown <= 0) return 0;
    final withLine = cart.copyWith(
      lines: [for (final l in cart.lines) l.product.id == _product.id ? line : l],
    );
    final total = withLine.unapprovedConcessionPercent(includeDiscount: !cart.discountFromCustomer);
    return total > line.markdownPercent ? total : line.markdownPercent;
  }

  bool _overLimit(int price) => _concessionOf(price) > kCashierMaxDiscountPercent + 0.0001;

  Future<void> _apply() async {
    final price = _parsed;
    if (price == null || price <= 0) {
      setState(() => _error = "Narx 0 dan katta bo'lishi kerak");
      return;
    }
    if (price > _maxPrice) {
      setState(() => _error = 'Narx juda katta');
      return;
    }
    if (price == widget.line.price) {
      Navigator.pop(context);
      return;
    }
    User? approvedBy;
    if (_overLimit(price)) {
      approvedBy = ref.read(currentRoleProvider) == UserRole.admin
          ? ref.read(authProvider)
          : await requestAdminApproval(
              context,
              ref,
              reason: '${_product.name}: ${Fmt.money(_product.salePrice)} → ${Fmt.money(price)}. '
                  "20% dan ko'p arzonlashtirishni faqat Admin tasdiqlaydi.",
            );
      if (approvedBy == null || !mounted) return;
    }
    ref.read(cartProvider.notifier).setPrice(_product.id, price, approvedBy: approvedBy);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final price = _parsed ?? 0;
    final valid = price > 0 && price <= _maxPrice;
    final base = _product.salePrice;
    final diff = price - base;
    return AlertDialog(
      scrollable: true, // telefonda klaviatura ochiq bo'lsa ham sig'adi
      title: Text('Narx — ${_product.name}', maxLines: 2, overflow: TextOverflow.ellipsis),
      content: SizedBox(
        width: 380,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: _price,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9 ]'))],
            decoration: InputDecoration(
              labelText: 'Yangi narx',
              suffixText: "so'm / ${_product.unit}",
              errorText: _error,
            ),
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) => _apply(),
          ),
          const SizedBox(height: 12),
          Text('Asl narx: ${Fmt.money(base)}'),
          if (valid && diff != 0 && base > 0)
            Text(
              '${diff < 0 ? 'Arzonroq' : 'Qimmatroq'}: ${Fmt.money(diff.abs())} '
              '(${(diff.abs() * 100 / base).toStringAsFixed(1)}%)',
            ),
          if (valid)
            Text(
              '${Fmt.qty(widget.line.qty)} ${_product.unit} = ${Fmt.money(_changed(price).gross)}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          const SizedBox(height: 8),
          Text("Faqat shu chek uchun. Tovarning bazadagi narxi o'zgarmaydi.", style: theme.textTheme.bodySmall),
          if (valid && _overLimit(price) && ref.watch(currentRoleProvider) != UserRole.admin)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text("20% dan ko'p — Admin tasdig'i talab qilinadi",
                  style: TextStyle(color: theme.colorScheme.error)),
            ),
        ]),
      ),
      actions: [
        if (widget.line.priceChanged)
          TextButton(
            onPressed: () {
              ref.read(cartProvider.notifier).setPrice(_product.id, null);
              Navigator.pop(context);
            },
            child: const Text('Asl narxga qaytarish'),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Bekor qilish')),
        FilledButton(onPressed: _apply, child: const Text("Qo'llash")),
      ],
    );
  }
}
