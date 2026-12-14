import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../../core/formatters.dart';
import 'label.dart';
import 'printer_config.dart';
import 'receipt_layout.dart';

/// [RLine] ro'yxatini ESC/POS baytlariga aylantirish (esc_pos_utils_plus).
class EscPosBuilder {
  static CapabilityProfile? _profile;

  static Future<List<int>> build(List<RLine> lines, PrinterConfig cfg,
      {bool openDrawer = false, Uint8List? logo}) async {
    _profile ??= await CapabilityProfile.load();
    final gen = Generator(cfg.paperMm <= 58 ? PaperSize.mm58 : PaperSize.mm80, _profile!);
    final bytes = <int>[];
    bytes.addAll(gen.reset());
    if (logo != null) {
      try {
        final mono = thermalLogo(logo, cfg.paperMm <= 58 ? 288 : 400);
        if (mono != null) {
          bytes.addAll(gen.imageRaster(mono));
          bytes.addAll(gen.feed(1));
        }
      } catch (e) {
        // Logo chiqmasa ham chek chiqaveradi.
        debugPrint('Logo: $e');
      }
    }

    for (final l in lines) {
      if (l.isSeparator) {
        bytes.addAll(gen.hr());
        continue;
      }
      final styles = PosStyles(
        align: switch (l.align) {
          RAlign.left => PosAlign.left,
          RAlign.center => PosAlign.center,
          RAlign.right => PosAlign.right,
        },
        bold: l.bold,
        height: l.big ? PosTextSize.size2 : PosTextSize.size1,
        width: l.big ? PosTextSize.size2 : PosTextSize.size1,
      );
      bytes.addAll(gen.text(ReceiptLayout.sanitize(l.text), styles: styles));
    }
    bytes.addAll(gen.feed(3));
    if (cfg.cut) bytes.addAll(gen.cut());
    if (openDrawer) bytes.addAll(gen.drawer());
    return bytes;
  }

  /// Rangli logoni termoprinter uchun oq-qora (nuqtali) rasmga aylantirish.
  /// Och fon (masalan to'q sariq) oq bo'lib qoladi, to'q qismlar nuqtalar
  /// bilan (Floyd–Steinberg) beriladi. [width] — 8 ga karrali piksel.
  static img.Image? thermalLogo(Uint8List data, int width) {
    final src = img.decodeImage(data);
    if (src == null) return null;
    final w = width - width % 8;
    final r = img.copyResize(src, width: w, interpolation: img.Interpolation.average);
    final h = r.height;
    final lum = List<double>.filled(w * h, 255);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final p = r.getPixel(x, y);
        final a = p.aNormalized;
        final l = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
        // Shaffof joy — oq. Darajalar: <60 qora, >135 oq (to'q sariq fon), orasi — kulrang.
        final v = a < 0.5 ? 255.0 : ((l - 60) / 75 * 255).clamp(0, 255).toDouble();
        lum[y * w + x] = v;
      }
    }
    final out = img.Image(width: w, height: h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = y * w + x;
        final old = lum[i];
        final nv = old < 128 ? 0.0 : 255.0;
        final err = old - nv;
        final c = nv.toInt();
        out.setPixelRgb(x, y, c, c, c);
        if (x + 1 < w) lum[i + 1] += err * 7 / 16;
        if (y + 1 < h) {
          if (x > 0) lum[i + w - 1] += err * 3 / 16;
          lum[i + w] += err * 5 / 16;
          if (x + 1 < w) lum[i + w + 1] += err * 1 / 16;
        }
      }
    }
    return out;
  }

  /// Printerni tekshirish uchun sinov cheki.
  static Future<List<int>> testPage(PrinterConfig cfg) {
    final w = cfg.charsPerLine;
    return build([
      const RLine('SINOV CHEKI', align: RAlign.center, bold: true, big: true),
      RLine.separator,
      RLine('Printer: ${cfg.name.isEmpty ? cfg.address : cfg.name}'),
      RLine('Ulanish: ${cfg.connection.label}'),
      RLine('Qog\'oz: ${cfg.paperMm} mm, $w belgi/qator'),
      RLine('1234567890' * (w ~/ 10)),
      RLine.separator,
      const RLine("O'zbekcha: o'g'il, G'isht, Sho'rva", align: RAlign.center),
      const RLine('Printer ishlayapti!', align: RAlign.center, bold: true),
    ], cfg);
  }

  /// Termoprinter (ESC/POS) uchun yorliqlar: nom, narx va shtrix/QR-kod,
  /// har biri kesib ajratiladi.
  static Future<List<int>> labels(
    LabelData d,
    PrinterConfig cfg, {
    required int count,
    LabelCodeKind kind = LabelCodeKind.barcode,
    bool showName = true,
    bool showPrice = true,
  }) async {
    _profile ??= await CapabilityProfile.load();
    final gen = Generator(cfg.paperMm <= 58 ? PaperSize.mm58 : PaperSize.mm80, _profile!);
    final code = d.code.trim();
    final bytes = <int>[...gen.reset()];
    for (var i = 0; i < count.clamp(1, 1000); i++) {
      if (showName && d.name.isNotEmpty) {
        bytes.addAll(
          gen.text(ReceiptLayout.sanitize(d.name), styles: const PosStyles(align: PosAlign.center, bold: true)),
        );
      }
      if (showPrice && d.price > 0) {
        bytes.addAll(
          gen.text(
            ReceiptLayout.sanitize(Fmt.money(d.price)),
            styles: const PosStyles(
              align: PosAlign.center,
              bold: true,
              height: PosTextSize.size2,
              width: PosTextSize.size2,
            ),
          ),
        );
      }
      if (kind == LabelCodeKind.qr) {
        bytes.addAll(gen.qrcode(code, size: QRSize.size6));
        bytes.addAll(gen.text(code, styles: const PosStyles(align: PosAlign.center)));
      } else {
        bytes.addAll(gen.barcode(_escBarcode(code), height: 80, width: 2));
      }
      bytes.addAll(gen.feed(2));
      if (cfg.cut) bytes.addAll(gen.cut());
    }
    return bytes;
  }

  static Barcode _escBarcode(String code) {
    final digits = RegExp(r'^\d+$').hasMatch(code);
    if (digits && code.length == 13) return Barcode.ean13(code.split(''));
    if (digits && code.length == 8) return Barcode.ean8(code.split(''));
    // Code128 B to'plami: harf va raqamlar.
    return Barcode.code128('{B$code'.split(''));
  }
}
