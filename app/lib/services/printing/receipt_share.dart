import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../../data/repositories/sale_repository.dart';
import 'printer_config.dart';
import 'receipt_layout.dart';
import 'receipt_pdf.dart';

/// Ulashish formati.
enum ShareFormat {
  /// Rasm (PNG) — Telegram'da chatning o'zida ko'rinadi.
  image,

  /// PDF hujjat (A4).
  pdf,
}

/// Chekni Telegram (yoki boshqa ilova) orqali ulashish va faylga saqlash.
class ReceiptShare {
  ReceiptShare._();

  static String _safe(String s) => s.replaceAll(RegExp(r'[^A-Za-z0-9_\-]+'), '_');

  /// Chek faylini yaratish: (baytlar, fayl nomi, MIME turi).
  static Future<(Uint8List, String, String)> render(SaleWithItems s, StoreInfo store, ShareFormat f) async {
    final base = 'Chek_${_safe(s.sale.receiptNo)}';
    if (f == ShareFormat.pdf) {
      final pdf = await ReceiptPdf.build(s, store, paper: DocPaper.a4);
      return (pdf, '$base.pdf', 'application/pdf');
    }
    // Rasm: 80 mm lenta ko'rinishi — telefonda o'qish qulay.
    final pdf = await ReceiptPdf.build(s, store, paper: DocPaper.roll80);
    await for (final page in Printing.raster(pdf, dpi: 220)) {
      // PDF sahifasi shaffof: Telegram (qorong'u mavzu) uni qora fonda ko'rsatadi
      // va qora yozuvlar ko'rinmay qoladi. Shuning uchun oq fonga yotqizamiz.
      return (onWhitePng(page.width, page.height, page.pixels), '$base.png', 'image/png');
    }
    throw Exception('Chek rasmini yaratib bo\'lmadi');
  }

  /// RGBA piksellarni oq fonga yotqizib, shaffofligi yo'q PNG qilish.
  static Uint8List onWhitePng(int width, int height, Uint8List rgba) {
    final out = img.Image(width: width, height: height);
    for (var y = 0, i = 0; y < height; y++) {
      for (var x = 0; x < width; x++, i += 4) {
        final a = rgba[i + 3];
        int mix(int c) => (c * a + 255 * (255 - a)) ~/ 255;
        out.setPixelRgb(x, y, mix(rgba[i]), mix(rgba[i + 1]), mix(rgba[i + 2]));
      }
    }
    return img.encodePng(out, level: 6);
  }

  /// Fayllarni ulashish oynasini qo'llaydigan platformalar.
  static bool get canShareFiles => kIsWeb || !Platform.isLinux;

  /// Tizimning "Ulashish" oynasi: Telegram, WhatsApp, e-pochta va h.k.
  /// Telefonda ro'yxatdan Telegram'ni tanlab, mijozga yuboriladi.
  static Future<void> share(SaleWithItems s, StoreInfo store, ShareFormat f, {Rect? origin}) async {
    final (bytes, name, mime) = await render(s, store, f);
    final text = '${store.name}: chek ${s.sale.receiptNo}';
    if (kIsWeb) {
      await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(bytes, name: name, mimeType: mime)],
        fileNameOverrides: [name],
        text: text,
      ));
      return;
    }
    if (!canShareFiles) {
      await saveToFile(s, store, f, openFolder: true);
      return;
    }
    final dir = await getTemporaryDirectory();
    final file = File(p.join(dir.path, name));
    await file.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(ShareParams(
      files: [XFile(file.path, mimeType: mime, name: name)],
      text: text,
      subject: text,
      sharePositionOrigin: origin,
    ));
  }

  /// Faylni "Yuklanmalar / POS cheklar" papkasiga saqlash (kompyuterda).
  /// [openFolder] — saqlangandan keyin papkani ochib, faylni belgilash
  /// (keyin uni Telegram oynasiga sudrab tashlash mumkin).
  static Future<String> saveToFile(SaleWithItems s, StoreInfo store, ShareFormat f, {bool openFolder = true}) async {
    final (bytes, name, _) = await render(s, store, f);
    Directory? base;
    try {
      base = await getDownloadsDirectory();
    } catch (_) {}
    base ??= await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'POS cheklar'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final file = File(p.join(dir.path, name));
    await file.writeAsBytes(bytes, flush: true);
    if (openFolder) {
      try {
        if (Platform.isWindows) {
          await Process.run('explorer.exe', ['/select,', file.path]);
        } else if (Platform.isMacOS) {
          await Process.run('open', ['-R', file.path]);
        } else if (Platform.isLinux) {
          await Process.run('xdg-open', [dir.path]);
        }
      } catch (_) {}
    }
    return file.path;
  }

  /// Kompyuterda (Windows/macOS/Linux) faylga saqlash mavjud.
  static bool get canSaveToFolder => !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
}
