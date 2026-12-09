import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/core/utils/constants.dart';
import 'package:vaani/features/auth/repositories/shop_repository.dart';
import 'package:vaani/features/billing/repositories/invoice_repository.dart';
import 'package:vaani/features/billing/repositories/payment_transaction_repository.dart';
import 'package:vaani/features/customers/repositories/customer_repository.dart';
import 'package:vaani/features/inventory/repositories/category_repository.dart';
import 'package:vaani/features/inventory/repositories/item_repository.dart';
import 'package:vaani/features/subscription/repositories/subscription_repository.dart';
import 'package:vaani/features/subscription/services/subscription_api_client.dart';
import 'package:vaani/features/sync/repositories/data_sync_repository.dart';
import 'package:vaani/features/sync/repositories/record_sync_state_repository.dart';
import 'package:vaani/features/sync/services/cloudinary_upload_service.dart';
import 'package:vaani/features/sync/services/sync_api_client.dart';
import 'package:vaani/core/utils/money.dart';
import 'package:vaani/shared/models/cart_item.dart';
import 'package:vaani/shared/models/invoice.dart';
import 'package:vaani/shared/models/item.dart';

class _NoopSubscriptions extends SubscriptionRepository {
  _NoopSubscriptions() : super(SubscriptionApiClient('http://127.0.0.1:1'), ShopRepository());
  @override
  Future<void> refreshStatus({String? otpToken}) async {}
}

/// Scripted server: records every push payload and answers with whatever the test queued.
class _FakeApi extends SyncApiClient {
  _FakeApi() : super('http://127.0.0.1:1');
  final pushes = <Map<String, dynamic>>[];
  Map<String, dynamic> Function(Map<String, dynamic> payload) answer = (_) => <String, dynamic>{'received': <String, dynamic>{}};
  Map<String, dynamic> pullAnswer = {'items': [], 'customers': [], 'invoices': [], 'payments': [], 'hasMore': false, 'nextCursor': '1.1'};
  @override
  Future<Map<String, dynamic>> sync(String token, Map<String, dynamic> payload) async {
    pushes.add(payload);
    return answer(payload);
  }

  @override
  Future<Map<String, dynamic>> pull(String token, DateTime? since, {String? cursor, int limit = 500, bool continuation = false}) async => pullAnswer;
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeApi api; late DataSyncRepository sync; late InvoiceRepository invoices; late ItemRepository items; late Item pen;

  Future<Invoice> sell(int qty, {double? received}) async {
    final cart = [CartItem(item: pen, quantity: qty)];
    final t = Money.computeInvoice([for (final c in cart) MoneyLine(c.effectivePrice, c.quantity, c.item.gstRate)]);
    final grand = Money.fromPaise(t.grandTotal); final rec = received ?? grand;
    return invoices.createInvoice(
        invoice: Invoice(invoiceNumber: await invoices.getNextInvoiceNumber(1), shopId: 1, customerName: 'Walk-in', subtotal: Money.fromPaise(t.subtotal),
            grandTotal: grand, receivedAmount: rec, pendingAmount: Money.round2(grand - rec), status: 'paid', createdAt: DateTime.now()),
        cartItems: cart, paymentTransactions: const []);
  }
  Map<String, dynamic> cloudInvoice(Invoice i, {double? og, double? orc, double refunded = 0, int returned = 0, String status = 'paid', double? grand}) => {
        'localId': i.id, 'invoiceNumber': i.invoiceNumber, 'customerId': null, 'customerName': 'Walk-in', 'subtotal': grand ?? i.grandTotal, 'discountType': 'none', 'discountValue': 0,
        'discountAmount': 0, 'gstAmount': 0, 'grandTotal': grand ?? i.grandTotal, 'receivedAmount': grand ?? i.grandTotal, 'pendingAmount': 0, 'paymentMode': 'cash', 'status': status,
        'originalGrandTotal': og, 'originalReceivedAmount': orc, 'refundedAmount': refunded,
        'createdAt': i.createdAt.toIso8601String(), 'updatedAt': DateTime.now().add(const Duration(hours: 2)).toIso8601String(),
        'items': [{'localId': 900 + (i.id ?? 0), 'itemId': pen.id, 'itemName': 'Pen', 'itemType': 'PRODUCT', 'quantity': 4, 'sellingPrice': 25, 'gstRate': 0, 'gstAmount': 0, 'lineTotal': 100, 'returnedQuantity': returned, 'inventoryTracked': true}],
      };

