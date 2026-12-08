import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/features/inventory/repositories/item_repository.dart';
import 'package:vaani/features/sync/repositories/data_sync_repository.dart';
import 'package:vaani/shared/models/item.dart';

/// P1 QA-SYNC-02 (client half): the server merges the inventory ledger and
/// returns authoritative stock; the phone applies it without creating a user
/// edit or a ledger row.
void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  const shopId = 1;
  late ItemRepository items;

  setUp(() async {
    await DatabaseHelper.openInMemoryForTesting();
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toIso8601String();
    await db.insert('shops', {
      'id': shopId, 'name': 'T', 'owner_name': 'O', 'phone': '9999999999',
      'created_at': now, 'updated_at': now,
    });
    items = ItemRepository();
  });

  Future<int> newItem(int stock) => items.insertItem(Item(
        shopId: shopId, name: 'Rice', sellingPrice: 9, gstRate: 0, costPrice: 1,
        stockQuantity: stock, createdAt: DateTime.now(), updatedAt: DateTime.now()));

  test('parseStockCorrections reads the additive field and tolerates an older server', () {
    expect(DataSyncRepository.parseStockCorrections({}), isEmpty);
    expect(DataSyncRepository.parseStockCorrections({'stockCorrections': null}), isEmpty);
    expect(
      DataSyncRepository.parseStockCorrections({
        'stockCorrections': [
          {'localId': 3, 'stockQuantity': 93},
          {'localId': 'x', 'stockQuantity': 1}, // malformed: ignored, never throws
          {'localId': 4},
        ]
      }),
      {3: 93},
    );
  });

  test('applyServerStock sets stock without bumping updated_at or writing a ledger row', () async {
    final id = await newItem(96);
    final before = (await items.getItemById(id))!;
    final txnsBefore = (await items.getInventoryTransactionsSince(shopId, null)).length;
    await Future<void>.delayed(const Duration(milliseconds: 5));

    final changed = await items.applyServerStock({id: 93});

    final after = (await items.getItemById(id))!;
    expect(changed, 1);
    expect(after.stockQuantity, 93);
    expect(after.updatedAt, before.updatedAt); // not a user edit -> never re-pushed
    expect((await items.getInventoryTransactionsSince(shopId, null)).length, txnsBefore);
    final pushedNext = await items.getItemsUpdatedSince(shopId, before.updatedAt);
    expect(pushedNext.map((i) => i.id), isNot(contains(id)));
  });

  test('applyServerStock is a no-op when the number already matches and for unknown items', () async {
    final id = await newItem(10);
    expect(await items.applyServerStock({id: 10}), 0);
    expect(await items.applyServerStock({9999: 5}), 0);
    expect(await items.applyServerStock({}), 0);
    expect((await items.getItemById(id))!.stockQuantity, 10);
  });
}
