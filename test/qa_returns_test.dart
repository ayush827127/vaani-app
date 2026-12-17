import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/core/di/injector.dart';
import 'package:vaani/core/theme/app_theme.dart';
import 'package:vaani/features/billing/screens/bill_detail_screen.dart';
import 'package:vaani/l10n/generated/app_localizations.dart';
import 'package:vaani/l10n/generated/app_localizations_en.dart';
import 'package:vaani/l10n/generated/app_localizations_hi.dart';
import 'package:vaani/core/utils/money.dart';
import 'package:vaani/features/billing/repositories/invoice_repository.dart';
import 'package:vaani/features/customers/repositories/customer_repository.dart';
import 'package:vaani/features/inventory/repositories/item_repository.dart';
import 'package:vaani/shared/models/cart_item.dart';
import 'package:vaani/shared/models/customer.dart';
import 'package:vaani/shared/models/invoice.dart';
import 'package:vaani/shared/models/item.dart';

/// QA-RET-01 / QA-RET-02 regression: cumulative, over-return-proof, paise-exact.
/// Several items are created first so invoice_item ids differ from item ids
/// (the original bug updated `invoice_items WHERE id = <item id>`, which only
/// worked by coincidence when both ids were 1).
void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  const shopId = 1;
  late InvoiceRepository invoices;
  late ItemRepository items;
  late CustomerRepository customers;
  late Item filler; // consumes item/invoice ids
  late Item pen; // 14.00 @ 12%
  late Item rice; // 33.33 @ 5%
  late int customerId;

  Future<Item> mk(String name, double price, double gst, {int stock = 100}) async {
    final id = await items.insertItem(Item(
      shopId: shopId, name: name, sellingPrice: price, gstRate: gst, costPrice: 1,
      stockQuantity: stock, createdAt: DateTime.now(), updatedAt: DateTime.now()));
    return (await items.getItemById(id))!;
  }

  Future<Invoice> sell(List<CartItem> cart,
      {double received = -1, String discountType = 'none', double discountValue = 0,
      int? cust}) async {
    final t = Money.computeInvoice(
      [for (final c in cart) MoneyLine(c.effectivePrice, c.quantity, c.item.gstRate)],
      discountType: discountType, discountValue: discountValue);
    final grand = Money.fromPaise(t.grandTotal);
    final rec = received < 0 ? grand : received;
    final pending = Money.round2(grand - rec);
    final inv = Invoice(
      invoiceNumber: await invoices.getNextInvoiceNumber(shopId),
      shopId: shopId, customerId: cust, customerName: cust == null ? 'Walk-in' : 'Ramesh',
      subtotal: Money.fromPaise(t.subtotal), discountType: discountType, discountValue: discountValue,
      discountAmount: Money.fromPaise(t.discount), gstAmount: Money.fromPaise(t.gst),
      grandTotal: grand, receivedAmount: rec, pendingAmount: pending,
      paymentMode: 'cash', status: pending == 0 ? 'paid' : (rec > 0 ? 'partial_paid' : 'pending'),
      createdAt: DateTime.now());
    return invoices.createInvoice(
      invoice: inv, cartItems: cart, customerId: cust,
      newOutstanding: cust == null ? null : pending, newAdvanceBalance: cust == null ? null : 0,
      paymentTransactions: const []);
  }

  Future<Invoice> reload(int id) async => (await invoices.getInvoiceById(id))!;
  Future<int> stock(Item i) async => (await items.getItemById(i.id!))!.stockQuantity;

  setUp(() async {
    await DatabaseHelper.openInMemoryForTesting();
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toIso8601String();
    await db.insert('shops', {'id': shopId, 'name': 'T', 'owner_name': 'O', 'phone': '9999999999', 'created_at': now, 'updated_at': now});
    invoices = InvoiceRepository(); items = ItemRepository(); customers = CustomerRepository();
    filler = await mk('Filler', 1, 0);
    pen = await mk('Pen', 14, 12);
    rice = await mk('Rice', 33.33, 5);
    customerId = await customers.insertCustomer(Customer(
      shopId: shopId, name: 'Ramesh', phone: '9111111111', createdAt: DateTime.now(), updatedAt: DateTime.now()));
    // burn invoice + invoice_item ids so they differ from item ids
    await sell([CartItem(item: filler, quantity: 1), CartItem(item: filler, quantity: 1)]);
    await sell([CartItem(item: filler, quantity: 1)]);
  });

  testWidgets('cancel bill shows its confirmation dialog', (tester) async {
    final invoiceId = (await tester.runAsync(
        () async => (await sell([CartItem(item: pen, quantity: 2)])).id!))!;
    getIt.registerSingleton<InvoiceRepository>(invoices);
    addTearDown(() => getIt.unregister<InvoiceRepository>());
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: AppTheme.lightTheme,
      home: BillDetailScreen(invoiceId: invoiceId),
    ));
    final l10n = AppLocalizationsEn();
    for (var i = 0; i < 20 && find.text(l10n.billFinancialSummary).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump();
    }
    await tester.scrollUntilVisible(find.text(l10n.billCancelAction), 220);
    await tester.ensureVisible(find.text(l10n.billCancelAction));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.billCancelAction));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(l10n.billCancelPrompt), findsOneWidget);
    expect(find.text(l10n.billPreviewRefund), findsOneWidget);
    await tester.tap(find.text(l10n.billKeepAction));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  test('history distinguishes an evidenced full return from a void', () async {
    final returned = await sell([CartItem(item: pen, quantity: 2)], cust: customerId);
    final line = (await reload(returned.id!)).items.single;
    final impact = InvoiceRepository.reversalTotals(
      returned, [line], {line.id!: 1},
    );
    await invoices.returnItems(returned.id!, {line.id!: 1});
    final partial = await reload(returned.id!);
    expect(partial.returnState, 'partial');
    expect(Money.toPaise(partial.grandTotal), impact.grandTotal);
    final events = await invoices.getFinancialEvents(returned.id!);
    expect(events.map((event) => event.type), unorderedEquals(['return', 'refund']));
    expect(events.singleWhere((event) => event.type == 'refund').amount, 15.68);

    await invoices.returnItems(returned.id!, {line.id!: 1});
    expect((await reload(returned.id!)).returnState, 'returned');

    final voided = await sell([CartItem(item: pen)], cust: customerId);
    await invoices.voidInvoice(voided.id!);
    expect((await reload(voided.id!)).returnState, isNull);
    expect(
      (await invoices.getFinancialEvents(voided.id!)).map((event) => event.type),
      unorderedEquals(['void', 'refund']),
    );
    final listed = await invoices.getInvoicesByShopWithItemCounts(shopId);
    expect(listed.singleWhere((bill) => bill.id == returned.id).returnState, 'returned');
  });

  for (final locale in ['en', 'hi']) {
    testWidgets('financial history renders at narrow 2x in $locale', (tester) async {
      final invoiceId = (await tester.runAsync(() async {
        final invoice = await sell([CartItem(item: pen, quantity: 2)]);
        final item = (await reload(invoice.id!)).items.single;
        await invoices.returnItems(invoice.id!, {item.id!: 1});
        return invoice.id!;
      }))!;
      getIt.registerSingleton<InvoiceRepository>(invoices);
      addTearDown(() => getIt.unregister<InvoiceRepository>());
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
        locale: Locale(locale),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: locale == 'en' ? AppTheme.lightTheme : AppTheme.darkTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: BillDetailScreen(invoiceId: invoiceId),
      ));
      final l10n = locale == 'en' ? AppLocalizationsEn() : AppLocalizationsHi();
      for (var i = 0; i < 10 && find.text(l10n.billFinancialSummary).evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
      }
      expect(find.text(l10n.billPartialReturn), findsOneWidget);
      expect(find.text(l10n.billFinancialSummary), findsOneWidget);
      expect(find.text(l10n.billOriginalAmount), findsOneWidget);
      await tester.scrollUntilVisible(find.text(l10n.billHistory), 220);
      expect(find.text(l10n.billHistory), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  test('QA-RET-02: returned quantity is persisted per invoice line (ids differ from item ids)', () async {
    final inv = await sell([CartItem(item: pen, quantity: 3)]);
    final line = (await reload(inv.id!)).items.first;
    expect(line.id, isNot(pen.id), reason: 'test must not rely on coinciding ids');
    final before = await stock(pen);
    await invoices.returnItems(inv.id!, {line.id!: 1});
    expect((await reload(inv.id!)).items.first.returnedQuantity, 1);
    expect(await stock(pen), before + 1);
  });

  test('QA-RET-02: returns are cumulative and can never exceed the quantity sold', () async {
    final inv = await sell([CartItem(item: pen, quantity: 3)]);
    final lineId = (await reload(inv.id!)).items.first.id!;
    final base = await stock(pen);
    await invoices.returnItems(inv.id!, {lineId: 1});
    await invoices.returnItems(inv.id!, {lineId: 1});
    var r = await reload(inv.id!);
    expect(r.items.first.returnedQuantity, 2);
    // ask for far more than is left: clamps to the 1 remaining unit
    await invoices.returnItems(inv.id!, {lineId: 50});
    r = await reload(inv.id!);
    expect(r.items.first.returnedQuantity, 3);
    expect(await stock(pen), base + 3, reason: 'never more stock than was sold');
    expect(r.grandTotal, 0);
    expect(r.status, 'cancelled');
    // a further attempt on a fully returned bill is a no-op
    await invoices.returnItems(inv.id!, {lineId: 1});
    expect(await stock(pen), base + 3);
    expect((await reload(inv.id!)).grandTotal, greaterThanOrEqualTo(0));
  });

  test('QA-RET-01: partial return totals are paise-exact and satisfy grand = sub - disc + gst', () async {
    final inv = await sell([CartItem(item: pen, quantity: 3)]); // 42.00 + 5.04
    final lineId = (await reload(inv.id!)).items.first.id!;
    await invoices.returnItems(inv.id!, {lineId: 1});
    final r = await reload(inv.id!);
    expect(r.subtotal, 28.00);
    expect(r.gstAmount, 3.36);
    expect(r.grandTotal, 31.36);
    expect(Money.toPaise(r.grandTotal),
        Money.toPaise(r.subtotal) - Money.toPaise(r.discountAmount) + Money.toPaise(r.gstAmount));
    expect(r.receivedAmount + r.pendingAmount, closeTo(r.grandTotal, 0.0001));
    // paid in full earlier: the 15.68 overpayment is refunded (not left on the bill)
    expect(r.receivedAmount, 31.36);
    expect(r.pendingAmount, 0);
  });

  test('QA-RET-01: multi-slab bill with a percent discount stays consistent over successive returns', () async {
    final inv = await sell(
        [CartItem(item: pen, quantity: 5), CartItem(item: rice, quantity: 7)],
        discountType: 'percent', discountValue: 10);
    final lines = (await reload(inv.id!)).items;
    final penLine = lines.firstWhere((l) => l.itemId == pen.id).id!;
    final riceLine = lines.firstWhere((l) => l.itemId == rice.id).id!;
    for (final step in [
      {penLine: 2},
      {riceLine: 3},
      {penLine: 1, riceLine: 1},
    ]) {
      await invoices.returnItems(inv.id!, step);
      final r = await reload(inv.id!);
      final rem = [
        for (final l in r.items) MoneyLine(l.sellingPrice, l.quantity - l.returnedQuantity, l.gstRate)
      ].where((l) => l.qty > 0).toList();
      final expected = Money.computeInvoice(rem, discountType: 'percent', discountValue: 10);
      expect(Money.toPaise(r.grandTotal), expected.grandTotal);
      expect(Money.toPaise(r.gstAmount), expected.gst);
      expect(Money.toPaise(r.discountAmount), expected.discount);
      expect(Money.toPaise(r.subtotal), expected.subtotal);
    }
  });

  test('QA-RET: flat discount is prorated, never left in full on a smaller bill', () async {
    final inv = await sell([CartItem(item: pen, quantity: 4)], discountType: 'flat', discountValue: 8);
    final lineId = (await reload(inv.id!)).items.first.id!;
    await invoices.returnItems(inv.id!, {lineId: 2});
    final r = await reload(inv.id!);
    expect(r.subtotal, 28.00);
    expect(r.discountAmount, 4.00);
    await invoices.returnItems(inv.id!, {lineId: 1});
    final r2 = await reload(inv.id!);
    expect(r2.subtotal, 14.00);
    expect(r2.discountAmount, 2.00);
  });

  test('QA-RET: unpaid credit bill - returns reduce the customer due and never go negative', () async {
    final inv = await sell([CartItem(item: pen, quantity: 3)], received: 10, cust: customerId);
    final lineId = (await reload(inv.id!)).items.first.id!;
    Future<Customer> c() async => (await customers.getCustomerById(customerId))!;
    expect((await c()).totalOutstanding, closeTo(37.04, 0.001));
    await invoices.returnItems(inv.id!, {lineId: 1}); // grand 31.36, received 10 -> due 21.36
    expect((await c()).totalOutstanding, closeTo(21.36, 0.001));
    expect((await reload(inv.id!)).pendingAmount, closeTo(21.36, 0.001));
    await invoices.returnItems(inv.id!, {lineId: 5});
    expect((await c()).totalOutstanding, closeTo(0, 0.001));
    expect((await c()).advanceBalance, closeTo(10, 0.001), reason: 'the Rs10 actually paid becomes credit');
    expect((await reload(inv.id!)).grandTotal, 0);
  });

  test('QA-RET: two simultaneous submissions return the units only once', () async {
    final inv = await sell([CartItem(item: pen, quantity: 4)]);
    final lineId = (await reload(inv.id!)).items.first.id!;
    final base = await stock(pen);
    await Future.wait([
      invoices.returnItems(inv.id!, {lineId: 2}),
      invoices.returnItems(inv.id!, {lineId: 2}),
    ]);
    expect((await reload(inv.id!)).items.first.returnedQuantity, 2);
    expect(await stock(pen), base + 2);
  });

  test('QA-RET: void after a partial return restores only the remaining units', () async {
    final inv = await sell([CartItem(item: pen, quantity: 3)]);
    final lineId = (await reload(inv.id!)).items.first.id!;
    final base = await stock(pen);
    await invoices.returnItems(inv.id!, {lineId: 1});
    await invoices.voidInvoice(inv.id!);
    expect(await stock(pen), base + 3);
    expect((await reload(inv.id!)).items.first.returnedQuantity, 3);
  });
}
