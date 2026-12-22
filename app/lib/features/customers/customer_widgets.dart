import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import '../../core/currency.dart';
import '../../core/formatters.dart';
import '../../data/database.dart';
import '../../services/scanner/barcode_listener.dart';
import '../../services/scanner/camera_scanner.dart';
import '../../state/providers.dart';
import '../shell/common_widgets.dart';

/// Yangi mijoz qo'shish yoki tahrirlash. Qaytaradi: saqlangan mijoz.
Future<Customer?> showCustomerForm(BuildContext context, WidgetRef ref,
    {Customer? customer, String name = '', String code = ''}) {
  return showDialog<Customer>(
      context: context, builder: (_) => _CustomerForm(customer: customer, initialName: name, initialCode: code));
}

class _CustomerForm extends ConsumerStatefulWidget {
  const _CustomerForm({this.customer, this.initialName = '', this.initialCode = ''});
  final Customer? customer;
  final String initialName;
  final String initialCode;

  @override
  ConsumerState<_CustomerForm> createState() => _CustomerFormState();
}

class _CustomerFormState extends ConsumerState<_CustomerForm> {
  late final _name = TextEditingController(text: widget.customer?.name ?? widget.initialName);
  late final _code = TextEditingController(text: widget.customer?.cardCode ?? widget.initialCode);
  late final _discount = TextEditingController(
      text: (widget.customer?.discountPercent ?? 0) > 0 ? Fmt.qty(widget.customer!.discountPercent) : '');
  late final _phone = TextEditingController(text: widget.customer?.phone ?? '');
  late final _address = TextEditingController(text: widget.customer?.address ?? '');
  late final _note = TextEditingController(text: widget.customer?.note ?? '');
  late String _currency = widget.customer?.currency ?? Currency.uzs.code;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    _discount.dispose();
    _phone.dispose();
    _address.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final discount = _discount.text.trim().isEmpty ? 0.0 : Fmt.parseNum(_discount.text);
    if (discount == null) {
      setState(() => _error = "Skidka foizi noto'g'ri");
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final c = await ref.read(customerRepoProvider).save(
            id: widget.customer?.id,
            name: _name.text,
            phone: _phone.text,
            address: _address.text,
            note: _note.text,
            currency: _currency,
            cardCode: _code.text,
            discountPercent: discount,
            byAdmin: ref.read(currentRoleProvider) == UserRole.admin,
          );
      ref.read(syncServiceProvider).requestSync();
      if (mounted) Navigator.pop(context, c);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // Brelok istalgan paytda skanerlansa — kod ID maydoniga tushadi.
  @override
  Widget build(BuildContext context) => BarcodeKeyboardListener(
        captureInTextFields: true,
        onBarcode: (code) => setState(() => _code.text = code),
        child: _dialog(context),
      );

  Widget _dialog(BuildContext context) {
    return AlertDialog(
      title: Text(widget.customer == null ? 'Yangi mijoz' : 'Mijozni tahrirlash'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(top: 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: _name,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Ism familiya', prefixIcon: Icon(Icons.person_outline)),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _code,
              decoration: InputDecoration(
                labelText: 'ID raqam / brelok kodi (ixtiyoriy)',
                helperText: "Brelokni skanerlang yoki raqamni qo'lda yozing",
                prefixIcon: const Icon(Icons.badge_outlined),
                suffixIcon: cameraScanSupported
                    ? IconButton(
                        tooltip: 'Kamera bilan skanerlash',
                        icon: const Icon(Icons.qr_code_scanner),
                        onPressed: () async {
                          final code = await scanWithCamera(context, title: 'Mijoz brelokini skanerlash');
                          if (code != null && mounted) setState(() => _code.text = code);
                        },
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _discount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
              decoration: const InputDecoration(
                labelText: 'Doimiy skidka (ixtiyoriy)',
                suffixText: '%',
                prefixIcon: Icon(Icons.percent),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Telefon', prefixIcon: Icon(Icons.phone_outlined)),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _address,
              decoration: const InputDecoration(labelText: 'Manzil (ixtiyoriy)', prefixIcon: Icon(Icons.home_outlined)),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _note,
              decoration: const InputDecoration(labelText: 'Izoh (ixtiyoriy)', prefixIcon: Icon(Icons.notes)),
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 12, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              const Text('Qarz valyutasi:'),
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: Currency.uzs.code, label: const Text("So'm")),
                  ButtonSegment(value: Currency.usd.code, label: const Text(r'Dollar ($)')),
                ],
                selected: {_currency},
                onSelectionChanged: (v) => setState(() => _currency = v.first),
              ),
            ]),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Bekor qilish')),
        FilledButton(onPressed: _saving ? null : _save, child: const Text('Saqlash')),
      ],
    );
  }
}

