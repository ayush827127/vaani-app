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
import 'package:vaani/shared/models/customer.dart';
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
  late _FakeApi api; late DataSyncRepository sync; late ItemRepository items; late CustomerRepository customers;
  late RecordSyncStateRepository state; late int itemId;

  Future<Item> mk(String name, {double price = 10}) async {
    final id = await items.insertItem(Item(shopId: 1, name: name, sellingPrice: price, gstRate: 0, costPrice: 1, stockQuantity: 5,
        createdAt: DateTime.now(), updatedAt: DateTime.now()));
    return (await items.getItemById(id))!;
  }
  Map<String, dynamic> serverItem(int id, String name, int version, {bool active = true, DateTime? at}) => {
        'localId': id, 'name': name, 'costPrice': 1.0, 'sellingPrice': 10.0, 'gstRate': 0.0, 'stockQuantity': 5, 'reorderLevel': 1,
        'isActive': active, 'itemType': 'PRODUCT', 'inventoryEnabled': true, 'aliases': [], 'images': [],
        'createdAt': DateTime.now().toIso8601String(), 'updatedAt': (at ?? DateTime.now().add(const Duration(hours: 1))).toIso8601String(), 'version': version,
      };
  Map<String, dynamic> itemPush(int id) => (api.pushes.last['items'] as List).cast<Map<String, dynamic>>().firstWhere((i) => i['localId'] == id);
  Future<void> touch(Item i, {String? name, double? price}) async {
    await Future<void>.delayed(const Duration(milliseconds: 15));
    final cur = (await items.getItemById(i.id!))!;
    await items.updateItem(cur.copyWith(name: name ?? cur.name, sellingPrice: price ?? cur.sellingPrice));
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({AppConstants.keyShopBackendToken: 'tok'});
    await DatabaseHelper.openInMemoryForTesting();
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toIso8601String();
    await db.insert('shops', {'id': 1, 'name': 'T', 'owner_name': 'O', 'phone': '9999999999', 'created_at': now, 'updated_at': now});
    api = _FakeApi(); items = ItemRepository(); customers = CustomerRepository(); state = RecordSyncStateRepository();
    sync = DataSyncRepository(api, ShopRepository(), items, customers, InvoiceRepository(), PaymentTransactionRepository(),
        _NoopSubscriptions(), CategoryRepository(), CloudinaryUploadService('', ''));
    itemId = (await mk('Pen')).id!;
  });

  test('QA-SYNC-11: the device remembers server versions and bases the next edit on them', () async {
    api.answer = (p) => {'received': {'items': 1}, 'versions': {'items': {'$itemId': 1}, 'customers': {}}};
    expect((await sync.syncNow()).success, isTrue);
    expect(itemPush(itemId).containsKey('baseVersion'), isFalse, reason: 'never synced -> no version known');
    expect(await state.versions('item', [itemId]), {itemId: 1});
    api.answer = (p) => {'received': {'items': 1}, 'versions': {'items': {'$itemId': 2}, 'customers': {}}};
    await touch((await items.getItemById(itemId))!, name: 'Pen v2');
    await sync.syncNow();
    expect(itemPush(itemId)['baseVersion'], 1);
    expect(await state.versions('item', [itemId]), {itemId: 2});
  });

  test('QA-SYNC-11: a conflict makes the newer server copy win locally, is recorded as an explicit issue, and the user is told', () async {
    api.answer = (p) => {'received': {'items': 1}, 'versions': {'items': {'$itemId': 1}}};
    await sync.syncNow();
    api.answer = (p) => {
          'received': {'items': 0},
          'conflicts': [{'entity': 'item', 'localId': itemId, 'code': 'STALE_VERSION', 'serverVersion': 3, 'current': serverItem(itemId, 'Server copy', 3)}],
        };
    await touch((await items.getItemById(itemId))!, name: 'My stale edit');
    final r = await sync.syncNow();
    expect(r.success, isTrue); expect(r.recordIssues, 1);
    expect((await items.getItemById(itemId))!.name, 'Server copy');
    expect(await state.versions('item', [itemId]), {itemId: 3});
    final issues = await state.listIssues();
    expect(issues.single.isConflict, isTrue); expect(issues.single.entity, 'item');
    // dismissed by the user; a later clean sync leaves nothing behind
    await state.clearIssues('item', [itemId]);
    expect(await state.countIssues(), 0);
  });

  test('QA-VAL-ITEM-01: a refused record is kept locally and listed for correction; the rest of the sync proceeds; fixing it clears the issue', () async {
    final good = await mk('Good'); final bad = await mk('Bad', price: -5);
    api.answer = (p) => {
          'received': {'items': 2},
          'rejectedRecords': [{'entity': 'item', 'localId': bad.id, 'reason': 'VALIDATION', 'code': 'ITEM_PRICE_INVALID', 'field': 'sellingPrice', 'message': 'Selling price must be between 0 and 10000000.'}],
          'versions': {'items': {'${good.id}': 1, '$itemId': 1}},
        };
    final r = await sync.syncNow();
    expect(r.success, isTrue); expect(r.recordIssues, 1);
    final issue = (await state.listIssues()).single;
    expect(issue.localId, bad.id); expect(issue.code, 'ITEM_PRICE_INVALID'); expect(issue.field, 'sellingPrice');
    expect((await items.getItemById(bad.id!))!.sellingPrice, -5, reason: 'nothing deleted or silently changed');
    expect(await state.versions('item', [good.id!]), {good.id!: 1});
    // the owner corrects it; it is pushed again and accepted
    api.answer = (p) => {'received': {'items': 1}, 'versions': {'items': {'${bad.id}': 1}}};
    await touch(bad, price: 5);
    final r2 = await sync.syncNow();
    expect(itemPush(bad.id!)['sellingPrice'], 5);
    expect(r2.recordIssues, 0); expect(await state.countIssues(), 0);
  });

  test('an older server (no versions/conflicts/rejectedRecords) still works', () async {
    api.answer = (p) => {'received': {'items': 1}};
    final r = await sync.syncNow();
    expect(r.success, isTrue); expect(r.recordIssues, 0);
  });

  test('pull: our own edit echoed back teaches the version; a newer cloud copy replaces the local record and its version', () async {
    final it = (await items.getItemById(itemId))!;
    api.pullAnswer = {'items': [serverItem(itemId, 'Pen', 4, at: it.updatedAt)], 'customers': [], 'invoices': [], 'payments': [], 'hasMore': false, 'nextCursor': '2.2'};
    await sync.syncNow();
    expect(await state.versions('item', [itemId]), {itemId: 4});
    api.pullAnswer = {'items': [serverItem(itemId, 'Renamed elsewhere', 5)], 'customers': [], 'invoices': [], 'payments': [], 'hasMore': false, 'nextCursor': '3.3'};
    await sync.syncNow();
    expect((await items.getItemById(itemId))!.name, 'Renamed elsewhere');
    expect(await state.versions('item', [itemId]), {itemId: 5});
  });

  test('customers use the same version / conflict / rejection handling', () async {
    final cid = await customers.insertCustomer(Customer(shopId: 1, name: 'Ramesh', phone: '9111111111', createdAt: DateTime.now(), updatedAt: DateTime.now()));
    api.answer = (p) => {'received': {'customers': 1}, 'versions': {'items': {}, 'customers': {'$cid': 2}}};
    await sync.syncNow();
    expect(await state.versions('customer', [cid]), {cid: 2});
    final cur = (await customers.getCustomerById(cid))!;
    await Future<void>.delayed(const Duration(milliseconds: 15));
    await customers.updateCustomer(cur.copyWith(name: 'Ramesh K'));
    api.answer = (p) => <String, dynamic>{'received': <String, dynamic>{}, 'rejectedRecords': [{'entity': 'customer', 'localId': cid, 'reason': 'VALIDATION', 'code': 'CUSTOMER_PHONE_INVALID', 'field': 'phone', 'message': 'bad phone'}]};
    await sync.syncNow();
    expect((api.pushes.last['customers'] as List).single['baseVersion'], 2);
    expect((await state.listIssues()).single.entity, 'customer');
  });
}
