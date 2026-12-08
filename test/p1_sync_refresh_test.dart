import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/features/auth/repositories/shop_repository.dart';
import 'package:vaani/features/billing/repositories/invoice_repository.dart';
import 'package:vaani/features/billing/repositories/payment_transaction_repository.dart';
import 'package:vaani/features/customers/repositories/customer_repository.dart';
import 'package:vaani/features/inventory/repositories/category_repository.dart';
import 'package:vaani/features/inventory/repositories/item_repository.dart';
import 'package:vaani/features/subscription/repositories/subscription_repository.dart';
import 'package:vaani/features/subscription/services/subscription_api_client.dart';
import 'package:vaani/features/sync/repositories/data_sync_repository.dart';
import 'package:vaani/features/sync/services/cloudinary_upload_service.dart';
import 'package:vaani/features/sync/services/sync_api_client.dart';
import 'package:vaani/features/sync/sync_events.dart';

/// P1 QA-SYNC-03: a completed sync must refresh the screens that show synced
/// data (items, customers, bills, home) without an app restart.
class _ListScreen extends StatefulWidget {
  final List<int> loads;
  const _ListScreen(this.loads);
  @override
  State<_ListScreen> createState() => _ListScreenState();
}

class _ListScreenState extends State<_ListScreen> with SyncRefreshMixin<_ListScreen> {
  @override
  void initState() {
    super.initState();
    widget.loads.add(1); // the initial load every screen already does
  }

  @override
  void onSyncedDataChanged() => widget.loads.add(2);

  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a visible screen reloads when a sync completes; a disposed one is never called', (tester) async {
    final loads = <int>[];
    await tester.pumpWidget(MaterialApp(home: _ListScreen(loads)));
    expect(loads, [1]);

    SyncEvents.notifyDataChanged();
    expect(loads, [1, 2]);
    SyncEvents.notifyDataChanged();
    expect(loads, [1, 2, 2]);

    await tester.pumpWidget(const MaterialApp(home: SizedBox())); // screen leaves the tree
    SyncEvents.notifyDataChanged(); // must not throw or reload
    expect(loads, [1, 2, 2]);
  });

  testWidgets('two screens both refresh', (tester) async {
    final a = <int>[];
    final b = <int>[];
    await tester.pumpWidget(MaterialApp(
        home: Column(children: [Expanded(child: _ListScreen(a)), Expanded(child: _ListScreen(b))])));
    SyncEvents.notifyDataChanged();
    expect(a.last, 2);
    expect(b.last, 2);
  });

  test('DataSyncRepository.syncNow announces completion - even when the sync itself could not run', () async {
    SharedPreferences.setMockInitialValues({}); // no backend token -> syncNow returns success:false at once
    await DatabaseHelper.openInMemoryForTesting();
    final repo = DataSyncRepository(
      SyncApiClient('http://127.0.0.1:1'),
      ShopRepository(),
      ItemRepository(),
      CustomerRepository(),
      InvoiceRepository(),
      PaymentTransactionRepository(),
      SubscriptionRepository(SubscriptionApiClient('http://127.0.0.1:1'), ShopRepository()),
      CategoryRepository(),
      CloudinaryUploadService('', ''),
    );
    final before = SyncEvents.dataChanged.value;
    final r = await repo.syncNow();
    await Future<void>.delayed(Duration.zero);
    expect(r.success, isFalse);
    expect(SyncEvents.dataChanged.value, before + 1);
  });
}
