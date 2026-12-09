import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/core/utils/money.dart';
import 'package:vaani/features/billing/repositories/invoice_repository.dart';
import 'package:vaani/features/inventory/repositories/item_repository.dart';
import 'package:vaani/features/reports/repositories/report_repository.dart';
import 'package:vaani/shared/models/cart_item.dart';
import 'package:vaani/shared/models/invoice.dart';
import 'package:vaani/shared/models/item.dart';

/// QA phase 6: inventory rules and report figures cross-checked against raw invoice data.
void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  const shopId = 1;
  late InvoiceRepository invoices;
  late ItemRepository items;
  late ReportRepository reports;
  final today = DateTime.now().toIso8601String().substring(0, 10);

  Future<Item> mk(String name, {double price = 100, double cost = 40, int stock = 100, int reorder = 5, String? barcode, ItemType type = ItemType.product}) async {
    final id = await items.insertItem(Item(
        shopId: shopId, name: name, sellingPrice: price, gstRate: 0, costPrice: cost, stockQuantity: stock, reorderLevel: reorder,
        barcode: barcode, itemType: type, inventoryEnabled: type == ItemType.product,
        createdAt: DateTime.now(), updatedAt: DateTime.now()));
    return (await items.getItemById(id))!;
  }

  Future<Invoice> sell(List<CartItem> cart) async {
    final t = Money.computeInvoice([for (final c in cart) MoneyLine(c.effectivePrice, c.quantity, c.item.gstRate)]);
    final g = Money.fromPaise(t.grandTotal);
    final inv = Invoice(
        invoiceNumber: await invoices.getNextInvoiceNumber(shopId), shopId: shopId, customerName: 'W', subtotal: Money.fromPaise(t.subtotal),
        discountType: 'none', discountValue: 0, discountAmount: 0, gstAmount: Money.fromPaise(t.gst), grandTotal: g, receivedAmount: g,
        pendingAmount: 0, paymentMode: 'cash', status: 'paid', createdAt: DateTime.now());
    return invoices.createInvoice(invoice: inv, cartItems: cart, paymentTransactions: const []);
  }

  setUp(() async {
    await DatabaseHelper.openInMemoryForTesting();
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toIso8601String();
    await db.insert('shops', {'id': shopId, 'name': 'T', 'owner_name': 'O', 'phone': '9999999999', 'created_at': now, 'updated_at': now});
    invoices = InvoiceRepository(); items = ItemRepository(); reports = ReportRepository();
  });

  group('inventory', () {
    test('low stock = above zero and at/below reorder level; zero stock is out-of-stock, not low', () async {
      await mk('Out', stock: 0, reorder: 5); await mk('AtLevel', stock: 5, reorder: 5); await mk('Below', stock: 2, reorder: 5); await mk('Fine', stock: 6, reorder: 5);
      final low = (await items.getLowStockItems(shopId)).map((i) => i.name).toSet();
      expect(low, {'AtLevel', 'Below'});
    });
    test('barcode: unique among active items, freed again by deletion, generated codes never collide', () async {
      final a = await mk('A', barcode: 'ABC123');
      expect(await items.isBarcodeUnique('abc123'), isFalse, reason: 'case-insensitive');
      expect(await items.isBarcodeUnique('abc123', excludeItemId: a.id), isTrue, reason: 'own barcode while editing');
      await items.deleteItem(a.id!);
      expect(await items.isBarcodeUnique('ABC123'), isTrue);
      final b = await mk('B', barcode: 'ABC123'); // reuse after delete must not throw on the UNIQUE index
      expect(b.barcode, 'ABC123');
      final codes = <String>{};
      for (var i = 0; i < 5; i++) { final c = await items.generateUniqueBarcode(); expect(codes.add(c), isTrue); await mk('G$i', barcode: c); }
    });
    test('stock history chains correctly (each stock_before == previous stock_after) across add/remove/sale/return/void', () async {
      final p = await mk('Chain', stock: 10);
      await items.adjustStock(p.id!, 5, 'add');
      final s1 = await sell([CartItem(item: p, quantity: 4)]);
      await items.adjustStock(p.id!, -2, 'remove', reason: 'damaged');
      await invoices.returnItems(s1.id!, {(await invoices.getInvoiceById(s1.id!))!.items.first.id!: 1});
      await invoices.voidInvoice(s1.id!);
      final hist = (await items.getStockHistory(p.id!)).reversed.toList();
      for (var i = 1; i < hist.length; i++) {
        expect(hist[i]['stock_before'], hist[i - 1]['stock_after'], reason: 'row $i');
      }
      expect((await items.getItemById(p.id!))!.stockQuantity, 10 + 5 - 2); // sale fully reversed
      expect(hist.last['stock_after'], 13);
    });
    test('a soft-deleted item disappears from listing and search but old bills keep its name', () async {
      final p = await mk('Gone');
      final s = await sell([CartItem(item: p, quantity: 1)]);
      await items.deleteItem(p.id!);
      expect((await items.getAllItems(shopId)).any((i) => i.id == p.id), isFalse);
      expect((await items.searchItems(shopId, 'Gone')).any((i) => i.id == p.id), isFalse);
      expect((await invoices.getInvoiceById(s.id!))!.items.first.itemName, 'Gone');
    });
    test('overselling beyond stock is refused atomically: no bill, no stock change', () async {
      final p = await mk('Few', stock: 2);
      await expectLater(sell([CartItem(item: p, quantity: 5)]), throwsA(anything));
      expect((await items.getItemById(p.id!))!.stockQuantity, 2);
      final db = await DatabaseHelper.instance.database;
      expect(Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM invoices')), 0);
      expect(Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM invoice_items')), 0);
    });
  });

  group('reports vs raw invoices', () {
    test('after partial returns and a cancellation, report units/sales match what is really still sold', () async {
      final a = await mk('A', price: 100, cost: 40); final b = await mk('B', price: 50, cost: 10);
      final s1 = await sell([CartItem(item: a, quantity: 4), CartItem(item: b, quantity: 2)]);
      final s2 = await sell([CartItem(item: a, quantity: 3)]);
      final lineA = (await invoices.getInvoiceById(s1.id!))!.items.firstWhere((l) => l.itemId == a.id);
      await invoices.returnItems(s1.id!, {lineA.id!: 3});           // 1 A left on bill 1
      await invoices.voidInvoice(s2.id!);                            // bill 2 gone
      final sum = await reports.getPeriodSales(shopId, today, today);
      expect(sum.totalBills, 1);
      expect(Money.toPaise(sum.totalSales), Money.toPaise(100.0 + 100.0), reason: '1 A (100) + 2 B (100)');
      final trueUnits = 1 + 2;
      expect(sum.totalItemsSold, trueUnits, reason: 'units sold must exclude returned units');
      final top = await reports.getTopItems(shopId, today, today);
      final topA = top.firstWhere((t) => t.itemId == a.id);
      expect(topA.totalQty, 1, reason: 'top-items quantity must exclude returned units');
      expect(Money.toPaise(topA.totalRevenue), Money.toPaise(100.0), reason: 'top-items revenue must exclude returned units');
      final daily = await reports.getDailySales(shopId, today, today);
      expect(Money.toPaise(daily.fold<double>(0, (s, d) => s + d.sales)), Money.toPaise(sum.totalSales));
      // profit = revenue - cost of units still sold: (100-40) + (100-20)
      expect(Money.toPaise(sum.totalProfit), Money.toPaise(60.0 + 80.0), reason: 'profit must exclude returned units');
    });
    test('QA-REP-02: AI-manager "profit today" query does not multiply a bill total by its line count', () async {
      final a = await mk('A', price: 100, cost: 40); final b = await mk('B', price: 50, cost: 10);
      await sell([CartItem(item: a, quantity: 1), CartItem(item: b, quantity: 2)]); // sales 200, cost 60 -> profit 140
      final db = await DatabaseHelper.instance.database;
      // same SQL as ai_manager_screen.dart PROFIT_TODAY
      final r = await db.rawQuery('''
        SELECT
          COALESCE((SELECT SUM(grand_total) FROM invoices
                    WHERE shop_id = ? AND DATE(created_at) = ? AND deleted_at IS NULL AND status != 'cancelled'), 0)
          - COALESCE((SELECT SUM((ii.quantity - COALESCE(ii.returned_quantity, 0)) * ii.cost_price)
                      FROM invoice_items ii JOIN invoices i ON i.id = ii.invoice_id
                      WHERE i.shop_id = ? AND DATE(i.created_at) = ? AND i.deleted_at IS NULL AND i.status != 'cancelled'), 0)
          as profit
      ''', [shopId, today, shopId, today]);
      expect(Money.toPaise((r.first['profit'] as num).toDouble()), Money.toPaise(140.0));
      // the previous formulation over-counted: SUM(grand_total) was taken once per joined line
      final old = await db.rawQuery("SELECT SUM(i.grand_total) - SUM(ii.quantity * ii.cost_price) AS p FROM invoices i JOIN invoice_items ii ON ii.invoice_id = i.id");
      expect(Money.toPaise((old.first['p'] as num).toDouble()), 340 * 100, reason: 'documents the old over-count (400 - 60)');
    });
  });
}
