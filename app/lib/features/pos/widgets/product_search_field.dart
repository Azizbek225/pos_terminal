import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/currency.dart';
import '../../shell/common_widgets.dart';
import '../../../core/formatters.dart';
import '../../../data/database.dart';
import '../../../services/scanner/camera_scanner.dart';
import '../../../services/scanner/scan_text.dart';
import '../../../state/providers.dart';

/// Tezkor qidiruv maydoni: nom, shtrix-kod, artikul, brend yoki kategoriya.
///
/// * Skaner kodni shu maydonga yozib Enter bossa — aniq shtrix-kod bo'yicha
///   topilgan tovar darhol savatga qo'shiladi.
/// * Qo'lda yozilganda — natijalar ro'yxati chiqadi (strelkalar + Enter bilan tanlanadi).
class ProductSearchField extends ConsumerStatefulWidget {
  const ProductSearchField({super.key, required this.onPicked, this.focusNode, this.hint, this.onNotFound, this.onOtherCode});

  final void Function(Product p) onPicked;

  /// Kod topilmaganda (masalan, kirimda yangi tovar yaratish uchun).
  final void Function(String code)? onNotFound;

  /// Kod tovarniki bo'lmasa — boshqa narsami (savdoda: mijoz breloki)?
  /// true — kod qayta ishlandi.
  final Future<bool> Function(String code)? onOtherCode;
  final FocusNode? focusNode;
  final String? hint;

  @override
  ConsumerState<ProductSearchField> createState() => ProductSearchFieldState();
}

class ProductSearchFieldState extends ConsumerState<ProductSearchField> {
  final _controller = TextEditingController();
  late final FocusNode _focus = widget.focusNode ?? FocusNode();

  // Skaner Enter bosmasa ham kodni tanib olish: belgilar juda tez (har biri
  // < 60 ms) kelib, keyin to'xtasa — bu skaner.
  Timer? _scanTimer;
  DateTime _lastChange = DateTime.fromMillisecondsSinceEpoch(0);
  int _fastStreak = 0;
  int _prevLen = 0;

  void _onTextChanged(String v) {
    final now = DateTime.now();
    final gap = now.difference(_lastChange);
    _lastChange = now;
    if (v.length == _prevLen + 1 && gap <= const Duration(milliseconds: 60)) {
      _fastStreak++;
    } else {
      _fastStreak = v.isEmpty ? 0 : 1;
    }
    _prevLen = v.length;
    _scanTimer?.cancel();
    if (_fastStreak >= 6) {
      _scanTimer = Timer(const Duration(milliseconds: 250), () => _autoScan(v));
    }
  }

  Future<void> _autoScan(String typed) async {
    if (!mounted || _controller.text != typed) return;
    final text = typed.trim();
    if (text.length < 4 || _fastStreak < text.length - 1) return;
    final code = _codeOf(text);
    if (code == null) return;
    await handleCode(code);
    if (mounted) _clear();
  }

  /// Matn kod bo'lsa — kod (kirill tartibida yozilgan bo'lsa lotinchaga aylantirib).
  static String? _codeOf(String text) {
    if (_looksLikeCode(text)) return text;
    if (ScanText.hasCyrillic(text)) {
      final latin = ScanText.toLatinLayout(text);
      if (_looksLikeCode(latin)) return latin;
    }
    return null;
  }

  @override
  void dispose() {
    _scanTimer?.cancel();
    _controller.dispose();
    if (widget.focusNode == null) _focus.dispose();
    super.dispose();
  }

  void focus() => _focus.requestFocus();

  /// Shtrix-kod yoki artikulga o'xshash matn: bo'shliqsiz va kamida bitta raqamli.
  static bool _looksLikeCode(String s) => RegExp(r'^[0-9A-Za-z\-_./]+$').hasMatch(s) && RegExp(r'[0-9]').hasMatch(s);

  void _clear() {
    // RawAutocomplete matnni tanlangan qiymat bilan to'ldiradi — keyingi kadrda tozalaymiz.
    scheduleMicrotask(() {
      _controller.clear();
      _focus.requestFocus();
    });
  }