  setUp(() async {
    SharedPreferences.setMockInitialValues({AppConstants.keyShopBackendToken: 'tok'});
    await DatabaseHelper.openInMemoryForTesting();
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toIso8601String();
    await db.insert('shops', {'id': 1, 'name': 'T', 'owner_name': 'O', 'phone': '9999999999', 'created_at': now, 'updated_at': now});
    api = _FakeApi(); items = ItemRepository(); invoices = InvoiceRepository();
    sync = DataSyncRepository(api, ShopRepository(), items, CustomerRepository(), invoices, PaymentTransactionRepository(), _NoopSubscriptions(), CategoryRepository(), CloudinaryUploadService('', ''));
    final id = await items.insertItem(Item(shopId: 1, name: 'Pen', sellingPrice: 25, gstRate: 0, costPrice: 1, stockQuantity: 100, createdAt: DateTime.now(), updatedAt: DateTime.now()));
    pen = (await items.getItemById(id))!;
  });

  test('QA-RET-04 sync: a returned/cancelled bill pushes its original payment history; an untouched bill sends no audit fields', () async {
    final untouched = await sell(1);
    final sold = await sell(4);
    await Future<void>.delayed(const Duration(milliseconds: 15));
    final line = (await invoices.getInvoiceById(sold.id!))!.items.first;
    await invoices.returnItems(sold.id!, {line.id!: 1});
    await invoices.voidInvoice(sold.id!);
    api.answer = (p) => <String, dynamic>{'received': <String, dynamic>{'invoices': 2}};
    await sync.syncNow();
    final pushed = (api.pushes.last['invoices'] as List).cast<Map<String, dynamic>>();
    final a = pushed.firstWhere((i) => i['localId'] == sold.id);
    expect(a['originalGrandTotal'], 100); expect(a['originalReceivedAmount'], 100); expect(a['refundedAmount'], 100);
    expect(a['status'], 'cancelled');
    final b = pushed.firstWhere((i) => i['localId'] == untouched.id);
    expect(b.containsKey('originalGrandTotal'), isFalse); expect(b.containsKey('refundedAmount'), isFalse);
  });

  test('QA-RET-04 sync: a fresh device adopts the cloud audit; a stale/lower cloud copy can never erase or shrink local history', () async {
    final inv = await sell(4);
    // fresh device: no local audit yet -> takes the cloud's
    api.pullAnswer = {'items': [], 'customers': [], 'invoices': [cloudInvoice(inv, og: 100, orc: 100, refunded: 25, returned: 1, grand: 75)], 'payments': [], 'hasMore': false, 'nextCursor': '2.2'};
    await sync.syncNow();
    var a = await invoices.getReturnAudit(inv.id!);
    expect((a.originalGrandTotal, a.originalReceived, a.refunded), (100.0, 100.0, 25.0));
    // a later cloud copy with a LOWER refunded figure and no originals (older server) changes nothing
    api.pullAnswer = {'items': [], 'customers': [], 'invoices': [cloudInvoice(inv, refunded: 0, returned: 1, grand: 75)], 'payments': [], 'hasMore': false, 'nextCursor': '3.3'};
    await sync.syncNow();
    a = await invoices.getReturnAudit(inv.id!);
    expect((a.originalGrandTotal, a.originalReceived, a.refunded), (100.0, 100.0, 25.0));
    // a higher refunded figure (another device refunded more) is adopted; the originals stay the first ones
    api.pullAnswer = {'items': [], 'customers': [], 'invoices': [cloudInvoice(inv, og: 75, orc: 75, refunded: 50, returned: 2, grand: 50)], 'payments': [], 'hasMore': false, 'nextCursor': '4.4'};
    await sync.syncNow();
    a = await invoices.getReturnAudit(inv.id!);
    expect((a.originalGrandTotal, a.originalReceived, a.refunded), (100.0, 100.0, 50.0));
  });
}