/// Mijozni tanlash: ism, telefon, ID raqam yoki brelok bo'yicha (+ yangi mijoz).
///
/// Bazada yo'q mijozning ismini ham yozish mumkin ([onText]) — u faqat chekda
/// chiqadi. USB skanerni oynaning o'zi tinglaydi, [unknownCode] — skanerlangan,
/// lekin bazada topilmagan kod.
class CustomerPicker extends ConsumerStatefulWidget {
  const CustomerPicker({
    super.key,
    required this.selected,
    required this.onChanged,
    required this.onText,
    required this.onCode,
    this.text = '',
    this.unknownCode,
  });
  final Customer? selected;
  final ValueChanged<Customer?> onChanged;

  /// Qo'lda yozilgan ism (bazadan tanlanmagan).
  final String text;
  final ValueChanged<String> onText;

  /// Kamera bilan o'qilgan kod.
  final ValueChanged<String> onCode;
  final String? unknownCode;

  @override
  ConsumerState<CustomerPicker> createState() => _CustomerPickerState();
}

class _CustomerPickerState extends ConsumerState<CustomerPicker> {
  late final _controller = TextEditingController(text: widget.text);
  final _focus = FocusNode();

  /// Ro'yxatda strelka bilan yurilgan: Enter belgilangan mijozni tanlaydi.
  bool _arrowed = false;

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  static bool _isNumber(String s) => RegExp(r'^[0-9]+$').hasMatch(s);

  void _select(Customer? c) {
    _controller.clear();
    widget.onChanged(c);
  }

  Future<void> _create({String? code}) async {
    final typed = _controller.text.trim();
    final number = _isNumber(typed);
    final c = await showCustomerForm(context, ref, name: number ? '' : typed, code: code ?? (number ? typed : ''));
    if (c != null && mounted) _select(c);
  }

