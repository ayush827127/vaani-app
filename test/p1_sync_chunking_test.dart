import 'package:flutter_test/flutter_test.dart';
import 'package:vaani/features/sync/repositories/data_sync_repository.dart';

/// P1 QA-SEC-03 (client half): sync is sent in bounded chunks so a shop's
/// whole-history first sync can never exceed the server's request-size cap.
void main() {
  List<Map<String, dynamic>> recs(int n, [int offset = 0]) =>
      [for (var i = 0; i < n; i++) {'localId': offset + i}];
  int total(List<Map<String, dynamic>> chunks, String k) =>
      chunks.fold(0, (s, c) => s + ((c[k] as List?)?.length ?? 0));
  List<int> ids(List<Map<String, dynamic>> chunks, String k) => [
        for (final c in chunks) for (final r in (c[k] as List? ?? const [])) (r as Map)['localId'] as int
      ];

  test('an empty sync is still exactly one request; shopProfile rides in it', () {
    final c = DataSyncRepository.splitSyncPayload({
      'shopProfile': {'name': 'S'},
      'items': <dynamic>[],
    });
    expect(c.length, 1);
    expect(c.first['shopProfile'], {'name': 'S'});
  });

  test('a small sync is not split', () {
    final c = DataSyncRepository.splitSyncPayload({'invoices': recs(10), 'items': recs(5)});
    expect(c.length, 1);
    expect(total(c, 'invoices'), 10);
  });

  test('a whole-history sync is split: nothing lost, nothing duplicated, every chunk bounded', () {
    final payload = {
      'shopProfile': {'name': 'S'},
      'items': recs(1200),
      'customers': recs(40),
      'invoices': recs(1000),
      'inventoryTransactions': [
        for (var i = 0; i < 2500; i++) {'localId': i, 'itemId': 5000 + i} // none of these items are in the sync
      ],
      'paymentTransactions': recs(10),
    };
    final chunks = DataSyncRepository.splitSyncPayload(payload);
    expect(chunks.length, 4); // the largest array by chunk count: 1000 invoices / 250
    for (final e in DataSyncRepository.syncChunkSizes.entries) {
      final got = ids(chunks, e.key)..sort();
      expect(got, [for (var i = 0; i < (payload[e.key] as List).length; i++) i],
          reason: '${e.key} must arrive complete and exactly once');
      for (final c in chunks) {
        expect(((c[e.key] as List?) ?? const []).length, lessThanOrEqualTo(e.value));
      }
    }
    expect(chunks.first['shopProfile'], isNotNull);
    expect(chunks.skip(1).every((c) => c['shopProfile'] == null), isTrue);
  });

  test('STOCK SAFETY: a ledger row always travels in the same request as its (new) item', () {
    final payload = {
      'items': [for (var i = 1; i <= 1200; i++) {'localId': i}],
      'inventoryTransactions': [
        for (var i = 1; i <= 1200; i++) {'localId': i, 'itemId': i},
        {'localId': 9001, 'itemId': 7}, // second ledger row of an early item
        {'localId': 9002, 'itemId': 1100}, // and of a late one
        {'localId': 9003, 'itemId': 99999}, // item NOT in this sync (already on the server)
      ],
    };
    final chunks = DataSyncRepository.splitSyncPayload(payload);
    for (final c in chunks) {
      final itemIds = {for (final i in (c['items'] as List)) (i as Map)['localId']};
      for (final t in (c['inventoryTransactions'] as List)) {
        final itemId = (t as Map)['itemId'];
        if (itemId <= 1200) {
          expect(itemIds, contains(itemId), reason: 'ledger row for item $itemId left its item');
        }
      }
    }
    expect(ids(chunks, 'inventoryTransactions').length, 1203);
    expect(ids(chunks, 'inventoryTransactions').toSet().length, 1203);
  });

  test('exact multiples of the chunk size do not create an empty trailing chunk', () {
    final c = DataSyncRepository.splitSyncPayload({'invoices': recs(500)});
    expect(c.length, 2);
    expect(total(c, 'invoices'), 500);
  });

  test('merging chunk answers: counts add, rejections and stock fixes concatenate, last quota wins', () {
    final merged = DataSyncRepository.mergeSyncResults([
      {
        'received': {'invoices': 250, 'items': 10},
        'rejected': 1,
        'rejectedInvoices': [
          {'localId': 1, 'reason': 'QUOTA'}
        ],
        'stockCorrections': [
          {'localId': 3, 'stockQuantity': 5}
        ],
        'invoiceQuota': {'used': 40},
      },
      {
        'received': {'invoices': 100, 'items': 0},
        'rejected': 0,
        'rejectedInvoices': [
          {'localId': 300, 'reason': 'DUPLICATE_NUMBER'}
        ],
        'stockCorrections': <dynamic>[],
        'invoiceQuota': {'used': 50},
      },
    ]);
    expect(merged['received'], {'invoices': 350, 'items': 10});
    expect(merged['rejected'], 1);
    expect((merged['rejectedInvoices'] as List).map((e) => (e as Map)['localId']), [1, 300]);
    expect((merged['stockCorrections'] as List).length, 1);
    expect(merged['invoiceQuota'], {'used': 50});
    // the existing parsers keep working on the merged shape
    expect(DataSyncRepository.parseStockCorrections(merged), {3: 5});
  });

  test('a single response is passed through untouched (old servers / small syncs)', () {
    final one = {'received': {'invoices': 1}, 'weird': true};
    expect(identical(DataSyncRepository.mergeSyncResults([one]), one), isTrue);
  });
}
