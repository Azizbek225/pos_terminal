import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/constants.dart';
import '../../core/currency.dart';
import '../../core/formatters.dart';
import '../../data/repositories/sale_repository.dart';
import 'printer_config.dart';
import 'receipt_layout.dart';

/// Chekning PDF ko'rinishi: oddiy (lazer/A4) printerga chiqarish, Telegram
/// orqali ulashish va faylga saqlash uchun. Logo, do'kon ma'lumotlari va
/// tovarlar jadvali bilan.
class ReceiptPdf {
  ReceiptPdf._();

  static pw.ThemeData? _theme;

  /// Roboto — kirill va o'zbek lotin harflarini to'g'ri chiqaradi.
  static Future<pw.ThemeData> _loadTheme() async {
    if (_theme != null) return _theme!;
    final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
    final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-Bold.ttf'));
    return _theme = pw.ThemeData.withFont(base: regular, bold: bold, italic: regular, boldItalic: bold);
  }

  static PdfPageFormat format(DocPaper paper) => switch (paper) {
        DocPaper.a4 => PdfPageFormat.a4.copyWith(
            marginLeft: 15 * PdfPageFormat.mm,
            marginRight: 15 * PdfPageFormat.mm,
            marginTop: 12 * PdfPageFormat.mm,
            marginBottom: 12 * PdfPageFormat.mm),
        DocPaper.a5 => PdfPageFormat.a5.copyWith(
            marginLeft: 10 * PdfPageFormat.mm,
            marginRight: 10 * PdfPageFormat.mm,
            marginTop: 8 * PdfPageFormat.mm,
            marginBottom: 8 * PdfPageFormat.mm),
        DocPaper.roll80 => PdfPageFormat.roll80,
        DocPaper.roll58 => PdfPageFormat.roll57,
      };

  /// Chek PDF faylini yaratish.
  static Future<Uint8List> build(SaleWithItems s, StoreInfo store,
      {DocPaper paper = DocPaper.a4, bool copy = false}) async {
    final theme = await _loadTheme();
    final doc = pw.Document(title: 'Chek ${s.sale.receiptNo}', author: store.name, theme: theme);
    final logo = store.logo == null ? null : pw.MemoryImage(store.logo!);
    final fmt = format(paper);
    if (paper.isRoll) {
      doc.addPage(pw.Page(
        pageFormat: fmt,
        build: (_) => _roll(s, store, logo, copy: copy, small: paper == DocPaper.roll58),
      ));
    } else {
      final small = paper == DocPaper.a5;
      doc.addPage(pw.MultiPage(
        pageFormat: fmt,
        header: (ctx) => ctx.pageNumber == 1 ? pw.SizedBox() : _pageHeader(s, store),
        footer: (ctx) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text('${ctx.pageNumber} / ${ctx.pagesCount}',
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
        ),
        build: (_) => _wide(s, store, logo, copy: copy, small: small),
      ));
    }
    return doc.save();
  }

  /// Sinov sahifasi (oddiy printerni tekshirish uchun).
  static Future<Uint8List> testPage(PrinterConfig cfg, StoreInfo store) async {
    final theme = await _loadTheme();
    final doc = pw.Document(title: 'Sinov sahifasi', theme: theme);
    final logo = store.logo == null ? null : pw.MemoryImage(store.logo!);
    doc.addPage(pw.Page(
      pageFormat: format(cfg.docPaper),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        mainAxisSize: pw.MainAxisSize.min,
        children: [
          if (logo != null) pw.Image(logo, height: cfg.docPaper.isRoll ? 60 : 120),
          pw.SizedBox(height: 10),
          pw.Text('SINOV SAHIFASI', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 6),
          pw.Text(store.name),
          pw.Text('Printer: ${cfg.name.isEmpty ? (cfg.address.isEmpty ? 'tanlash oynasi' : cfg.address) : cfg.name}'),
          pw.Text("Qog'oz: ${cfg.docPaper.label}"),
          pw.SizedBox(height: 6),
          pw.Text("O'zbekcha: o'g'il, G'isht, Sho'rva · Ўзбекча: ўғил, ғишт"),
          pw.SizedBox(height: 6),
          pw.Text('Printer ishlayapti!', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        ],
      ),
    ));
    return doc.save();
  }

  // --------------------------------------------------------------------------