  /// Enter: strelka bilan belgilangan yoki aynan mos (ID, telefon, ism) mijoz
  /// tanlanadi; aks holda yozilgan ism o'zicha qoladi.
  void _submit(List<Customer> all, VoidCallback pickHighlighted) {
    if (_arrowed) {
      pickHighlighted();
      return;
    }
    final q = _controller.text.trim().toLowerCase();
    if (q.isEmpty) return;
    final exact = all.where((c) => c.cardCode.toLowerCase() == q).toList();
    if (exact.isEmpty) exact.addAll(all.where((c) => c.name.toLowerCase() == q || c.phone == q));
    if (exact.length == 1) _select(exact.single);
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(customersProvider).value ?? const <Customer>[];
    final selected = widget.selected;
    if (selected != null) {
      final debt = ref.watch(customerDebtProvider(selected.id)).value ?? 0;
      return Card(
        margin: EdgeInsets.zero,
        child: ListTile(
          leading: const CircleAvatar(child: Icon(Icons.person)),
          title: Text(selected.name, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text([
            if (selected.cardCode.isNotEmpty) 'ID: ${selected.cardCode}',
            if (selected.discountPercent > 0) 'skidka ${Fmt.percent(selected.discountPercent)}',
            if (selected.phone.isNotEmpty) selected.phone,
            debt > 0 ? 'Hozirgi qarzi: ${Money.fmt(debt, selected.currency)}' : 'Qarzi yo\'q',
            if (selected.currency == Currency.usd.code) 'nasiya dollarga yoziladi',
          ].join(' · ')),
          trailing: IconButton(
            tooltip: 'Boshqa mijoz',
            icon: const Icon(Icons.close),
            onPressed: () => _select(null),
          ),
        ),
      );
    }
    final unknown = widget.unknownCode;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Expanded(
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (_, e) {
              if (e.logicalKey == LogicalKeyboardKey.arrowDown || e.logicalKey == LogicalKeyboardKey.arrowUp) {
                _arrowed = true;
              }
              return KeyEventResult.ignored;
            },
            child: Autocomplete<Customer>(
              textEditingController: _controller,
              focusNode: _focus,
              displayStringForOption: (c) => [
                c.name,
                if (c.cardCode.isNotEmpty) 'ID ${c.cardCode}',
                if (c.phone.isNotEmpty) c.phone,
              ].join(' · '),
              optionsBuilder: (v) {
                final q = v.text.trim().toLowerCase();
                if (q.isEmpty) return all.take(20);
                return all
                    .where((c) =>
                        c.name.toLowerCase().contains(q) ||
                        c.phone.contains(q) ||
                        c.cardCode.toLowerCase().contains(q))
                    .take(20);
              },
              onSelected: _select,
              fieldViewBuilder: (context, controller, focus, onSubmit) => TextField(
                controller: controller,
                focusNode: focus,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: 'Mijoz: ism familiya yoki ID',
                  prefixIcon: const Icon(Icons.person_search_outlined),
                  suffixIcon: cameraScanSupported
                      ? IconButton(
                          tooltip: 'Brelokni kamera bilan skanerlash',
                          icon: const Icon(Icons.qr_code_scanner),
                          onPressed: () async {
                            final code = await scanWithCamera(context, title: 'Mijoz brelokini skanerlash');
                            if (code != null) widget.onCode(code);
                          },
                        )
                      : null,
                ),
                onChanged: (v) {
                  _arrowed = false;
                  widget.onText(v);
                },
                onSubmitted: (_) => _submit(all, onSubmit),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filledTonal(
          tooltip: "Yangi mijozni bazaga qo'shish",
          icon: const Icon(Icons.person_add_alt_1),
          onPressed: _create,
        ),
      ]),
      if (unknown != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text("$unknown — bunday mijoz bazada yo'q.", style: TextStyle(color: Theme.of(context).colorScheme.error)),
            TextButton(onPressed: () => _create(code: unknown), child: const Text("Mijoz qo'shish")),
          ]),
        ),
    ]);
  }
}

/// Qarz to'lovi yoki qo'lda qarz yozish oynasi.
Future<void> showCustomerMoneyDialog(BuildContext context, WidgetRef ref, Customer c, {required bool payment}) {
  return showDialog<void>(context: context, builder: (_) => _MoneyDialog(customer: c, payment: payment));
}

class _MoneyDialog extends ConsumerStatefulWidget {
  const _MoneyDialog({required this.customer, required this.payment});
  final Customer customer;
  final bool payment;

  @override
  ConsumerState<_MoneyDialog> createState() => _MoneyDialogState();
}

