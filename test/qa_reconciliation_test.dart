import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/core/utils/money.dart';
import 'package:vaani/features/billing/repositories/invoice_repository.dart';
import 'package:vaani/features/customers/repositories/customer_repository.dart';
import 'package:vaani/features/inventory/repositories/item_repository.dart';
import 'package:vaani/shared/models/cart_item.dart';
import 'package:vaani/shared/models/customer.dart';
import 'package:vaani/shared/models/invoice.dart';
import 'package:vaani/shared/models/item.dart';

/// Financial reconciliation property test (QA phase 6): a long random sequence of sales
/// (discount types, GST slabs, walk-in / credit / partial), partial returns and cancellations,
/// then the books must reconcile: invoice arithmetic, customer dues, stock, daily summary,
/// advance balances and the payment-history audit.
void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  const shopId = 1;
  final slabs = [0.0, 5.0, 12.0, 18.0, 28.0];

  for (final seed in [7, 42, 2026]) {
    test('books reconcile after 300 random operations (seed $seed)', () async {
      await DatabaseHelper.openInMemoryForTesting();
      final db = await DatabaseHelper.instance.database;
      final nowIso = DateTime.now().toIso8601String();
      await db.insert('shops', {'id': shopId, 'name': 'T', 'owner_name': 'O', 'phone': '9999999999', 'created_at': nowIso, 'updated_at': nowIso});
      final invoices = InvoiceRepository(); final items = ItemRepository(); final customers = CustomerRepository();
      final rnd = Random(seed);
      final products = <Item>[]; final initialStock = <int, int>{};
      for (var i = 0; i < 8; i++) {
        final id = await items.insertItem(Item(
          shopId: shopId, name: 'P$i', sellingPrice: (10 + rnd.nextInt(900)) + rnd.nextInt(100) / 100, gstRate: slabs[i % slabs.length],
          costPrice: 5, stockQuantity: 5000, createdAt: DateTime.now(), updatedAt: DateTime.now()));
        products.add((await items.getItemById(id))!); initialStock[id] = 5000;
      }
      final svcId = await items.insertItem(Item(
        shopId: shopId, name: 'Service', sellingPrice: 150, gstRate: 18, costPrice: 0, stockQuantity: 0,
        itemType: ItemType.service, inventoryEnabled: false, createdAt: DateTime.now(), updatedAt: DateTime.now()));
      final service = (await items.getItemById(svcId))!;
      final custIds = <int>[];
      for (var i = 0; i < 4; i++) {
        custIds.add(await customers.insertCustomer(Customer(shopId: shopId, name: 'C$i', phone: '9${100000000 + i}', createdAt: DateTime.now(), updatedAt: DateTime.now())));
      }

      final live = <int>[];
      for (var op = 0; op < 300; op++) {
        final roll = rnd.nextInt(10);
        if (roll < 6 || live.isEmpty) {
          final lines = <CartItem>[];
          for (var k = 0; k < 1 + rnd.nextInt(4); k++) {
            final it = rnd.nextInt(9) == 0 ? service : products[rnd.nextInt(products.length)];
            if (lines.any((l) => l.item.id == it.id)) continue;
            lines.add(CartItem(item: it, quantity: 1 + rnd.nextInt(6)));
          }
          final dtype = ['none', 'percent', 'flat'][rnd.nextInt(3)];
          final dval = dtype == 'percent' ? (rnd.nextInt(30)).toDouble() : dtype == 'flat' ? rnd.nextInt(50).toDouble() : 0.0;
          final t = Money.computeInvoice([for (final c in lines) MoneyLine(c.effectivePrice, c.quantity, c.item.gstRate)], discountType: dtype, discountValue: dval);
          final grand = Money.fromPaise(t.grandTotal);
          final cust = rnd.nextBool() ? custIds[rnd.nextInt(custIds.length)] : null;
          // walk-ins must be paid in full; customers may pay nothing/part/all
          final received = cust == null ? grand : [grand, 0.0, Money.round2(grand / 2)][rnd.nextInt(3)];
          final pending = Money.round2(grand - received);
          var newOut = 0.0;
          if (cust != null) newOut = Money.round2((await customers.getCustomerById(cust))!.totalOutstanding + pending);
          final inv = Invoice(
            invoiceNumber: await invoices.getNextInvoiceNumber(shopId), shopId: shopId, customerId: cust,
            customerName: cust == null ? 'Walk-in' : 'C', subtotal: Money.fromPaise(t.subtotal), discountType: dtype, discountValue: dval,
            discountAmount: Money.fromPaise(t.discount), gstAmount: Money.fromPaise(t.gst), grandTotal: grand, receivedAmount: received,
            pendingAmount: pending, paymentMode: 'cash', status: pending == 0 ? 'paid' : (received > 0 ? 'partial_paid' : 'pending'),
            createdAt: DateTime.now());
          final saved = await invoices.createInvoice(invoice: inv, cartItems: lines, customerId: cust,
              newOutstanding: cust == null ? null : newOut, newAdvanceBalance: cust == null ? null : (await customers.getCustomerById(cust))!.advanceBalance,
              paymentTransactions: const []);
          live.add(saved.id!);
        } else if (roll < 9) {
          final id = live[rnd.nextInt(live.length)];
          final inv = (await invoices.getInvoiceById(id))!;
          if (inv.status == 'cancelled') continue;
          final line = inv.items[rnd.nextInt(inv.items.length)];
          final left = line.quantity - line.returnedQuantity;
          if (left <= 0) continue;
          await invoices.returnItems(id, {line.id!: 1 + rnd.nextInt(left)});
        } else {
          final id = live[rnd.nextInt(live.length)];
          await invoices.voidInvoice(id);
        }
      }

      // ---- reconciliation
      final all = await db.query('invoices');
      // the run must actually have exercised the interesting paths
      expect(all.length, greaterThan(100));
      expect(all.where((r) => r['status'] == 'cancelled').length, greaterThan(5));
      expect(Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM invoice_items WHERE returned_quantity > 0')), greaterThan(10));
      expect(Sqflite.firstIntValue(await db.rawQuery("SELECT COUNT(*) FROM payment_transactions WHERE type = 'refund'")), greaterThan(0));
      var summedGrand = 0.0;
      for (final r in all) {
        final status = r['status'] as String; final grand = (r['grand_total'] as num).toDouble();
        final rec = (r['received_amount'] as num).toDouble(); final pend = (r['pending_amount'] as num).toDouble();
        final sub = (r['subtotal'] as num).toDouble(); final disc = (r['discount_amount'] as num).toDouble(); final gst = (r['gst_amount'] as num).toDouble();
        if (status != 'cancelled') {
          expect(Money.toPaise(sub) - Money.toPaise(disc) + Money.toPaise(gst), Money.toPaise(grand), reason: 'inv ${r['id']} sub-disc+gst');
          expect(Money.toPaise(rec) + Money.toPaise(pend), Money.toPaise(grand), reason: 'inv ${r['id']} received+pending');
          summedGrand += grand;
        } else {
          expect(pend, 0, reason: 'cancelled bill carries no due');
          expect(grand, 0, reason: 'cancelled bill has zero value left');
        }
        // audit: what was originally paid minus what was given back equals what the bill still holds
        final oRec = (r['original_received_amount'] as num?)?.toDouble();
        if (oRec != null) {
          expect(Money.toPaise(oRec) - Money.toPaise((r['refunded_amount'] as num).toDouble()), Money.toPaise(rec), reason: 'inv ${r['id']} audit received-refunded');
        }
      }
      // customers: dues == pending on live bills, never negative; advance == refund rows
      for (final cid in custIds) {
        final c = (await customers.getCustomerById(cid))!;
        final due = Sqflite.firstIntValue(await db.rawQuery(
            "SELECT CAST(ROUND(COALESCE(SUM(pending_amount),0)*100) AS INTEGER) FROM invoices WHERE customer_id = ? AND status != 'cancelled'", [cid]))!;
        expect(Money.toPaise(c.totalOutstanding), due, reason: 'customer $cid outstanding == pending on live bills');
        expect(c.advanceBalance, greaterThanOrEqualTo(0));
        final refunds = Sqflite.firstIntValue(await db.rawQuery(
            "SELECT CAST(ROUND(COALESCE(SUM(amount),0)*100) AS INTEGER) FROM payment_transactions WHERE customer_id = ? AND type = 'refund'", [cid]))!;
        expect(Money.toPaise(c.advanceBalance), refunds, reason: 'customer $cid advance == explicit refund rows');
      }
      // stock: product stock == initial - units still sold on live bills; service untouched
      final remaining = await db.rawQuery('''
        SELECT ii.item_id AS item_id, SUM(ii.quantity - ii.returned_quantity) AS units FROM invoice_items ii
        JOIN invoices i ON i.id = ii.invoice_id WHERE i.status != 'cancelled' AND ii.inventory_tracked = 1 GROUP BY ii.item_id''');
      final sold = {for (final r in remaining) r['item_id'] as int: (r['units'] as num).toInt()};
      for (final p in products) {
        expect((await items.getItemById(p.id!))!.stockQuantity, initialStock[p.id!]! - (sold[p.id!] ?? 0), reason: 'stock of ${p.name}');
      }
      expect((await items.getItemById(svcId))!.stockQuantity, 0, reason: 'service stock never moves');
      expect(sold.containsKey(svcId), isFalse, reason: 'no tracked service line');
      // daily summary
      final ss = await db.query('sales_summary');
      final summaryTotal = ss.fold<double>(0, (s, r) => s + (r['total_sales'] as num).toDouble());
      expect(Money.toPaise(summaryTotal), Money.toPaise(summedGrand), reason: 'sales_summary == sum of live bill totals');
    });
  }
}