  static pw.Widget _pageHeader(SaleWithItems s, StoreInfo store) => pw.Container(
        margin: const pw.EdgeInsets.only(bottom: 8),
        child: pw.Text('${store.name} · Chek ${s.sale.receiptNo}',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
      );

  /// A4 / A5: sarlavha (logo + do'kon), chek ma'lumotlari, tovarlar jadvali, jami.
  static List<pw.Widget> _wide(SaleWithItems s, StoreInfo store, pw.ImageProvider? logo,
      {required bool copy, required bool small}) {
    final sale = s.sale;
    final base = small ? 8.5 : 10.0;
    final storeLines = <String>[
      if (store.address.isNotEmpty) store.address,
      if (store.phone.isNotEmpty) 'Tel: ${store.phone}',
      if (store.tin.isNotEmpty) 'STIR: ${store.tin}',
    ];
    final usd = store.showUsd && sale.usdRate > 0;
    final marks = _marks(s, copy);

    return [
      pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          if (logo != null) ...[
            pw.ClipRRect(
              horizontalRadius: 4,
              verticalRadius: 4,
              child: pw.Image(logo, height: small ? 60 : 85),
            ),
            pw.SizedBox(width: 14),
          ],
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(store.name, style: pw.TextStyle(fontSize: base + 8, fontWeight: pw.FontWeight.bold)),
                for (final l in storeLines) pw.Text(l, style: pw.TextStyle(fontSize: base)),
              ],
            ),
          ),
        ],
      ),
      pw.SizedBox(height: 10),
      pw.Divider(thickness: 1.2),
      pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text('CHEK № ${sale.receiptNo}', style: pw.TextStyle(fontSize: base + 4, fontWeight: pw.FontWeight.bold)),
          pw.Text(Fmt.dateTimeMs(sale.createdAt), style: pw.TextStyle(fontSize: base)),
        ],
      ),
      pw.SizedBox(height: 2),
      pw.Text('Kassir: ${sale.cashierName}', style: pw.TextStyle(fontSize: base)),
      for (final (k, v, _) in _customer(s))
        pw.Text('$k $v', style: pw.TextStyle(fontSize: base, fontWeight: pw.FontWeight.bold)),
      for (final m in marks)
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 4),
          child: pw.Text(m, style: pw.TextStyle(fontSize: base + 1, fontWeight: pw.FontWeight.bold, color: PdfColors.red800)),
        ),
      pw.SizedBox(height: 10),
      pw.TableHelper.fromTextArray(
        headers: ['№', 'Tovar', 'Miqdor', 'Narx', 'Chegirma', 'Summa'],
        data: [
          for (var i = 0; i < s.items.length; i++)
            [
              '${i + 1}',
              s.items[i].productName,
              '${Fmt.qty(s.items[i].qty)} ${s.items[i].unit}',
              Fmt.money(s.items[i].price, suffix: false) +
                  (usd ? '\n${Money.usd(s.items[i].price / sale.usdRate)}' : ''),
              s.items[i].discountAmount > 0 ? '-${Fmt.money(s.items[i].discountAmount, suffix: false)}' : '',
              Fmt.money(s.items[i].qty * s.items[i].price, suffix: false),
            ],
        ],
        headerStyle: pw.TextStyle(fontSize: base, fontWeight: pw.FontWeight.bold),
        cellStyle: pw.TextStyle(fontSize: base),
        headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
        border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
        cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        columnWidths: {
          0: const pw.FixedColumnWidth(22),
          1: const pw.FlexColumnWidth(5),
          2: const pw.FlexColumnWidth(1.6),
          3: const pw.FlexColumnWidth(1.8),
          4: const pw.FlexColumnWidth(1.6),
          5: const pw.FlexColumnWidth(2),
        },
        cellAlignments: {
          0: pw.Alignment.center,
          1: pw.Alignment.centerLeft,
          2: pw.Alignment.centerRight,
          3: pw.Alignment.centerRight,
          4: pw.Alignment.centerRight,
          5: pw.Alignment.centerRight,
        },
      ),
      pw.SizedBox(height: 10),
      pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [for (final r in _payments(s, store)) _kv(r, base)],
            ),
          ),
          pw.SizedBox(width: 24),
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [for (final r in _totals(s, store)) _kv(r, base)],
            ),
          ),
        ],
      ),
      pw.SizedBox(height: 18),
      pw.Center(
        child: pw.Text(store.footer.isEmpty ? 'Xaridingiz uchun rahmat!' : store.footer,
            style: pw.TextStyle(fontSize: base + 1, fontStyle: pw.FontStyle.italic)),
      ),
    ];
  }

  /// Lenta (80 / 58 mm): chekka o'xshash tor ko'rinish.
  static pw.Widget _roll(SaleWithItems s, StoreInfo store, pw.ImageProvider? logo,
      {required bool copy, required bool small}) {
    final sale = s.sale;
    final base = small ? 7.5 : 8.5;
    final usd = store.showUsd && sale.usdRate > 0;
    pw.Widget center(String t, {bool bold = false, double? size}) => pw.Center(
          child: pw.Text(t,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontSize: size ?? base, fontWeight: bold ? pw.FontWeight.bold : null)),
        );
    final divider = pw.Divider(thickness: 0.6, height: 9, color: PdfColors.grey700);

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      mainAxisSize: pw.MainAxisSize.min,
      children: [
        if (logo != null) ...[
          pw.Center(child: pw.Image(logo, height: small ? 55 : 75)),
          pw.SizedBox(height: 4),
        ],
        center(store.name, bold: true, size: base + 4),
        if (store.address.isNotEmpty) center(store.address),
        if (store.phone.isNotEmpty) center('Tel: ${store.phone}'),
        if (store.tin.isNotEmpty) center('STIR: ${store.tin}'),
        for (final m in _marks(s, copy)) center(m, bold: true),
        divider,
        _kv(('Chek:', sale.receiptNo, false), base),
        _kv(('Sana:', Fmt.dateTimeMs(sale.createdAt), false), base),
        _kv(('Kassir:', sale.cashierName, false), base),
        for (final r in _customer(s)) _kv(r, base),
        divider,
        for (var i = 0; i < s.items.length; i++) ...[
          pw.Text('${i + 1}. ${s.items[i].productName}', style: pw.TextStyle(fontSize: base)),
          _kv(
            (
              '   ${Fmt.qty(s.items[i].qty)} ${s.items[i].unit} x ${Fmt.money(s.items[i].price, suffix: false)}',
              Fmt.money(s.items[i].qty * s.items[i].price, suffix: false),
              false,
            ),
            base,
          ),
          if (usd)
            _kv(
              (
                '   (${Money.usd(s.items[i].price / sale.usdRate)})',
                Money.usd(s.items[i].qty * s.items[i].price / sale.usdRate),
                false,
              ),
              base,
            ),
          if (s.items[i].discountAmount > 0)
            _kv(('   Chegirma', '-${Fmt.money(s.items[i].discountAmount, suffix: false)}', false), base),
        ],
        divider,
        for (final r in _totals(s, store)) _kv(r, base),
        divider,
        for (final r in _payments(s, store)) _kv(r, base),
        divider,
        center(store.footer.isEmpty ? 'Xaridingiz uchun rahmat!' : store.footer),
      ],
    );
  }

  static List<String> _marks(SaleWithItems s, bool copy) => [
        if (copy) '*** NUSXA ***',
        if (s.sale.status == SaleStatus.refunded.code) '*** QAYTARILGAN ***',
      ];

  static List<(String, String, bool)> _customer(SaleWithItems s) => [
        if (s.sale.customerName.isNotEmpty) ('Mijoz:', s.sale.customerName, true),
        if (s.sale.customerCode.isNotEmpty) ('Mijoz ID:', s.sale.customerCode, true),
      ];

  /// (nom, qiymat, qalin)
  static List<(String, String, bool)> _totals(SaleWithItems s, StoreInfo store) {
    final sale = s.sale;
    final usd = store.showUsd && sale.usdRate > 0;
    return [
      ('Oraliq jami:', Fmt.money(sale.subtotal), false),
      if (sale.discountAmount > 0)
        (
          'Chegirma${sale.discountType == 'percent' ? ' (${Fmt.qty(sale.discountValue)}%)' : ''}:',
          '-${Fmt.money(sale.discountAmount)}',
          false,
        ),
      ('JAMI:', Fmt.money(sale.total), true),
      if (usd) ('Dollarda:', Money.usd(sale.total / sale.usdRate), true),
      if (usd) ('Kurs:', '1\$ = ${Fmt.money(sale.usdRate)}', false),
    ];
  }

  static List<(String, String, bool)> _payments(SaleWithItems s, StoreInfo store) {
    final sale = s.sale;
    final rate = sale.usdRate;
    return [
      ("To'lov turi:", PaymentType.fromCode(sale.paymentType).label, false),
      if (sale.paidCash > 0) ('Naqd:', Fmt.money(sale.paidCash), false),
      if (sale.paidUsd > 0 && rate > 0)
        ('Dollar:', '${Money.usd(sale.paidUsd)} = ${Fmt.money((sale.paidUsd * rate).round())}', false),
      if (sale.paidCard > 0) ('Karta:', Fmt.money(sale.paidCard), false),
      if (sale.paidTransfer > 0) ("O'tkazma:", Fmt.money(sale.paidTransfer), false),
      if (sale.debtAmount > 0) ('Nasiyaga (qarz):', Fmt.money(sale.debtAmount), true),
      if (sale.changeAmount > 0) ('Qaytim:', Fmt.money(sale.changeAmount), true),
      ('Tovarlar soni:', Fmt.qty(sale.itemCount), false),
    ];
  }

  static pw.Widget _kv((String, String, bool) r, double base) {
    final big = r.$1 == 'JAMI:';
    final style = pw.TextStyle(
      fontSize: big ? base + 3 : base,
      fontWeight: r.$3 ? pw.FontWeight.bold : null,
    );
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(child: pw.Text(r.$1, style: style)),
          pw.SizedBox(width: 6),
          // Uzun ism (mijoz) tor lentada ham sig'sin.
          if (r.$1 == 'Mijoz:')
            pw.Expanded(flex: 4, child: pw.Text(r.$2, style: style, textAlign: pw.TextAlign.right))
          else
            pw.Text(r.$2, style: style, textAlign: pw.TextAlign.right),
        ],
      ),
    );
  }
}
