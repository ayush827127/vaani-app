import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/core/utils/money.dart';
import 'package:vaani/features/billing/repositories/invoice_repository.dart';
import 'package:vaani/features/billing/repositories/payment_transaction_repository.dart';
import 'package:vaani/features/customers/repositories/customer_repository.dart';
import 'package:vaani/features/inventory/repositories/item_repository.dart';
import 'package:vaani/shared/models/cart_item.dart';
import 'package:vaani/shared/models/customer.dart';
import 'package:vaani/shared/models/invoice.dart';
import 'package:vaani/shared/models/item.dart';

/// QA-RET-04: cancelling / returning must keep the original payment history
/// and record the refund or advance adjustment explicitly.
void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  const shopId = 1;
  late InvoiceRepository invoices;
  late ItemRepository items;
  late CustomerRepository customers;
  late Item pen;
  late int customerId;

  Future<Invoice> sell(int qty, {required double received, int? cust}) async {
    final cart = [CartItem(item: pen, quantity: qty)];
    final t = Money.computeInvoice([for (final c in cart) MoneyLine(c.effectivePrice, c.quantity, c.item.gstRate)]);
    final grand = Money.fromPaise(t.grandTotal);
    final pending = Money.round2(grand - received);
    final inv = Invoice(
      invoiceNumber: await invoices.getNextInvoiceNumber(shopId),
      shopId: shopId, customerId: cust, customerName: cust == null ? 'Walk-in' : 'Ramesh',
      subtotal: Money.fromPaise(t.subtotal), discountType: 'none', discountValue: 0,
      discountAmount: 0, gstAmount: Money.fromPaise(t.gst),
      grandTotal: grand, receivedAmount: received, pendingAmount: pending,
      paymentMode: 'cash', status: pending == 0 ? 'paid' : (received > 0 ? 'partial_paid' : 'pending'),
      createdAt: DateTime.now());
    return invoices.createInvoice(
      invoice: inv, cartItems: cart, customerId: cust,
      newOutstanding: cust == null ? null : pending, newAdvanceBalance: cust == null ? null : 0,
      paymentTransactions: const []);
  }

  setUp(() async {
    await DatabaseHelper.openInMemoryForTesting();
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toIso8601String();
    await db.insert('shops', {'id': shopId, 'name': 'T', 'owner_name': 'O', 'phone': '9999999999', 'created_at': now, 'updated_at': now});
    invoices = InvoiceRepository(); items = ItemRepository(); customers = CustomerRepository();
    final id = await items.insertItem(Item(shopId: shopId, name: 'Pen', sellingPrice: 100, gstRate: 0, costPrice: 1,
        stockQuantity: 100, createdAt: DateTime.now(), updatedAt: DateTime.now()));
    pen = (await items.getItemById(id))!;
    customerId = await customers.insertCustomer(Customer(
        shopId: shopId, name: 'Ramesh', phone: '9111111111', createdAt: DateTime.now(), updatedAt: DateTime.now()));
  });

  test('cancelling a fully paid customer bill keeps original figures and records an explicit advance refund', () async {
    final inv = await sell(2, received: 200, cust: customerId);
    await invoices.voidInvoice(inv.id!);
    final a = await invoices.getReturnAudit(inv.id!);
    expect(a.originalGrandTotal, 200);
    expect(a.originalReceived, 200);
    expect(a.refunded, 200);
    final rows = await PaymentTransactionRepository().getByInvoice(inv.id!);
    expect(rows.where((r) => r.type == 'refund').fold<double>(0, (s, r) => s + r.amount), 200);
    final c = (await customers.getCustomerById(customerId))!;
    expect(c.advanceBalance, 200);
  });

  test('partial return: original preserved once, refunded accumulates across returns', () async {
    final inv = await sell(4, received: 400, cust: customerId);
    final line = (await invoices.getInvoiceById(inv.id!))!.items.first;
    await invoices.returnItems(inv.id!, {line.id!: 1});
    await invoices.returnItems(inv.id!, {line.id!: 1});
    final a = await invoices.getReturnAudit(inv.id!);
    expect(a.originalGrandTotal, 400);
    expect(a.originalReceived, 400);
    expect(a.refunded, 200);
    final now = (await invoices.getInvoiceById(inv.id!))!;
    expect(now.grandTotal, 200);
  });

  test('unpaid bill cancel: nothing refunded, due written off explicitly', () async {
    final inv = await sell(1, received: 0, cust: customerId);
    await invoices.voidInvoice(inv.id!);
    final a = await invoices.getReturnAudit(inv.id!);
    expect(a.originalGrandTotal, 100);
    expect(a.originalReceived, 0);
    expect(a.refunded, 0);
    final rows = await PaymentTransactionRepository().getByInvoice(inv.id!);
    expect(rows.any((r) => r.type == 'invoice_due_reversal'), isTrue);
    expect(rows.any((r) => r.type == 'refund'), isFalse);
  });

  test('walk-in cancel records the cash handed back without a customer ledger', () async {
    final inv = await sell(1, received: 100);
    await invoices.voidInvoice(inv.id!);
    final a = await invoices.getReturnAudit(inv.id!);
    expect(a.originalReceived, 100);
    expect(a.refunded, 100);
  });

  test('audit columns survive a cloud upsert of the same invoice', () async {
    final inv = await sell(1, received: 100, cust: customerId);
    await invoices.voidInvoice(inv.id!);
    final cancelled = (await invoices.getInvoiceById(inv.id!))!;
    await invoices.upsertFromCloud(cancelled);
    final a = await invoices.getReturnAudit(inv.id!);
    expect(a.originalGrandTotal, 100);
    expect(a.refunded, 100);
  });
}
