import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_terminal/data/database.dart';
import 'package:pos_terminal/features/pos/widgets/product_search_field.dart';
import 'package:pos_terminal/state/providers.dart';
import 'package:pos_terminal/services/scanner/barcode_listener.dart';
import 'package:pos_terminal/services/scanner/scan_text.dart';

import 'test_helpers.dart';

void main() {
  test("rus klaviaturada yozilgan kod lotinchaga qaytariladi", () {
    expect(ScanText.toLatinLayout('4780000000017'), '4780000000017');
    expect(ScanText.hasCyrillic('ФИС-123'), isTrue);
    expect(ScanText.toLatinLayout('ФИС-123'), 'ABC-123');
    expect(ScanText.toLatinLayout('фис123'), 'abc123');
  });

  Future<List<String>> scan(WidgetTester tester, List<LogicalKeyboardKey> keys) async {
    final got = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: BarcodeKeyboardListener(onBarcode: got.add, child: const SizedBox()),
    ));
    for (final k in keys) {
      await tester.sendKeyEvent(k);
    }
    await tester.pump(const Duration(milliseconds: 300));
    return got;
  }

  const digits = [
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8,
    LogicalKeyboardKey.digit0,
    LogicalKeyboardKey.digit0,
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit7,
  ];

  testWidgets('USB skaner: Enter bilan', (tester) async {
    expect(await scan(tester, [...digits, LogicalKeyboardKey.enter]), ['4780017']);
  });

  testWidgets('USB skaner: Enter yubormasa ham kod olinadi', (tester) async {
    expect(await scan(tester, digits), ['4780017']);
  });

  testWidgets('USB skaner: Tab bilan tugasa ham', (tester) async {
    expect(await scan(tester, [...digits, LogicalKeyboardKey.tab]), ['4780017']);
  });

  testWidgets("qidiruv maydoni: skaner Enter bosmasa ham tovar savatga qo'shiladi", (tester) async {
    final env = TestEnv();
    final p = (await tester.runAsync(() => env.addProduct('Chelak', barcode: '4780000000017')))!;
    final picked = <Product>[];
    await tester.pumpWidget(ProviderScope(
      overrides: [databaseProvider.overrideWithValue(env.db)],
      child: MaterialApp(home: Scaffold(body: ProductSearchField(onPicked: picked.add))),
    ));
    // Skaner: har belgi bir zumda (Enter'siz), rus klaviaturasida ham raqamlar bir xil.
    var text = '';
    for (final ch in '4780000000017'.split('')) {
      text += ch;
      await tester.enterText(find.byType(TextField), text);
    }
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();
    expect(picked.map((e) => e.id), [p.id]);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(env.close);
  });
}
