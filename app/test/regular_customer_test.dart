import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_terminal/core/constants.dart';
import 'package:pos_terminal/data/database.dart';
import 'package:pos_terminal/data/repositories/customer_repository.dart';
import 'package:pos_terminal/features/pos/widgets/payment_dialog.dart';
import 'package:pos_terminal/services/checkout_service.dart';
import 'package:pos_terminal/services/printing/printer_config.dart';
import 'package:pos_terminal/services/printing/receipt_layout.dart';
import 'package:pos_terminal/services/printing/receipt_pdf.dart';
import 'package:pos_terminal/state/cart.dart';
import 'package:pos_terminal/state/providers.dart';

import 'test_helpers.dart';

/// Doimiy mijoz: ID raqam (brelok), skidka va chekdagi ism familiya.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('baza va savdo', () {
    late TestEnv env;
    late User admin;
    late User cashier;
    setUp(() async {
      env = TestEnv();
      admin = await env.users.login('admin', 'admin123');
      await env.users.save(username: 'kassir1', fullName: 'Kassir Bir', role: UserRole.cashier, password: '1234');
      cashier = await env.users.login('kassir1', '1234');
    });
    tearDown(() => env.close());

    test("mijoz ID bo'yicha topiladi, kod takrorlanmaydi", () async {
      final c = await env.customers.save(name: 'Anvar Karimov', cardCode: ' AB1001 ', discountPercent: 5);
      expect((await env.customers.findByCode('ab1001'))?.id, c.id);
      expect(await env.customers.findByCode(''), isNull);
      expect(await env.customers.findByCode('9999'), isNull);
      expect(() => env.customers.save(name: 'Boshqa', cardCode: 'ab1001'), throwsA(isA<CustomerException>()));
      await env.addProduct('Chelak', barcode: '4780000000017');
      expect(() => env.customers.save(name: 'Boshqa', cardCode: '4780000000017'), throwsA(isA<CustomerException>()));
      // Tahrirlash: o'z kodi xalaqit bermaydi; berilmagan maydonlar saqlanadi.
      await env.customers.save(id: c.id, name: 'Anvar Karimov', cardCode: 'AB1001', discountPercent: 7);
      final renamed = await env.customers.save(id: c.id, name: 'Anvar aka');
      expect(renamed.cardCode, 'AB1001');
      expect(renamed.discountPercent, 7);
      await env.customers.delete(c.id);
      expect(await env.customers.findByCode('AB1001'), isNull);
    });

    test('20% dan yuqori doimiy skidkani faqat Admin belgilaydi', () async {
      expect(() => env.customers.save(name: 'A', discountPercent: 30), throwsA(isA<CustomerException>()));
      expect(() => env.customers.save(name: 'A', discountPercent: 101, byAdmin: true), throwsA(isA<CustomerException>()));
      final c = await env.customers.save(name: 'A', discountPercent: 30, byAdmin: true);
      // Kassir boshqa ma'lumotini o'zgartirsa — skidka qoladi.
      expect((await env.customers.save(id: c.id, name: 'B', discountPercent: 30)).discountPercent, 30);

      final p = await env.addProduct('Qozon', price: 100000, stock: 5);
      final cart = CartState(
        lines: [CartLine(product: p, qty: 1)],
        discountType: DiscountType.percent,
        discountValue: 30,
        customer: c,
        discountFromCustomer: true,
      );
      final s = await env.checkout.checkout(cart: cart, payment: const PaymentInput(cash: 70000), cashier: cashier);
      expect(s.sale.total, 70000);
      // Bazadagidan katta yoki qo'lda berilgan 30% — tasdiqsiz o'tmaydi.
      for (final bad in [cart.copyWith(discountValue: 40), cart.copyWith(discountFromCustomer: false)]) {
        expect(
          () => env.checkout.checkout(cart: bad, payment: const PaymentInput(cash: 100000), cashier: cashier),
          throwsA(isA<CheckoutException>()),
        );
      }
    });

    test('chekda ism familiya, ID raqam va skidka chiqadi', () async {
      final p = await env.addProduct('Chelak', price: 50000, stock: 10);
      final c = await env.customers.save(name: 'Anvar Karimov', cardCode: '20001', discountPercent: 10);
      final s = await env.checkout.checkout(
        cart: CartState(
          lines: [CartLine(product: p, qty: 2)],
          discountType: DiscountType.percent,
          discountValue: 10,
          customer: c,
          discountFromCustomer: true,
        ),
        payment: const PaymentInput(cash: 90000),
        cashier: cashier,
      );
      expect((s.sale.customerId, s.sale.customerName, s.sale.customerCode), (c.id, 'Anvar Karimov', '20001'));
      expect(await env.customers.debtOf(c.id), 0);
      final text = ReceiptLayout.build(s, const StoreInfo(), width: 42).map((l) => l.text).join('\n');
      expect(text, matches(RegExp(r'Mijoz: +Anvar Karimov')));
      expect(text, matches(RegExp(r'Mijoz ID: +20001')));
      expect(text, contains('Chegirma (10%):'));
      for (final paper in DocPaper.values) {
        expect((await ReceiptPdf.build(s, const StoreInfo(), paper: paper)).length, greaterThan(1000));
      }
    });

    test("qo'lda yozilgan ism bazasiz ham chekda chiqadi, uzun ism kesilmaydi", () async {
      final p = await env.addProduct('Chelak', price: 50000, stock: 10);
      const name = "Abdurahmonova Gulchehra Shavkatjon qizi";
      final s = await env.checkout.checkout(
        cart: CartState(lines: [CartLine(product: p, qty: 1)], customerText: '  $name '),
        payment: const PaymentInput(cash: 50000),
        cashier: cashier,
      );
      expect((s.sale.customerId, s.sale.customerName, s.sale.customerCode), ('', name, ''));
      final lines = ReceiptLayout.build(s, const StoreInfo(), width: 32).map((l) => l.text).toList();
      expect(lines.every((l) => l.length <= 32), isTrue);
      expect(lines.join(' ').replaceAll(RegExp(' +'), ' '), contains('Mijoz: $name'));
      final plain = await env.checkout.checkout(
        cart: CartState(lines: [CartLine(product: p, qty: 1)]),
        payment: const PaymentInput(cash: 50000),
        cashier: admin,
      );
      expect(ReceiptLayout.build(plain, const StoreInfo()).any((l) => l.text.contains('Mijoz')), isFalse);
    });

    test('v7 baza v8 ga yangilanadi, mijozlar saqlanadi', () async {
      final dir = await Directory.systemTemp.createTemp('pos_mig8');
      final file = File('${dir.path}/db.sqlite');
      final db1 = AppDatabase(NativeDatabase(file));
      await CustomerRepository(db1, () async => 'd').save(name: 'Eski mijoz');
      await db1.customStatement('DROP INDEX idx_customers_card');
      await db1.customStatement('ALTER TABLE customers DROP COLUMN card_code');
      await db1.customStatement('ALTER TABLE customers DROP COLUMN discount_percent');
      await db1.customStatement('ALTER TABLE sales DROP COLUMN customer_code');
      await db1.customStatement('PRAGMA user_version = 7');
      await db1.close();
      final db2 = AppDatabase(NativeDatabase(file));
      final c = await db2.select(db2.customers).getSingle();
      expect((c.name, c.cardCode, c.discountPercent), ('Eski mijoz', '', 0));
      expect(await db2.select(db2.sales).get(), isEmpty);
      await db2.close();
      await dir.delete(recursive: true);
    });
  });

  group("to'lov oynasi", () {
    // Standart test shrifti juda keng — haqiqiy shrift bilan o'lchaymiz.
    setUpAll(() => (FontLoader('Roboto')..addFont(rootBundle.load('assets/fonts/Roboto-Regular.ttf'))).load());

    late TestEnv env;
    late ProviderContainer container;
    PaymentResult? result;

    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 4; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await t.pump(const Duration(milliseconds: 150));
      }
    }

    /// USB skaner: klaviatura hodisasi va (haqiqiy maydondagidek) matnga yozilishi.
    Future<void> scan(WidgetTester t, String code) async {
      for (final ch in code.split('')) {
        final f = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>();
        final handled = await t.sendKeyEvent(LogicalKeyboardKey(ch.codeUnitAt(0)), character: ch);
        if (!handled && f != null) {
          t.testTextInput.enterText(f.controller.text + ch);
        }
      }
      if (!await t.sendKeyEvent(LogicalKeyboardKey.enter)) {
        await t.testTextInput.receiveAction(TextInputAction.done);
      }
      await settle(t);
    }

    Future<Customer> open(WidgetTester t, {Size size = const Size(1280, 900)}) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      env = TestEnv();
      result = null;
      final (p, c) = (await t.runAsync(() async => (
            await env.addProduct('Chelak', price: 50000, stock: 10),
            await env.customers.save(name: 'Anvar Karimov', cardCode: '20001234', discountPercent: 10),
          )))!;
      container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(env.db)]);
      container.read(cartProvider.notifier).add(p, qty: 2);
      await t.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => result = await showPaymentDialog(context),
                child: const Text('ochish'),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.text('ochish'));
      await settle(t);
      return c;
    }

    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      container.dispose();
      await t.pump(const Duration(seconds: 1));
      await t.runAsync(env.close);
    }

    String cash(WidgetTester t) =>
        t.widget<TextField>(find.widgetWithText(TextField, 'Mijoz bergan naqd pul')).controller!.text;

    testWidgets('brelok naqd maydonida skanerlansa: mijoz, skidka; summa buzilmaydi', (t) async {
      final c = await open(t);
      expect(cash(t), '100000');
      await scan(t, '20001234');
      expect(container.read(cartProvider).customer?.id, c.id);
      expect(find.text('Anvar Karimov'), findsOneWidget);
      expect(find.textContaining('Mijoz skidkasi: -10 000'), findsOneWidget);
      expect(cash(t), '90000');
      expect(result, isNull, reason: 'skanerning Enter tugmasi to\'lovni tasdiqlamasin');
      // Mijoz olib tashlansa — skidka ham ketadi.
      await t.tap(find.byTooltip('Boshqa mijoz'));
      await settle(t);
      expect(cash(t), '100000');
      await t.tap(find.text('Tasdiqlash (Enter)'));
      await settle(t);
      expect(result?.payment.cash, 100000);
      await close(t);
    });

    testWidgets("noma'lum brelok: yangi mijoz formasi shu kod bilan ochiladi", (t) async {
      await open(t);
      await scan(t, '77770001');
      expect(cash(t), '100000');
      expect(find.textContaining("77770001 — bunday mijoz bazada yo'q"), findsOneWidget);
      await t.tap(find.text("Mijoz qo'shish"));
      await settle(t);
      await t.enterText(find.widgetWithText(TextField, 'Ism familiya'), 'Dilnoza Aliyeva');
      await t.enterText(find.widgetWithText(TextField, 'Doimiy skidka (ixtiyoriy)'), '5');
      await t.tap(find.text('Saqlash'));
      await settle(t);
      final cart = container.read(cartProvider);
      expect((cart.customer?.name, cart.customer?.cardCode, cart.total), ('Dilnoza Aliyeva', '77770001', 95000));
      await close(t);
    });

    testWidgets("ism qo'lda yoziladi; ID raqam yozib Enter bosilsa mijoz topiladi", (t) async {
      final c = await open(t, size: const Size(390, 844));
      final field = find.widgetWithText(TextField, 'Mijoz: ism familiya yoki ID');
      await t.tap(field);
      await t.enterText(field, 'Anvar');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await settle(t);
      expect(container.read(cartProvider).customer, isNull, reason: "o'xshash ism o'zi tanlanmasin");
      expect(container.read(cartProvider).customerName, 'Anvar');
      // Ism yozib turganda skanerlansa — kod ism maydonida qolmaydi.
      await scan(t, '99998888');
      expect(container.read(cartProvider).customerName, 'Anvar');
      await t.enterText(field, '20001234');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await settle(t);
      expect(container.read(cartProvider).customer?.id, c.id);
      await close(t);
    });

    testWidgets('juda katta naqd summa tasdiqlanmaydi', (t) async {
      await open(t);
      await t.enterText(find.widgetWithText(TextField, 'Mijoz bergan naqd pul'), '4780000000017');
      await t.tap(find.text('Tasdiqlash (Enter)'));
      await settle(t);
      expect(result, isNull);
      expect(find.textContaining('juda katta'), findsOneWidget);
      await close(t);
    });
  });

  test("savat: mijoz skidkasi, qo'lda berilgan kattaroq chegirma saqlanadi", () async {
    final env = TestEnv();
    final p = await env.addProduct('Chelak', price: 100000);
    final c = await env.customers.save(name: 'Anvar', discountPercent: 10);
    final container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(env.db)]);
    final cart = container.read(cartProvider.notifier);
    CartState state() => container.read(cartProvider);
    // Avval brelok, keyin tovar.
    cart.setCustomer(c);
    cart.add(p);
    expect(state().total, 90000);
    cart.setDiscount(DiscountType.percent, 15);
    cart.setCustomer(c);
    expect(state().total, 85000);
    cart.setDiscount(DiscountType.percent, 5);
    cart.setCustomer(c);
    expect(state().total, 90000);
    cart.remove(p.id);
    cart.add(p);
    expect(state().total, 90000);
    cart.setCustomer(null);
    expect(state().total, 100000);
    cart.clear();
    expect(state().customerName, '');
    container.dispose();
    await env.close();
  });
}
