import 'dart:async';

import 'package:flutter/services.dart';

import 'scan_text.dart';
import 'package:flutter/widgets.dart';

/// USB va Bluetooth (HID rejimidagi) shtrix-kod skanerlarini qo'llab-quvvatlash.
///
/// Bunday skanerlar operatsion tizim uchun "klaviatura" hisoblanadi: kodni
/// juda tez (har belgi orasida < 50 ms) yozib, oxirida Enter bosadi.
/// Ushbu vidjet global klaviatura oqimini tinglaydi va shunday tez kiritilgan
/// ketma-ketlikni shtrix-kod sifatida ajratib oladi. Shuning uchun:
///  * Bir vaqtda 2 ta (yoki undan ko'p) skaner ulanishi mumkin — ikkalasi
///    ham klaviatura sifatida ishlaydi, maxsus sozlash shart emas.
///  * Kursor qidiruv maydonida bo'lmasa ham skanerlash ishlaydi.
///
/// Agar foydalanuvchi matn maydonida yozayotgan bo'lsa, vidjet aralashmaydi —
/// u holda maydonning `onSubmitted` hodisasi kodni qayta ishlaydi.
///
/// [captureInTextFields] — oynalar (to'lov, mijoz) uchun: kursor summa yoki ism
/// maydonida turganda ham skaner kodi ushlanadi, maydonga yozilib qolgan
/// belgilar qaytarib olinadi va Enter oynani tasdiqlab yubormaydi. Bunday oyna
/// ochiq turganda uning ostidagi sahifaning tinglovchisi ishlamaydi.
class BarcodeKeyboardListener extends StatefulWidget {
  const BarcodeKeyboardListener({
    super.key,
    required this.onBarcode,
    required this.child,
    this.enabled = true,
    this.maxKeyInterval = const Duration(milliseconds: 60),
    this.minLength = 4,
    this.captureInTextFields = false,
  });

  final ValueChanged<String> onBarcode;
  final Widget child;
  final bool enabled;
  final Duration maxKeyInterval;
  final int minLength;
  final bool captureInTextFields;

  @override
  State<BarcodeKeyboardListener> createState() => _BarcodeKeyboardListenerState();
}

class _BarcodeKeyboardListenerState extends State<BarcodeKeyboardListener> {
  final _buffer = StringBuffer();
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

  /// Enter yubormaydigan skanerlar uchun: tez kelgan belgilar to'xtasa — kod tugadi.
  Timer? _endTimer;

  /// Hozir ochiq turgan, maydon ichida ham ushlaydigan oynalar soni.
  static int _capturing = 0;

  /// Skaner yozishni boshlagan maydon va uning skanerdan oldingi matni.
  EditableText? _field;
  TextEditingValue? _fieldBefore;

  void _emit() {
    final code = ScanText.toLatinLayout(_buffer.toString());
    final field = _field;
    final before = _fieldBefore;
    _reset();
    if (field != null && before != null) {
      field.controller.value = before;
      // Maydon egasi ham skaner yozgan belgilarni unutsin.
      field.onChanged?.call(before.text);
    }
    widget.onBarcode(code);
  }

  /// Matn maydonida tez yozilgan so'z (raqamsiz) kod hisoblanmaydi.
  bool get _isCode => _field == null || _buffer.toString().contains(RegExp(r'[0-9]'));

  @override
  void initState() {
    super.initState();
    if (widget.captureInTextFields) _capturing++;
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    if (widget.captureInTextFields) _capturing--;
    _endTimer?.cancel();
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  EditableText? _focusedField() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return null;
    final w = ctx.widget;
    return w is EditableText ? w : ctx.findAncestorWidgetOfExactType<EditableText>();
  }

  bool _onKey(KeyEvent event) {
    if (!widget.enabled || !mounted) return false;
    if (event is! KeyDownEvent) return false;
    final field = _focusedField();
    if (widget.captureInTextFields) {
      // Ustiga boshqa oyna ochilgan bo'lsa — skaner o'sha oynaniki.
      if (ModalRoute.of(context)?.isCurrent == false) {
        _reset();
        return false;
      }
    } else if (_capturing > 0 || field != null) {
      _reset();
      return false;
    }
    final now = DateTime.now();
    final gap = now.difference(_last);
    _last = now;

    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter ||
        event.logicalKey == LogicalKeyboardKey.tab) {
      // Enter (yoki Tab) ham tez kelishi kerak — aks holda bu qo'lda yozilgan matn.
      final fast = gap <= widget.maxKeyInterval * 3;
      if (_buffer.length >= widget.minLength && fast && _isCode) {
        _emit();
        return true;
      }
      _reset();
      return false;
    }

    final ch = event.character;
    if (ch == null || ch.isEmpty || ch.codeUnitAt(0) < 32) return false;
    if (_buffer.isNotEmpty && gap > widget.maxKeyInterval) {
      // Odam qo'lda yozyapti — yangi ketma-ketlik boshlaymiz.
      _reset();
    }
    if (_buffer.isEmpty) {
      _field = field;
      _fieldBefore = field?.controller.value;
    }
    _buffer.write(ch);
    _endTimer?.cancel();
    if (_buffer.length >= 6) {
      _endTimer = Timer(const Duration(milliseconds: 200), () {
        if (mounted && widget.enabled && _buffer.length >= 6 && _isCode) _emit();
      });
    }
    return false;
  }

  void _reset() {
    _endTimer?.cancel();
    _buffer.clear();
    _field = null;
    _fieldBefore = null;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
