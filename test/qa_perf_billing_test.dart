import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vaani/core/di/injector.dart';
import 'package:vaani/features/auth/repositories/shop_repository.dart';
import 'package:vaani/features/billing/screens/billing_screen.dart';
import 'package:vaani/features/customers/repositories/customer_repository.dart';
import 'package:vaani/features/subscription/repositories/subscription_repository.dart';
import 'package:vaani/features/subscription/services/subscription_api_client.dart';
import 'package:vaani/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/core/utils/money.dart';
import 'package:vaani/features/billing/repositories/invoice_repository.dart';
import 'package:vaani/features/billing/services/invoice_pdf_helper.dart';
import 'package:vaani/features/inventory/repositories/item_repository.dart';
import 'package:vaani/l10n/generated/app_localizations_en.dart';
import 'package:vaani/shared/models/cart_item.dart';
import 'package:vaani/shared/models/invoice.dart';

/// Repeatable host-side timing of billing operations on synthetic SQLite.
/// Use the same file on functional-baseline-v1 and the candidate.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final now = DateTime(2026, 12, 10);

  Future<void> seedCatalogue() async {
    await DatabaseHelper.openInMemoryForTesting();
    final db = await DatabaseHelper.instance.database;
    final stamp = now.toIso8601String();
    await db.insert('shops', {
      'id': 1,
      'name': 'Synthetic shop',
      'owner_name': 'Test',
      'phone': '9000000000',
      'created_at': stamp,
      'updated_at': stamp,
    });
    final batch = db.batch();
    for (var i = 0; i < 1000; i++) {
      batch.insert('items', {
        'shop_id': 1,
        'name': 'Synthetic product $i',
        'selling_price': 20.0,
        'cost_price': 10.0,
        'gst_rate': 5.0,
        'stock_quantity': 500,
        'created_at': stamp,
        'updated_at': stamp,
      });
    }
    await batch.commit(noResult: true);
  }

  test('billing operations benchmark with 1000 products', () async {
    await seedCatalogue();
    final items = ItemRepository();
    final invoices = InvoiceRepository();
    final timings = <String, List<int>>{};
    Future<T> measure<T>(String label, Future<T> Function() run) async {
      final watch = Stopwatch()..start();
      final result = await run();
      timings.putIfAbsent(label, () => []).add(watch.elapsedMicroseconds);
      return result;
    }

    for (var sample = 0; sample < 8; sample++) {
      final catalogue =
          await measure('New Bill catalogue load', () => items.getAllItems(1));
      expect(catalogue, hasLength(1000));
      final matches = await measure('Product repository search',
          () => items.searchItems(1, 'product 99'));
      expect(matches, isNotEmpty);

      final cart =
          catalogue.take(10).map((item) => CartItem(item: item)).toList();
      final totals =
          await measure('100 cart quantity and total updates', () async {
        InvoiceTotals? totals;
        for (var i = 0; i < 100; i++) {
          cart[i % cart.length].quantity = 1 + i % 5;
          totals = Money.computeInvoice([
            for (final line in cart)
              MoneyLine(line.effectivePrice, line.quantity, line.item.gstRate),
          ]);
        }
        return totals!;
      });

      final saved = await measure('Invoice generation and save', () async {
        final total = Money.fromPaise(totals.grandTotal);
        return invoices.createInvoice(
          invoice: Invoice(
            invoiceNumber: await invoices.getNextInvoiceNumber(1),
            shopId: 1,
            subtotal: Money.fromPaise(totals.subtotal),
            gstAmount: Money.fromPaise(totals.gst),
            grandTotal: total,
            receivedAmount: total,
            createdAt: now,
          ),
          cartItems: cart,
        );
      });

      final preview =
          await measure('Preview preparation (read and PDF)', () async {
        final bill = (await invoices.getInvoiceById(saved.id!))!;
        return InvoicePdfHelper.buildPdfBytes(
          l10n: AppLocalizationsEn(),
          shop: null,
          invoiceNumber: bill.invoiceNumber,
          invoiceDate: bill.createdAt,
          customer: null,
          paymentMode: bill.paymentMode,
          subtotal: bill.subtotal,
          gstAmount: bill.gstAmount,
          discountAmount: bill.discountAmount,
          grandTotal: bill.grandTotal,
          items: [
            for (final item in bill.items)
              (
                name: item.itemName,
                qty: item.quantity,
                price: item.sellingPrice,
                total: item.lineTotal
              ),
          ],
        );
      });
      expect(preview.length, greaterThan(1000));
    }

    for (final entry in timings.entries) {
      final samples = entry.value.skip(1).toList()..sort();
      final median = samples[samples.length ~/ 2] / 1000;
      // ignore: avoid_print
      print(
          '${entry.key}: ${median.toStringAsFixed(3)} ms median (7 warm samples)');
    }
  });

  testWidgets('New Bill interactive search and cart frame benchmark',
      (tester) async {
    dotenv.testLoad(fileInput: 'BACKEND_API_BASE_URL=');
    SharedPreferences.setMockInitialValues(
        {'shop_id': 1, 'billing_grid_view': false});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const tts = MethodChannel('flutter_tts');
    messenger.setMockMethodCallHandler(tts, (_) async => 1);
    addTearDown(() => messenger.setMockMethodCallHandler(tts, null));
    final repository = ItemRepository();
    getIt.registerSingleton<ItemRepository>(repository);
    getIt.registerSingleton<CustomerRepository>(CustomerRepository());
    getIt.registerSingleton<SubscriptionRepository>(
      SubscriptionRepository(SubscriptionApiClient(''), ShopRepository()),
    );
    addTearDown(() => getIt.reset());

    final item = (await tester.runAsync(() async {
      await seedCatalogue();
      return (await repository.getAllItems(1)).first;
    }))!;
    final container = ProviderContainer();
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: BillingScreen(),
      ),
    ));
    for (var wait = 0;
        wait < 200 && find.text(item.name).evaluate().isEmpty;
        wait++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump();
    }
    expect(find.text(item.name), findsOneWidget);
    final search = find.byType(TextField).first;
    final searches = <int>[];
    final cartFrames = <int>[];
    for (var i = 0; i < 8; i++) {
      final query = i.isEven ? 'Synthetic product 999' : item.name;
      final searchClock = Stopwatch()..start();
      await tester.enterText(search, query);
      await tester.pump();
      searches.add(searchClock.elapsedMicroseconds);
      expect(
        find.byWidgetPredicate((widget) => widget is Text && widget.data == query),
        findsOneWidget,
      );

      final cartClock = Stopwatch()..start();
      container.read(cartProvider.notifier).addItem(item);
      await tester.pump();
      cartFrames.add(cartClock.elapsedMicroseconds);
      expect(container.read(cartProvider).single.quantity, i + 1);
    }
    for (final (label, values) in [
      ('New Bill search and widget frame', searches),
      ('Cart mutation and widget frame', cartFrames),
    ]) {
      final samples = values.skip(1).toList()..sort();
      // ignore: avoid_print
      print(
          '$label: ${(samples[samples.length ~/ 2] / 1000).toStringAsFixed(3)} ms median (7 warm samples)');
    }
  });
}
