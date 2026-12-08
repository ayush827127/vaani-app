import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/features/inventory/repositories/item_repository.dart';

/// QA-PERF-02: loading the New Bill catalogue must scale (target: well under
/// 1 s for 1,000 products). Measured against the production schema.
void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  Future<void> seed(int n) async {
    await DatabaseHelper.openInMemoryForTesting();
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toIso8601String();
    await db.insert('shops', {'id': 1, 'name': 'S', 'owner_name': 'O', 'phone': '9999999999', 'created_at': now, 'updated_at': now});
    final b = db.batch();
    for (var i = 1; i <= n; i++) {
      b.insert('items', {'shop_id': 1, 'name': 'Product ${i.toString().padLeft(5, '0')}', 'selling_price': 10.0 + i % 90, 'cost_price': 5.0, 'gst_rate': 5.0, 'stock_quantity': 50, 'category': 'Cat ${i % 12}', 'created_at': now, 'updated_at': now});
    }
    await b.commit(noResult: true);
    final b2 = db.batch();
    for (var i = 1; i <= n; i += 2) {
      b2.insert('item_aliases', {'item_id': i, 'alias': 'alias$i'});
    }
    await b2.commit(noResult: true);
  }

  for (final n in [100, 1000, 5000, 10000]) {
    test('getAllItems with $n products', () async {
      await seed(n);
      final repo = ItemRepository();
      final sw = Stopwatch()..start();
      final items = await repo.getAllItems(1);
      sw.stop();
      // ignore: avoid_print
      print('PERF getAllItems n=$n -> ${sw.elapsedMilliseconds} ms');
      expect(items.length, n);
      expect(items.first.name, 'Product 00001');
      expect(items.first.aliases, ['alias1'], reason: 'aliases still attached');
      expect(items[1].aliases, isEmpty);
      expect(sw.elapsedMilliseconds, lessThan(n >= 5000 ? 2500 : 1000));
    });
  }
}
