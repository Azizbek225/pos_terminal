import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_terminal/core/constants.dart';
import 'package:pos_terminal/data/database.dart';
import 'package:pos_terminal/features/pos/widgets/cart_view.dart';
import 'package:pos_terminal/services/checkout_service.dart';
import 'package:pos_terminal/state/cart.dart';
import 'package:pos_terminal/state/providers.dart';

import 'test_helpers.dart';

class _FakeAuth extends AuthNotifier {
  _FakeAuth(this.user);
  final User user;
  @override
  User? build() => user;
}

/// Savatdagi tovar narxini faqat shu chek uchun o'zgartirish.
void main() {
  group('savdo', () {
    late TestEnv env;
    late User admin;
    late User cashier;
    late Product p;
    setUp(() async {
      env = TestEnv();
      admin = await env.users.login('admin', 'admin123');
      await env.users.save(username: 'kassir1', fullName: 'Kassir Bir', role: UserRole.cashier, password: '1234');
      cashier = await env.users.login('kassir1', '1234');
      p = await env.addProduct('Qozon', price: 100000, cost: 60000, stock: 50);
    });
    tearDown(() => env.close());

    Future<void> rejects(CartState cart) => expectLater(
          env.checkout.checkout(cart: cart, payment: PaymentInput(cash: cart.total), cashier: cashier),
          throwsA(isA<CheckoutException>()),
        );
    CartState cartOf(int price, {User? by, DiscountType type = DiscountType.none, double value = 0}) => CartState(
          lines: [CartLine(product: p, qty: 2, customPrice: price, priceApprovedBy: by)],
          discountType: type,
          discountValue: value,
        );

    test("chekda yangi narx, bazada eski narx; jurnalga yoziladi", () async {
      final s = await env.checkout
          .checkout(cart: cartOf(90000), payment: const PaymentInput(cash: 180000), cashier: cashier);
      expect(s.sale.total, 180000);
      expect(s.sale.discountAmount, 0);
      expect(s.items.single.price, 90000);
      expect(s.items.single.lineTotal, 180000);
      expect((await env.products.byId(p.id))!.salePrice, 100000);
      final log = (await env.db.select(env.db.auditLog).get()).singleWhere((a) => a.action == 'cart_price_changed');
      expect(log.details, allOf(contains(s.sale.receiptNo), contains('100 000'), contains('90 000')));
    });

    test("kassir: 20% gacha va oshirish mumkin, ko'pi admin tasdig'i bilan", () async {
      for (final ok in [80000, 150000]) {
        await env.checkout.checkout(cart: cartOf(ok), payment: PaymentInput(cash: ok * 2), cashier: cashier);
      }
      await rejects(cartOf(79000));
      await rejects(cartOf(0));
      await rejects(cartOf(50000, by: cashier));
      await env.checkout.checkout(cart: cartOf(50000, by: admin), payment: const PaymentInput(cash: 100000), cashier: cashier);
      await env.checkout.checkout(cart: cartOf(50000), payment: const PaymentInput(cash: 100000), cashier: admin);
    });

    test("narx va chegirma birga 20% cheklovni aylanib o'tmaydi", () async {
      await rejects(cartOf(85000, type: DiscountType.percent, value: 10));
      final approved =
          cartOf(85000, type: DiscountType.percent, value: 10).copyWith(discountApprovedBy: () => admin);
      final s = await env.checkout
          .checkout(cart: approved, payment: const PaymentInput(cash: 153000), cashier: cashier);
      expect(s.sale.total, 153000);
    });

    test("doimiy mijoz skidkasi yangi narxdan hisoblanadi, 20% ga qo'shilmaydi", () async {
      final c = await env.customers.save(name: 'Anvar', discountPercent: 10);
      final cart = cartOf(80000, type: DiscountType.percent, value: 10)
          .copyWith(customer: () => c, discountFromCustomer: true);
      final s = await env.checkout.checkout(cart: cart, payment: const PaymentInput(cash: 144000), cashier: cashier);
      expect(s.sale.total, 144000);
      await rejects(cartOf(79000, type: DiscountType.percent, value: 10)
          .copyWith(customer: () => c, discountFromCustomer: true));
    });

    test('qayta skanerlash va miqdor yangi narxni saqlaydi, asl narxga qaytadi', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final n = c.read(cartProvider.notifier);
      n.add(p);
      n.setPrice(p.id, 90000);
      n.add(p);
      n.increment(p.id);
      expect(c.read(cartProvider).total, 270000);
      n.setPrice(p.id, null);
      expect(c.read(cartProvider).total, 300000);
      expect(c.read(cartProvider).lines.single.priceChanged, isFalse);
    });
  });

  group('oyna', () {
    Future<ProviderContainer> open(WidgetTester tester, Size size, {required bool asAdmin}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final env = TestEnv(NativeDatabase.memory());
      late User user;
      late Product p;
      await tester.runAsync(() async {
        user = await env.users.login('admin', 'admin123');
        if (!asAdmin) {
          await env.users.save(username: 'kassir1', fullName: 'Kassir', role: UserRole.cashier, password: '1234');
          user = await env.users.login('kassir1', '1234');
        }
        p = await env.addProduct("Elektr isitgich 2000 Vt uch bosqichli termostat bilan", price: 100000, barcode: '4780000000017');
      });
      final c = ProviderContainer(overrides: [
        databaseProvider.overrideWithValue(env.db),
        authProvider.overrideWith(() => _FakeAuth(user)),
      ]);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(home: Scaffold(body: CartView())),
      ));
      c.read(cartProvider.notifier).add(p);
      await tester.pump();
      await tester.tap(find.byKey(ValueKey('cart-price-${p.id}')));
      await tester.pumpAndSettle();
      return c;
    }

    Future<void> close(WidgetTester tester, ProviderContainer c) async {
      await tester.pumpWidget(const SizedBox());
      c.dispose();
      await tester.pump(const Duration(seconds: 1));
    }

    for (final size in const [Size(1000, 800), Size(360, 740)]) {
      testWidgets('narx qatorda o\'zgaradi va tiklanadi (${size.width.toInt()})', (tester) async {
        final c = await open(tester, size, asAdmin: false);
        await tester.enterText(find.byType(TextField), '0');
        await tester.tap(find.text("Qo'llash"));
        await tester.pump();
        expect(find.text("Narx 0 dan katta bo'lishi kerak"), findsOneWidget);
        await tester.enterText(find.byType(TextField), '4780000000017');
        await tester.tap(find.text("Qo'llash"));
        await tester.pump();
        expect(find.text('Narx juda katta'), findsOneWidget);
        await tester.enterText(find.byType(TextField), '90 000');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(c.read(cartProvider).total, 90000);
        expect(find.textContaining('90 000'), findsWidgets);
        expect(tester.takeException(), isNull);

        await tester.tap(find.textContaining('100 000'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Asl narxga qaytarish'));
        await tester.pumpAndSettle();
        expect(c.read(cartProvider).total, 100000);
        await close(tester, c);
      });
    }

    testWidgets("kassir 20% dan ko'p tushirsa admin tasdig'i so'raladi", (tester) async {
      final c = await open(tester, const Size(1000, 800), asAdmin: false);
      await tester.enterText(find.byType(TextField), '50000');
      await tester.pump();
      expect(find.textContaining("Admin tasdig'i talab"), findsOneWidget);
      await tester.tap(find.text("Qo'llash"));
      await tester.pumpAndSettle();
      expect(find.text('Admin login'), findsOneWidget);
      await tester.tap(find.text('Bekor qilish').last);
      await tester.pumpAndSettle();
      expect(c.read(cartProvider).total, 100000);
      await close(tester, c);
    });

    testWidgets('admin tasdiqsiz tushira oladi', (tester) async {
      final c = await open(tester, const Size(1000, 800), asAdmin: true);
      await tester.enterText(find.byType(TextField), '50000');
      await tester.tap(find.text("Qo'llash"));
      await tester.pumpAndSettle();
      expect(c.read(cartProvider).total, 50000);
      expect(c.read(cartProvider).lines.single.priceApprovedBy, isNotNull);
      await close(tester, c);
    });
  });
}
