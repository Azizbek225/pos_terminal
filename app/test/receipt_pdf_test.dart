import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pos_terminal/core/constants.dart';
import 'package:pos_terminal/data/database.dart';
import 'package:pos_terminal/services/printing/escpos_builder.dart';
import 'package:pos_terminal/services/printing/printer_config.dart';
import 'package:pos_terminal/services/printing/receipt_layout.dart';
import 'package:pos_terminal/services/printing/receipt_pdf.dart';
import 'package:pos_terminal/services/printing/receipt_share.dart';
import 'package:pos_terminal/state/cart.dart';

import 'test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TestEnv env;
  late User admin;

  setUp(() async {
    env = TestEnv();
    admin = await env.users.login('admin', 'admin123');
  });

  tearDown(() => env.close());

  test("oddiy printer sozlamasi: nom bo'sh bo'lsa ham yoqilgan, qog'oz formati saqlanadi", () {
    const cfg = PrinterConfig(connection: PrinterConnection.document, docPaper: DocPaper.a5);
    expect(cfg.enabled, isTrue);
    expect(cfg.isDocument, isTrue);
    final back = PrinterConfig.fromJson(cfg.toJson());
    expect(back.connection, PrinterConnection.document);
    expect(back.docPaper, DocPaper.a5);
    // Eski sozlamalarda docPaper yo'q — A4.
    expect(PrinterConfig.fromJson({'connection': 'document'}).docPaper, DocPaper.a4);
    expect(const PrinterConfig(connection: PrinterConnection.network).enabled, isFalse);
  });

  test('chek PDF: A4, A5 va lenta, logo bilan', () async {
    final p = await env.addProduct("Bolg'a — Ўзбекча nom", price: 45000, stock: 10);
    final sale = await env.checkout.checkout(
      cart: CartState(lines: [CartLine(product: p, qty: 3)]),
      payment: const PaymentInput(cash: 200000),
      cashier: admin,
    );
    final logo = File('assets/images/logo.png').readAsBytesSync();
    final store = StoreInfo(name: "Xorazm do'koni", phone: '+998912773707', logo: logo, showUsd: true);
    for (final paper in DocPaper.values) {
      final pdf = await ReceiptPdf.build(sale, store, paper: paper);
      expect(String.fromCharCodes(pdf.sublist(0, 5)), '%PDF-', reason: paper.code);
      expect(pdf.length, greaterThan(1000));
    }
    final copy = await ReceiptPdf.build(sale, const StoreInfo(), copy: true);
    expect(String.fromCharCodes(copy.sublist(0, 5)), '%PDF-');
    final test = await ReceiptPdf.testPage(const PrinterConfig(connection: PrinterConnection.document), store);
    expect(String.fromCharCodes(test.sublist(0, 5)), '%PDF-');
  });

  test('termoprinter uchun logo oq-qora rasmga aylanadi', () {
    final logo = File('assets/images/logo.png').readAsBytesSync();
    final mono = EscPosBuilder.thermalLogo(logo, 400)!;
    expect(mono.width, 400);
    expect(mono.width % 8, 0);
    var black = 0;
    for (final px in mono) {
      expect(px.r == 0 || px.r == 255, isTrue);
      if (px.r == 0) black++;
    }
    final share = black / (mono.width * mono.height);
    // To'q sariq fon oq bo'lib qoladi — rasm butunlay qora bo'lmasligi kerak.
    expect(share, inInclusiveRange(0.05, 0.6));
    expect(EscPosBuilder.thermalLogo(logo, 290)!.width, 288);
    expect(img.decodePng(img.encodePng(mono)), isNotNull);
  });

  test("ESC/POS chek logo bilan va logosiz yig'iladi", () async {
    final p = await env.addProduct('Mix', price: 1000, stock: 10);
    final sale = await env.checkout.checkout(
      cart: CartState(lines: [CartLine(product: p, qty: 1)]),
      payment: const PaymentInput(cash: 1000),
      cashier: admin,
    );
    const cfg = PrinterConfig(connection: PrinterConnection.network, address: '1.2.3.4');
    final lines = ReceiptLayout.build(sale, const StoreInfo(), width: cfg.charsPerLine);
    final plain = await EscPosBuilder.build(lines, cfg);
    final logo = File('assets/images/logo.png').readAsBytesSync();
    final withLogo = await EscPosBuilder.build(lines, cfg, logo: logo);
    expect(withLogo.length, greaterThan(plain.length + 1000));
    expect(SaleStatus.completed.code, sale.sale.status);
  });

  test("Telegram rasmi: shaffof joy oq bo'ladi, yozuv qora qoladi", () {
    // 2x1: shaffof piksel va qora (yozuv) piksel.
    final rgba = Uint8List.fromList([0, 0, 0, 0, 0, 0, 0, 255]);
    final png = img.decodePng(ReceiptShare.onWhitePng(2, 1, rgba))!;
    expect(png.numChannels, 3);
    expect(png.getPixel(0, 0).r, 255);
    expect(png.getPixel(1, 0).r, 0);
  });
}
