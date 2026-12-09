import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/features/billing/repositories/invoice_repository.dart';
import 'package:vaani/features/inventory/repositories/item_repository.dart';
import 'package:vaani/features/sync/repositories/data_sync_repository.dart';
import 'package:vaani/shared/models/cart_item.dart';
import 'package:vaani/shared/models/invoice.dart';
import 'package:vaani/shared/models/item.dart';

/// QA-RET-03: service items must never touch physical stock - on sale, return,
/// cancellation, or after the invoice has travelled through cloud sync.
void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  const shopId = 1;
  late InvoiceRepository invoices;
  late ItemRepository items;
  late Item service; // inventory disabled
  late Item untracked; // a product whose stock tracking is switched off
  late Item product;

  Future<Item> mk(String name, double price, {ItemType type = ItemType.product, bool inv = true, int stock = 100}) async {
    final id = await items.insertItem(Item(
      shopId: shopId, name: name, sellingPrice: price, gstRate: 18, costPrice: 1, stockQuantity: stock,
      itemType: type, inventoryEnabled: inv, createdAt: DateTime.now(), updatedAt: DateTime.now()));
    return (await items.getItemById(id))!;
  }

  Future<Invoice> sell(List<CartItem> cart) async {
    final grand = cart.fold<double>(0, (a, c) => a + c.effectivePrice * c.quantity * 1.18);
    final g = double.parse(grand.toStringAsFixed(2));
    final inv = Invoice(
      invoiceNumber: await invoices.getNextInvoiceNumber(shopId), shopId: shopId, customerName: 'Walk-in',
      subtotal: double.parse((g / 1.18).toStringAsFixed(2)), gstAmount: double.parse((g - g / 1.18).toStringAsFixed(2)),
      grandTotal: g, receivedAmount: g, pendingAmount: 0, paymentMode: 'cash', status: 'paid', createdAt: DateTime.now());
    return invoices.createInvoice(invoice: inv, cartItems: cart, customerId: null,
        newOutstanding: null, newAdvanceBalance: null, paymentTransactions: const []);
  }

  Future<int> stock(Item i) async => (await items.getItemById(i.id!))!.stockQuantity;

  /// Simulates "this invoice reached another device through sync": the line goes through the server JSON
  /// shape (as the real pull would deliver it) and is written with the same code the pull uses.
  Future<void> viaCloud(int invoiceId) async {
    final inv = (await invoices.getInvoiceById(invoiceId))!;
    final json = <String, dynamic>{
      'localId': inv.id, 'invoiceNumber': inv.invoiceNumber, 'customerId': null, 'customerName': inv.customerName,
      'subtotal': inv.subtotal, 'discountType': 'none', 'discountValue': 0, 'discountAmount': 0, 'gstAmount': inv.gstAmount,
      'grandTotal': inv.grandTotal, 'receivedAmount': inv.receivedAmount, 'pendingAmount': 0, 'paymentMode': 'cash',
      'status': 'paid', 'createdAt': inv.createdAt.toIso8601String(), 'updatedAt': DateTime.now().toIso8601String(),
      'items': [
        for (final l in inv.items)
          {
            'localId': l.id, 'itemId': l.itemId, 'itemName': l.itemName, 'itemType': l.itemType.dbValue,
            // new servers also send this; old ones do not
            if (_withTracked) 'inventoryTracked': l.inventoryTracked,
            'quantity': l.quantity, 'sellingPrice': l.sellingPrice, 'gstRate': l.gstRate, 'gstAmount': l.gstAmount,
            'lineTotal': l.lineTotal, 'returnedQuantity': l.returnedQuantity,
          }
      ],
    };
    await invoices.upsertFromCloud(invoiceFromCloudJson(json, shopId));
  }

  setUp(() async {
    await DatabaseHelper.openInMemoryForTesting();
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toIso8601String();
    await db.insert('shops', {'id': shopId, 'name': 'T', 'owner_name': 'O', 'phone': '9999999999', 'created_at': now, 'updated_at': now});
    invoices = InvoiceRepository(); items = ItemRepository();
    product = await mk('Pen', 10);
    service = await mk('Stitching', 100, type: ItemType.service, inv: false, stock: 0);
    untracked = await mk('Loose sugar', 40, inv: false, stock: 7);
  });

  for (final withTracked in [true, false]) {
    group(withTracked ? 'server sends inventoryTracked' : 'older server (no inventoryTracked field)', () {
      setUp(() => _withTracked = withTracked);

      test('sale of a service line does not change stock; return / cancel after a cloud round trip do not either', () async {
        final inv = await sell([CartItem(item: service, quantity: 2), CartItem(item: product, quantity: 1)]);
        expect(await stock(service), 0, reason: 'sale');
        expect(await stock(product), 99);
        await viaCloud(inv.id!);
        final line = (await invoices.getInvoiceById(inv.id!))!.items.firstWhere((l) => l.itemId == service.id);
        expect(line.itemType, ItemType.service, reason: 'item type must survive the cloud round trip');
        expect(line.inventoryTracked, isFalse, reason: 'tracking flag must survive the cloud round trip');
        await invoices.returnItems(inv.id!, {line.id!: 1});
        expect(await stock(service), 0, reason: 'return of a service line must not add stock');
        await invoices.voidInvoice(inv.id!);
        expect(await stock(service), 0, reason: 'cancellation must not add stock');
        expect(await stock(product), 100, reason: 'the physical product IS restored on cancel');
      });

      test('a product with stock tracking switched off keeps its stock untouched', () async {
        // Only a server that carries the flag can preserve it across devices; an older server
        // (shipped without this field) cannot, so that combination is not asserted.
        if (!withTracked) return;
        final inv = await sell([CartItem(item: untracked, quantity: 3)]);
        expect(await stock(untracked), 7);
        await viaCloud(inv.id!);
        final line = (await invoices.getInvoiceById(inv.id!))!.items.first;
        await invoices.returnItems(inv.id!, {line.id!: 2});
        expect(await stock(untracked), 7);
      });
    });
  }

  test('a normal product line still restores stock after a cloud round trip', () async {
    _withTracked = true;
    final inv = await sell([CartItem(item: product, quantity: 3)]);
    await viaCloud(inv.id!);
    final line = (await invoices.getInvoiceById(inv.id!))!.items.first;
    expect(line.inventoryTracked, isTrue);
    await invoices.returnItems(inv.id!, {line.id!: 2});
    expect(await stock(product), 99);
  });

  test('no inventory_transactions are written for service lines', () async {
    final inv = await sell([CartItem(item: service, quantity: 1)]);
    await invoices.voidInvoice(inv.id!);
    final db = await DatabaseHelper.instance.database;
    final n = (await db.rawQuery('SELECT COUNT(*) c FROM inventory_transactions WHERE item_id = ?', [service.id])).first['c'];
    expect(n, 0);
  });
}

bool _withTracked = true;