class _MoneyDialogState extends ConsumerState<_MoneyDialog> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  PaymentType _method = PaymentType.cash;
  bool _saving = false;

  /// Dollar qarzli mijoz so'm bilan to'layapti (kurs bo'yicha dollarga o'tadi).
  bool _paySum = false;

  bool get _usd => widget.customer.currency == Currency.usd.code;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  /// Kiritilgan summa mijoz valyutasida (so'm yoki sent).
  int _minor(int rate) {
    final v = Fmt.parseNum(_amount.text) ?? 0;
    if (!_usd) return v.round();
    if (_paySum) return Money.sumToCents(v.round(), rate);
    return (v * 100).round();
  }

  Future<void> _save() async {
    final rate = ref.read(usdRateProvider);
    if (_usd && _paySum && rate <= 0) {
      showMessage(context, 'Dollar kursi kiritilmagan', error: true);
      return;
    }
    final amount = _minor(rate);
    final cur = widget.customer.currency;
    var note = _note.text.trim();
    if (_usd && _paySum) {
      final sum = (Fmt.parseNum(_amount.text) ?? 0).round();
      note = [Fmt.money(sum), 'kurs ${Fmt.money(rate, suffix: false)}', if (note.isNotEmpty) note].join(', ');
    }
    setState(() => _saving = true);
    try {
      final repo = ref.read(customerRepoProvider);
      final user = ref.read(authProvider);
      if (widget.payment) {
        await repo.addPayment(widget.customer.id, amount,
            method: _method.code, note: note, user: user, usdRate: _usd ? rate : 0);
      } else {
        await repo.addManualDebt(widget.customer.id, amount, note: note, user: user, usdRate: _usd ? rate : 0);
      }
      ref.read(syncServiceProvider).requestSync();
      if (mounted) {
        showMessage(context,
            widget.payment ? "To'lov qabul qilindi: ${Money.fmt(amount, cur)}" : 'Qarz yozildi: ${Money.fmt(amount, cur)}');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) showMessage(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final debt = ref.watch(customerDebtProvider(widget.customer.id)).value ?? 0;
    final rate = ref.watch(usdRateProvider);
    final cur = widget.customer.currency;
    final inSum = !_usd || _paySum;
    final entered = Fmt.parseNum(_amount.text) ?? 0;
    String? hint;
    if (_usd && rate > 0 && entered > 0) {
      hint = _paySum ? '= ${Money.usd(Money.sumToCents(entered.round(), rate) / 100)} (kurs ${Fmt.money(rate, suffix: false)})'
          : '≈ ${Fmt.money(Money.centsToSum((entered * 100).round(), rate))}';
    }
    return AlertDialog(
      title: Text(widget.payment ? "Qarz to'lovi" : 'Qarz yozish'),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(widget.customer.name, style: Theme.of(context).textTheme.titleMedium),
          Text('Hozirgi qarzi: ${Money.fmt(debt, cur)}'
              '${_usd && rate > 0 && debt > 0 ? ' (≈ ${Fmt.money(Money.centsToSum(debt, rate))})' : ''}'),
          if (_usd) ...[
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text(r'Dollarda ($)')),
                ButtonSegment(value: true, label: Text("So'mda (kurs bilan)")),
              ],
              selected: {_paySum},
              onSelectionChanged: (v) => setState(() {
                _paySum = v.first;
                _amount.clear();
              }),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(inSum ? r'[0-9 ]' : r'[0-9., ]'))],
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            decoration: InputDecoration(
              labelText: widget.payment ? "To'lov summasi" : 'Qarz summasi',
              suffixText: inSum ? "so'm" : r'$',
              helperText: hint,
              suffixIcon: widget.payment && debt > 0
                  ? TextButton(
                      onPressed: () => setState(() => _amount.text = !_usd
                          ? '$debt'
                          : _paySum
                              ? '${Money.centsToSum(debt, rate)}'
                              : (debt / 100).toStringAsFixed(2)),
                      child: const Text('Hammasi'))
                  : null,
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _save(),
          ),
          if (widget.payment) ...[
            const SizedBox(height: 12),
            SegmentedButton<PaymentType>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: PaymentType.cash, label: Text('Naqd')),
                ButtonSegment(value: PaymentType.card, label: Text('Karta')),
                ButtonSegment(value: PaymentType.transfer, label: Text("O'tkazma")),
              ],
              selected: {_method},
              onSelectionChanged: (s) => setState(() => _method = s.first),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _note,
            decoration: InputDecoration(
              labelText: 'Izoh (ixtiyoriy)',
              hintText: widget.payment ? null : 'Masalan: daftardagi eski qarz',
            ),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Bekor qilish')),
        FilledButton(onPressed: _saving ? null : _save, child: Text(widget.payment ? 'Qabul qilish' : 'Yozish')),
      ],
    );
  }
}