  /// Kod bo'yicha qidirish (skaner yoki kamera). Topilmasa — xabar.
  Future<bool> handleCode(String code) async {
    var p = await ref.read(productRepoProvider).findByBarcode(code);
    if (p == null && await widget.onOtherCode?.call(code) == true) return true;
    if (p == null) {
      // Kod boshqa maydonda (masalan, artikul qismi) bo'lsa — yagona moslik.
      final r = await ref.read(productRepoProvider).search(code.trim(), limit: 2);
      if (r.length == 1) p = r.single;
    }
    if (!mounted) return false;
    if (p == null) {
      if (widget.onNotFound != null) {
        widget.onNotFound!(code);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Tovar topilmadi: $code'), margin: snackMargin(context)));
      }
      return false;
    }
    widget.onPicked(p);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<Product>(
      textEditingController: _controller,
      focusNode: _focus,
      displayStringForOption: (p) => p.name,
      optionsBuilder: (value) async {
        final q = value.text.trim();
        if (q.length < 2) return const [];
        return ref.read(productRepoProvider).search(q, limit: 20);
      },
      onSelected: (p) {
        widget.onPicked(p);
        _clear();
      },
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        return TextField(
          controller: controller,
          focusNode: focusNode,
          autofocus: true,
          style: const TextStyle(fontSize: 18),
          decoration: InputDecoration(
            hintText: widget.hint ?? "Qidiruv: nom, shtrix-kod, artikul, kategoriya  (F2)",
            prefixIcon: const Icon(Icons.search),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (controller.text.isNotEmpty)
                  IconButton(icon: const Icon(Icons.clear), onPressed: () => controller.clear()),
                if (cameraScanSupported)
                  IconButton(
                    tooltip: 'Kamera bilan skanerlash',
                    icon: const Icon(Icons.qr_code_scanner),
                    onPressed: () async {
                      final code = await scanWithCamera(context);
                      if (code != null) await handleCode(code);
                    },
                  ),
              ],
            ),
          ),
          onChanged: (v) {
            _onTextChanged(v);
            setState(() {});
          },
          // Enter bosilganda maydon fokusni yo'qotmasin (skaner ketma-ket ishlashi uchun).
          onEditingComplete: () {},
          onSubmitted: (v) async {
            _scanTimer?.cancel();
            final raw = v.trim();
            if (raw.isEmpty) return;
            // Oddiy matn (nom) — ro'yxatdagi belgilangan variant darhol tanlanadi.
            final text = _codeOf(raw);
            if (text == null) {
              onFieldSubmitted();
              return;
            }
            // Kodga o'xshash (shtrix-kod / artikul) — avval aniq moslik.
            final p = await ref.read(productRepoProvider).findByBarcode(text);
            if (p != null) {
              widget.onPicked(p);
              _clear();
              return;
            }
            if (await widget.onOtherCode?.call(text) == true) {
              _clear();
              return;
            }
            final results = await ref.read(productRepoProvider).search(text, limit: 2);
            if (results.length == 1) {
              // Bitta mos tovar — ro'yxat chiqishini kutmasdan savatga.
              widget.onPicked(results.single);
              _clear();
            } else if (results.isNotEmpty) {
              onFieldSubmitted();
            } else if (widget.onNotFound != null) {
              controller.clear();
              widget.onNotFound!(text);
            } else if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Tovar topilmadi: $text'), margin: snackMargin(context)));
              focusNode.requestFocus();
            }
          },
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        final theme = Theme.of(context);
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 6,
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 420, maxWidth: 640),
              child: ListView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (context, i) {
                  final p = options.elementAt(i);
                  final highlighted = AutocompleteHighlightedOption.of(context) == i;
                  final low = p.minStock > 0 && p.stockQty <= p.minStock;
                  return ListTile(
                    dense: true,
                    tileColor: highlighted ? theme.colorScheme.primary.withValues(alpha: 0.1) : null,
                    leading: ProductThumb(imagePath: p.imagePath, size: 48),
                    title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      [
                        if (p.barcode.isNotEmpty) p.barcode,
                        if (p.sku.isNotEmpty) 'Art: ${p.sku}',
                        if (p.brand.isNotEmpty) p.brand,
                      ].join(' · '),
                      maxLines: 1,
                    ),
                    trailing: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(productPriceLabel(p), style: const TextStyle(fontWeight: FontWeight.bold)),
                        Text(
                          'Qoldiq: ${Fmt.qty(p.stockQty)} ${p.unit}',
                          style: TextStyle(fontSize: 12, color: low ? theme.colorScheme.error : null),
                        ),
                      ],
                    ),
                    onTap: () => onSelected(p),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}
