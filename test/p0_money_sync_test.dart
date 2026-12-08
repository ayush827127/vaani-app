import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/core/utils/money.dart';
import 'package:vaani/features/billing/repositories/invoice_repository.dart';
import 'package:vaani/features/billing/repositories/payment_transaction_repository.dart';
import 'package:vaani/features/billing/utils/checkout_math.dart';
import 'package:vaani/features/customers/repositories/customer_repository.dart';
import 'package:vaani/features/inventory/repositories/item_repository.dart';
import 'package:vaani/features/sync/screens/sync_issues_screen.dart' show isQuotaConflict;
import 'package:vaani/shared/models/cart_item.dart';
import 'package:vaani/shared/models/customer.dart';
import 'package:vaani/shared/models/invoice.dart';
import 'package:vaani/shared/models/item.dart';
import 'package:vaani/shared/models/payment_transaction.dart';

/// P0 regressions: QA-FIN-01 (phantom dues / wrong status), customer ledger,
/// partial payments, returns, and offline-sync conflict persistence — run
/// against the real repositories on the production schema.
void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  const shopId = 1;
  late InvoiceRepository invoices;
  late CustomerRepository customers;
  late ItemRepository items;
  late PaymentTransactionRepository txns;
  late int customerId;

  Future<Item> newItem(String name, double price, double gst) async {
    final id = await items.insertItem(Item(
      shopId: shopId,
      name: name,
      sellingPrice: price,
      gstRate: gst,
      costPrice: 1,
      stockQuantity: 100000,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    ));
    return (await items.getItemById(id))!;
  }

  Future<Customer> cust() async => (await customers.getCustomerById(customerId))!;

  /// Exactly what PaymentBottomSheet does, via the shared CheckoutMath.
  Future<Invoice> checkout(List<CartItem> cart,
      {double? received, // null = pay the full displayed payable
      String discountType = 'none',
      double discountValue = 0,
      bool walkIn = false}) async {
    final c = walkIn ? null : await cust();
    final t = Money.computeInvoice(
      [for (final x in cart) MoneyLine(x.effectivePrice, x.quantity, x.item.gstRate)],
      discountType: discountType,
      discountValue: discountValue,
    );
    final m = CheckoutMath(
      grandTotal: Money.fromPaise(t.grandTotal),
      customerAdvance: c?.advanceBalance ?? 0,
      customerOutstanding: c?.totalOutstanding ?? 0,
      isWalkIn: walkIn,
      receivedTyped: received,
    );
    final inv = Invoice(
      invoiceNumber: await invoices.getNextInvoiceNumber(shopId),
      shopId: shopId,
      customerId: c?.id,
      customerName: c?.name ?? 'Walk-in Customer',
      subtotal: Money.fromPaise(t.subtotal),
      discountType: discountType,
      discountValue: discountValue,
      discountAmount: Money.fromPaise(t.discount),
      gstAmount: Money.fromPaise(t.gst),
      grandTotal: Money.fromPaise(t.grandTotal),
      receivedAmount: walkIn ? Money.fromPaise(t.grandTotal) : m.invoiceReceived,
      pendingAmount: m.pending,
      previousDue: c?.totalOutstanding ?? 0,
      status: m.status,
      calcVersion: 1,
      createdAt: DateTime.now(),
    );
    return invoices.createInvoice(
      invoice: inv,
      cartItems: cart,
      customerId: c?.id,
      newOutstanding: c == null ? null : m.newOutstanding,
      newAdvanceBalance: c == null ? null : m.newAdvance,
      paymentTransactions: [
        if (m.advanceApplied > 0)
          PendingPaymentTxn(type: 'advance_used', amount: m.advanceApplied, paymentMode: 'advance'),
        if (m.billCovered > 0)
          PendingPaymentTxn(type: 'bill_payment', amount: m.billCovered, paymentMode: 'cash'),
        if (m.outstandingReduced > 0)
          PendingPaymentTxn(
              type: 'outstanding_collection', amount: m.outstandingReduced, paymentMode: 'cash'),
      ],
    );
  }

  Future<double> sumPending() async => Money.round2((await invoices.getInvoicesByCustomer(customerId))
      .where((i) => i.status != 'cancelled')
      .fold<double>(0, (s, i) => s + i.pendingAmount));

  setUp(() async {
    await DatabaseHelper.openInMemoryForTesting();
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toIso8601String();
    await db.insert('shops', {
      'id': shopId, 'name': 'T', 'owner_name': 'O', 'phone': '9999999999',
      'created_at': now, 'updated_at': now,
    });
    invoices = InvoiceRepository();
    customers = CustomerRepository();
    items = ItemRepository();
    txns = PaymentTransactionRepository();
    customerId = await customers.insertCustomer(Customer(
        shopId: shopId, name: 'Ramesh', phone: '9111111111',
        createdAt: DateTime.now(), updatedAt: DateTime.now()));
  });

  group('QA-FIN-01 phantom dues', () {
    test('10.01 @5% fully paid by a registered customer is PAID with zero due', () async {
      final it = await newItem('Pen', 10.01, 5);
      final inv = await checkout([CartItem(item: it)]);
      expect(inv.grandTotal, 10.51);
      expect(inv.receivedAmount, 10.51);
      expect(inv.pendingAmount, 0);
      expect(inv.status, 'paid');
      expect((await cust()).totalOutstanding, 0);
      expect(await sumPending(), 0);
    });

    test('CheckoutMath: typed full amount clears exactly; one paisa short is partial', () {
      final full = CheckoutMath(grandTotal: 10.51, receivedTyped: 10.51);
      expect(full.pendingP, 0);
      expect(full.status, 'paid');
      final short = CheckoutMath(grandTotal: 10.51, receivedTyped: 10.50);
      expect(short.pendingP, 1);
      expect(short.status, 'partial_paid');
      // float residue in the displayed value never creates a due
      final noisy = CheckoutMath(grandTotal: 10.5105, receivedTyped: 10.51);
      expect(noisy.pendingP, 0);
      expect(noisy.status, 'paid');
    });

    test('200 mixed GST bills, each fully paid: no due ever appears', () async {
      final a = await newItem('A', 33.33, 18);
      final b = await newItem('B', 7.77, 12);
      for (var i = 0; i < 200; i++) {
        final inv = await checkout([CartItem(item: a, quantity: 1 + i % 5), CartItem(item: b, quantity: 1 + i % 3)],
            discountType: i % 4 == 0 ? 'percent' : 'none', discountValue: 7.5);
        expect(inv.pendingAmount, 0, reason: 'bill $i');
        expect(inv.status, 'paid', reason: 'bill $i');
      }
      expect((await cust()).totalOutstanding, 0);
    });
  });

  group('partial payments and ledger', () {
    test('partial then later collection settles to exactly zero', () async {
      final it = await newItem('Pen', 10.01, 5);
      final inv = await checkout([CartItem(item: it, quantity: 3)], received: 10.00); // total 31.53
      expect(inv.grandTotal, 31.53);
      expect(inv.pendingAmount, 21.53);
      expect(inv.status, 'partial_paid');
      expect((await cust()).totalOutstanding, 21.53);
      // next bill pays old due + new bill in one go
      final inv2 = await checkout([CartItem(item: it)]); // payable = 10.51 + 21.53
      expect(inv2.status, 'paid');
      expect((await cust()).totalOutstanding, 0);
      expect(await sumPending(), 0);
    });

    test('advance + previous due combine without residue', () async {
      final it = await newItem('Pen', 10.01, 5);
      await checkout([CartItem(item: it)], received: 50); // 10.51 bill, 39.49 goes to due(0)/advance
      expect((await cust()).advanceBalance, 39.49);
      final inv = await checkout([CartItem(item: it, quantity: 2)]); // 21.02 covered by advance
      expect(inv.status, 'paid');
      expect(inv.receivedAmount, 21.02);
      expect((await cust()).advanceBalance, 18.47);
      expect((await cust()).totalOutstanding, 0);
    });

    test('ledger rows reconcile to outstanding after fractional partials', () async {
      final it = await newItem('Pen', 10.01, 5);
      await checkout([CartItem(item: it)], received: 0.10);
      await checkout([CartItem(item: it)], received: 3.33);
      await checkout([CartItem(item: it)], received: 0);
      final rows = await txns.getByCustomer(customerId, limit: 1000);
      double delta(PaymentTransaction t) {
        switch (t.type) {
          case 'invoice_due':
          case 'manual_credit':
            return t.amount;
          case 'outstanding_collection':
          case 'invoice_due_reversal':
            return -t.amount;
          default:
            return 0;
        }
      }

      final sum = Money.round2(rows.fold<double>(0, (s, t) => s + delta(t)));
      expect(sum, (await cust()).totalOutstanding);
      expect(await sumPending(), (await cust()).totalOutstanding);
    });
  });

  group('returns keep money on whole paise', () {
    test('returning one of three discounted GST items leaves 2-decimal totals and consistent dues', () async {
      final it = await newItem('Pen', 10.01, 5);
      final inv = await checkout([CartItem(item: it, quantity: 3)],
          received: 5, discountType: 'percent', discountValue: 10);
      final id = inv.id!;
      await invoices.returnItems(id, {(await invoices.getInvoiceById(id))!.items.first.id!: 1});
      final after = (await invoices.getInvoiceById(id))!;
      for (final v in [after.subtotal, after.discountAmount, after.gstAmount, after.grandTotal, after.receivedAmount, after.pendingAmount]) {
        expect(Money.round2(v), v, reason: 'value $v must already be 2-decimal');
      }
      expect(Money.round2(after.grandTotal - after.receivedAmount), after.pendingAmount);
      final c = await cust();
      expect(Money.round2(c.totalOutstanding), c.totalOutstanding);
      expect(c.totalOutstanding, after.pendingAmount);
    });
  });

  group('offline sync conflicts (QA-SYNC-01..04)', () {
    test('a rejected invoice stays on the device as conflict, is not auto re-pushed, and retry re-queues it', () async {
      final it = await newItem('Pen', 10, 0);
      final inv = await checkout([CartItem(item: it)]);
      final id = inv.id!;
      // pretend a previous sync cycle already moved the cursor past it
      final future = DateTime.now().add(const Duration(days: 1));
      expect((await invoices.getInvoicesUpdatedSince(shopId, null)).map((e) => e.id), contains(id));

      await invoices.markInvoiceConflict(id,
          code: 'INVOICE_QUOTA_EXCEEDED', message: 'Monthly invoice limit reached');
      final stored = (await invoices.getInvoiceById(id))!;
      expect(stored.syncStatus, 'conflict');
      expect(stored.syncErrorCode, 'INVOICE_QUOTA_EXCEEDED');
      expect(stored.conflictAt, isNotNull);
      expect(await invoices.countConflictInvoices(shopId), 1);
      expect((await invoices.getConflictInvoices(shopId)).single.id, id);
      // nothing is lost: bill + stock effects are still there
      expect(stored.items, isNotEmpty);
      // excluded from automatic pushes (any cursor)
      expect((await invoices.getInvoicesUpdatedSince(shopId, null)).map((e) => e.id), isNot(contains(id)));
      expect((await invoices.getInvoicesUpdatedSince(shopId, DateTime(2000))).map((e) => e.id), isNot(contains(id)));

      await invoices.retrySync(id);
      expect((await invoices.getInvoiceById(id))!.syncStatus, 'pending');
      // retry bumps updated_at so even a cursor set just before it picks it up
      final pushed = await invoices.getInvoicesUpdatedSince(shopId, DateTime.now().subtract(const Duration(minutes: 1)));
      expect(pushed.map((e) => e.id), contains(id));
      expect(future.isAfter(DateTime.now()), isTrue);
    });

    test('renumber & retry gives a fresh unique number and clears the conflict', () async {
      final it = await newItem('Pen', 10, 0);
      final a = await checkout([CartItem(item: it)]);
      final b = await checkout([CartItem(item: it)]);
      await invoices.markInvoiceConflict(b.id!, code: 'DUPLICATE_INVOICE_NUMBER', message: 'dup');
      final n = await invoices.renumberAndRetry(b.id!, shopId);
      expect(n, isNot(a.invoiceNumber));
      expect(n, isNot(b.invoiceNumber));
      final after = (await invoices.getInvoiceById(b.id!))!;
      expect(after.invoiceNumber, n);
      expect(after.syncStatus, 'pending');
      expect(after.syncErrorCode, isNull);
    });

    Invoice cloudCopy(Invoice like, {required int id, required String number}) => Invoice(
          id: id,
          invoiceNumber: number,
          shopId: shopId,
          customerName: 'Other device',
          subtotal: 10,
          grandTotal: 10,
          receivedAmount: 10,
          pendingAmount: 0,
          status: 'paid',
          calcVersion: 1,
          createdAt: DateTime.now(),
        );

    test('multi-device: pulling another phone invoice with the SAME number never deletes or wedges a local unsynced bill', () async {
      final it = await newItem('Pen', 10, 0);
      final mine = await checkout([CartItem(item: it)]); // pending, holds e.g. INV-..-000001
      await invoices.upsertFromCloud(cloudCopy(mine, id: 9001, number: mine.invoiceNumber));
      // the pulled invoice owns the number now ...
      final pulled = (await invoices.getInvoiceById(9001))!;
      expect(pulled.invoiceNumber, mine.invoiceNumber);
      expect(pulled.syncStatus, 'synced');
      // ... and my bill still exists (with its items), renumbered and re-queued
      final kept = (await invoices.getInvoiceById(mine.id!))!;
      expect(kept.invoiceNumber, isNot(mine.invoiceNumber));
      expect(kept.syncStatus, 'pending');
      expect(kept.items, isNotEmpty);
      final toPush = await invoices.getInvoicesUpdatedSince(shopId, DateTime.now().subtract(const Duration(minutes: 1)));
      expect(toPush.map((e) => e.id), contains(mine.id));
      // a fresh local number never collides again
      expect(await invoices.getNextInvoiceNumber(shopId), isNot(anyOf(mine.invoiceNumber, kept.invoiceNumber)));
    });

    test('multi-device: a conflict-state local bill that loses its number to a pulled one is re-queued, not lost', () async {
      final it = await newItem('Pen', 10, 0);
      final mine = await checkout([CartItem(item: it)]);
      await invoices.markInvoiceConflict(mine.id!, code: 'DUPLICATE_INVOICE_NUMBER', message: 'dup');
      await invoices.upsertFromCloud(cloudCopy(mine, id: 9002, number: mine.invoiceNumber));
      final kept = (await invoices.getInvoiceById(mine.id!))!;
      expect(kept.syncStatus, 'pending');
      expect(kept.syncErrorCode, isNull);
      expect(kept.invoiceNumber, isNot(mine.invoiceNumber));
    });

    test('multi-device: re-pulling the same invoice (same id) just updates it', () async {
      final it = await newItem('Pen', 10, 0);
      final mine = await checkout([CartItem(item: it)]);
      await invoices.markInvoicesSynced([mine.id!]);
      await invoices.upsertFromCloud(cloudCopy(mine, id: mine.id!, number: mine.invoiceNumber));
      expect((await invoices.getInvoiceById(mine.id!))!.invoiceNumber, mine.invoiceNumber);
    });

    test('markInvoicesSynced only flips the given invoices', () async {
      final it = await newItem('Pen', 10, 0);
      final a = await checkout([CartItem(item: it)]);
      final b = await checkout([CartItem(item: it)]);
      await invoices.markInvoicesSynced([a.id!]);
      expect((await invoices.getInvoiceById(a.id!))!.syncStatus, 'synced');
      expect((await invoices.getInvoiceById(b.id!))!.syncStatus, 'pending');
    });
  });

  test('the real server quota code (and the legacy fallback) is recognised as a quota conflict', () {
    expect(isQuotaConflict('MONTHLY_INVOICE_LIMIT_REACHED'), isTrue);
    expect(isQuotaConflict('INVOICE_QUOTA_EXCEEDED'), isTrue);
    expect(isQuotaConflict('DUPLICATE_INVOICE_NUMBER'), isFalse);
    expect(isQuotaConflict(null), isFalse);
  });

  group('v21 migration', () {
    late Directory tempDir;
    setUp(() => tempDir = Directory.systemTemp.createTempSync('vaani_v21'));
    tearDown(() => tempDir.deleteSync(recursive: true));

    test('heals phantom partials, rounds sub-paisa residue, adds sync columns, keeps data', () async {
      final path = p.join(tempDir.path, 'legacy_v20.db');
      var db = await openDatabase(path, version: 20, onCreate: (db, v) async {
        await db.execute('''CREATE TABLE invoices (
          id INTEGER PRIMARY KEY, invoice_number TEXT, shop_id INTEGER, customer_id INTEGER,
          subtotal REAL, discount_amount REAL, gst_amount REAL, grand_total REAL,
          received_amount REAL, pending_amount REAL, previous_due REAL DEFAULT 0, status TEXT)''');
        await db.execute('''CREATE TABLE customers (
          id INTEGER PRIMARY KEY, total_outstanding REAL, advance_balance REAL, total_purchases REAL)''');
        await db.insert('invoices', {
          'id': 1, 'invoice_number': 'INV-1', 'shop_id': 1, 'subtotal': 10.01, 'discount_amount': 0,
          'gst_amount': 0.5005, 'grand_total': 10.5105, 'received_amount': 10.51,
          'pending_amount': 0.0005, 'status': 'partial_paid',
        });
        await db.insert('invoices', {
          'id': 2, 'invoice_number': 'INV-2', 'shop_id': 1, 'subtotal': 100, 'discount_amount': 0,
          'gst_amount': 0, 'grand_total': 100, 'received_amount': 40, 'pending_amount': 60, 'status': 'partial_paid',
        });
        await db.insert('customers', {'id': 1, 'total_outstanding': 0.0005, 'advance_balance': 0.003, 'total_purchases': 110.5105});
      });
      await db.close();

      db = await openDatabase(path, version: 21,
          onUpgrade: (db, o, n) => DatabaseHelper.upgradeForTesting(db, o, n));
      final r1 = (await db.query('invoices', where: 'id = 1')).single;
      expect(r1['grand_total'], 10.51);
      expect(r1['gst_amount'], 0.5);
      expect(r1['pending_amount'], 0);
      expect(r1['status'], 'paid');
      expect(r1['sync_status'], 'pending');
      expect(r1['calc_version'], 0);
      final r2 = (await db.query('invoices', where: 'id = 2')).single;
      expect(r2['pending_amount'], 60);
      expect(r2['status'], 'partial_paid');
      final c = (await db.query('customers')).single;
      expect(c['total_outstanding'], 0);
      expect(c['advance_balance'], 0);
      expect(c['total_purchases'], 110.51);
      await db.close();
    });
  });
}
