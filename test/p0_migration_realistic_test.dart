import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/core/utils/money.dart';

/// v20 -> v21 on a realistic synthetic LEGACY database: float-arithmetic
/// invoices (the QA-FIN-01 defect), partial payments, collections against old
/// bills, manual credits, advances, returns/cancellations and a full ledger.
/// Verifies nothing is lost, money lands on whole paise, phantom dues heal and
/// every customer's due still equals both their invoices and their ledger.
void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('vaani_v21_real'));
  // Windows can still hold the SQLite file for a moment (antivirus/indexer): a failed cleanup must not fail the test.
  tearDown(() { try { tmp.deleteSync(recursive: true); } on FileSystemException { /* temp dir, cleaned up later */ } });

  Future<void> createV20(Database db) async {
    await db.execute('CREATE TABLE customers (id INTEGER PRIMARY KEY AUTOINCREMENT, shop_id INTEGER NOT NULL, name TEXT NOT NULL, phone TEXT, total_purchases REAL NOT NULL DEFAULT 0, total_bills INTEGER NOT NULL DEFAULT 0, total_outstanding REAL NOT NULL DEFAULT 0, advance_balance REAL NOT NULL DEFAULT 0, deleted_at TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL)');
    await db.execute('CREATE TABLE invoices (id INTEGER PRIMARY KEY AUTOINCREMENT, invoice_number TEXT NOT NULL UNIQUE, shop_id INTEGER NOT NULL, customer_id INTEGER, customer_name TEXT NOT NULL DEFAULT "W", subtotal REAL NOT NULL, discount_type TEXT NOT NULL DEFAULT "none", discount_value REAL NOT NULL DEFAULT 0, discount_amount REAL NOT NULL DEFAULT 0, gst_amount REAL NOT NULL DEFAULT 0, grand_total REAL NOT NULL, received_amount REAL NOT NULL DEFAULT 0, pending_amount REAL NOT NULL DEFAULT 0, payment_mode TEXT NOT NULL DEFAULT "cash", status TEXT NOT NULL DEFAULT "paid", notes TEXT, is_voice_created INTEGER NOT NULL DEFAULT 0, previous_due REAL NOT NULL DEFAULT 0, deleted_at TEXT, created_at TEXT NOT NULL, updated_at TEXT)');
    await db.execute('CREATE TABLE invoice_items (id INTEGER PRIMARY KEY AUTOINCREMENT, invoice_id INTEGER NOT NULL, item_id INTEGER NOT NULL, item_name TEXT NOT NULL, quantity INTEGER NOT NULL, selling_price REAL NOT NULL, gst_rate REAL NOT NULL DEFAULT 0, gst_amount REAL NOT NULL DEFAULT 0, line_total REAL NOT NULL, returned_quantity INTEGER NOT NULL DEFAULT 0)');
    await db.execute('CREATE TABLE payment_transactions (id INTEGER PRIMARY KEY AUTOINCREMENT, shop_id INTEGER NOT NULL, customer_id INTEGER NOT NULL, invoice_id INTEGER, type TEXT NOT NULL, amount REAL NOT NULL, payment_mode TEXT NOT NULL DEFAULT "cash", notes TEXT, deleted_at TEXT, created_at TEXT NOT NULL, updated_at TEXT, customer_outstanding_before REAL, customer_advance_before REAL)');
  }

  test('realistic legacy dataset: nothing lost, whole paise, dues == invoices == ledger', () async {
    final path = p.join(tmp.path, 'legacy.db');
    final rnd = Random(2026);
    final db0 = await openDatabase(path, version: 20, onCreate: (db, v) => createV20(db));
    final now = DateTime.now().toIso8601String();
    var invSeq = 0;
    final expectedPendingByCustomer = <int, double>{};
    for (var c = 1; c <= 60; c++) {
      var outstanding = 0.0, purchases = 0.0;
      final advance = rnd.nextDouble() < 0.2 ? (rnd.nextInt(5000) / 100) + 0.0049 : 0.0; // sub-paisa advance
      final cid = await db0.insert('customers', {'shop_id': 1, 'name': 'C$c', 'created_at': now, 'updated_at': now});
      final pendings = <int, double>{}; // invoice id -> pending (oldest first)
      final bills = 1 + rnd.nextInt(10);
      for (var b = 0; b < bills; b++) {
        invSeq++;
        final lines = List.generate(1 + rnd.nextInt(3), (_) => [((50 + rnd.nextInt(90000)) / 100), 1 + rnd.nextInt(8), [0.0, 5.0, 12.0, 18.0, 28.0][rnd.nextInt(5)]]);
        final sub = lines.fold<double>(0, (a, l) => a + (l[0] as double) * (l[1] as int));
        final disc = rnd.nextBool() ? sub * 0.075 : 0.0;
        final ratio = sub > 0 ? disc / sub : 0.0;
        final gst = lines.fold<double>(0, (a, l) => a + (l[0] as double) * (l[1] as int) * (1 - ratio) * (l[2] as double) / 100);
        final grand = sub - disc + gst;
        final kind = rnd.nextInt(5);
        final received = kind <= 2 ? double.parse(grand.toStringAsFixed(2)) : kind == 3 ? double.parse((grand * rnd.nextDouble()).toStringAsFixed(2)) : 0.0;
        var pending = max(0.0, grand - received);
        final cancelled = rnd.nextInt(20) == 0;
        final id = await db0.insert('invoices', {
          'invoice_number': 'INV-$invSeq', 'shop_id': 1, 'customer_id': cid, 'subtotal': sub, 'discount_amount': disc, 'gst_amount': gst,
          'grand_total': grand, 'received_amount': received, 'pending_amount': pending,
          'status': cancelled ? 'cancelled' : (pending == 0 ? 'paid' : received > 0 ? 'partial_paid' : 'pending'),
          'created_at': now, 'updated_at': now,
        });
        for (final l in lines) {
          await db0.insert('invoice_items', {'invoice_id': id, 'item_id': 1, 'item_name': 'I', 'quantity': l[1], 'selling_price': l[0], 'gst_rate': l[2], 'gst_amount': 0.0, 'line_total': (l[0] as double) * (l[1] as int), 'returned_quantity': rnd.nextInt(10) == 0 ? 1 : 0});
        }
        if (cancelled) continue;
        purchases += grand;
        if (pending > 0) {
          outstanding += pending; pendings[id] = pending;
          await db0.insert('payment_transactions', {'shop_id': 1, 'customer_id': cid, 'invoice_id': id, 'type': 'invoice_due', 'amount': pending, 'created_at': now});
        }
        if (received > 0) await db0.insert('payment_transactions', {'shop_id': 1, 'customer_id': cid, 'invoice_id': id, 'type': 'bill_payment', 'amount': received, 'created_at': now});
      }
      // a collection against the oldest open bills
      if (pendings.isNotEmpty && rnd.nextBool()) {
        var pay = double.parse((outstanding * (0.2 + rnd.nextDouble() * 0.5)).toStringAsFixed(2));
        for (final e in pendings.entries.toList()) {
          if (pay <= 0.005) break;
          final applied = min(pay, e.value);
          final left = e.value - applied;
          pendings[e.key] = left;
          await db0.update('invoices', {'received_amount': 0.0 + applied, 'pending_amount': left, 'status': left <= 0.01 ? 'paid' : 'partial_paid'}, where: 'id = ?', whereArgs: [e.key]);
          await db0.insert('payment_transactions', {'shop_id': 1, 'customer_id': cid, 'invoice_id': e.key, 'type': 'outstanding_collection', 'amount': applied, 'created_at': now});
          outstanding -= applied; pay -= applied;
        }
      }
      // manual "give credit" with no invoice
      if (rnd.nextInt(6) == 0) {
        final credit = (100 + rnd.nextInt(90000)) / 100;
        outstanding += credit;
        await db0.insert('payment_transactions', {'shop_id': 1, 'customer_id': cid, 'type': 'manual_credit', 'amount': credit, 'created_at': now});
      }
      expectedPendingByCustomer[cid] = outstanding;
      await db0.update('customers', {'total_outstanding': max(0.0, outstanding), 'total_purchases': purchases, 'total_bills': bills, 'advance_balance': advance}, where: 'id = ?', whereArgs: [cid]);
    }
    final countsBefore = {
      for (final t in ['customers', 'invoices', 'invoice_items', 'payment_transactions'])
        t: Sqflite.firstIntValue(await db0.rawQuery('SELECT COUNT(*) FROM $t'))!,
    };
    final phantomBefore = Sqflite.firstIntValue(await db0.rawQuery("SELECT COUNT(*) FROM invoices WHERE status='partial_paid' AND pending_amount < 0.005"))!;
    final idsBefore = (await db0.rawQuery('SELECT id FROM invoices ORDER BY id')).map((r) => r['id']).toList();
    await db0.close();

    final db = await openDatabase(path, version: 23, onUpgrade: (db, o, n) => DatabaseHelper.upgradeForTesting(db, o, n));

    for (final t in countsBefore.keys) {
      expect(Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM $t')), countsBefore[t], reason: '$t row count');
    }
    expect((await db.rawQuery('SELECT id FROM invoices ORDER BY id')).map((r) => r['id']).toList(), idsBefore);
    expect(phantomBefore, greaterThan(0), reason: 'dataset must actually contain phantom partials');
    expect(Sqflite.firstIntValue(await db.rawQuery("SELECT COUNT(*) FROM invoices WHERE status='partial_paid' AND pending_amount < 0.005")), 0);

    // every stored money value is whole paise
    for (final col in ['subtotal', 'discount_amount', 'gst_amount', 'grand_total', 'received_amount', 'pending_amount']) {
      for (final r in await db.rawQuery('SELECT $col AS v FROM invoices')) {
        final v = (r['v'] as num).toDouble();
        expect(Money.round2(v), v, reason: '$col=$v');
      }
    }
    expect(Sqflite.firstIntValue(await db.rawQuery("SELECT COUNT(*) FROM invoices WHERE status='paid' AND pending_amount <> 0")), 0);

    // customer due == sum of the customer's own ledger == expected, for ALL customers
    var checked = 0;
    for (final c in await db.query('customers')) {
      final id = c['id'] as int;
      final due = (c['total_outstanding'] as num).toDouble();
      final ledger = (await db.rawQuery(
              "SELECT ROUND(SUM(CASE WHEN type IN ('invoice_due','manual_credit') THEN amount WHEN type IN ('outstanding_collection','invoice_due_reversal') THEN -amount ELSE 0 END),2) AS s FROM payment_transactions WHERE customer_id = ?",
              [id]))
          .first['s'];
      final ledgerV = ((ledger as num?) ?? 0).toDouble();
      expect((due - max(0.0, ledgerV)).abs(), lessThan(0.0001), reason: 'customer $id due $due vs ledger $ledgerV');
      expect((due - max(0.0, expectedPendingByCustomer[id]!)).abs(), lessThan(0.05), reason: 'customer $id due drifted from original ${expectedPendingByCustomer[id]}');
      expect(Money.round2(due), due);
      expect(Money.round2((c['advance_balance'] as num).toDouble()), (c['advance_balance'] as num).toDouble());
      checked++;
    }
    expect(checked, 60);
    // invoice-linked ledger rows never exceed the (rounded) invoice they belong to
    final bad = await db.rawQuery("SELECT COUNT(*) AS n FROM payment_transactions p JOIN invoices i ON i.id = p.invoice_id WHERE p.type = 'invoice_due' AND ABS(p.amount - i.pending_amount) > 0.0001 AND i.status IN ('pending') ");
    expect(bad.first['n'], 0);

    // new columns present with safe defaults, and legacy bills are flagged legacy
    final cols = (await db.rawQuery('PRAGMA table_info(invoices)')).map((c) => c['name']).toSet();
    expect(cols, containsAll(['calc_version', 'tax_override_type', 'tax_override_value', 'sync_status', 'sync_error_code', 'sync_error_message', 'conflict_at']));
    expect(Sqflite.firstIntValue(await db.rawQuery("SELECT COUNT(*) FROM invoices WHERE calc_version <> 0 OR sync_status <> 'pending'")), 0);
    // v22 (QA-RET-04): return/cancel audit columns exist; legacy rows get safe defaults (no invented history)
    expect(cols, containsAll(['original_grand_total', 'original_received_amount', 'refunded_amount']));
    expect(Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM invoices WHERE original_grand_total IS NOT NULL OR original_received_amount IS NOT NULL OR refunded_amount <> 0')), 0);
    // upgrading again (re-run of the same step) is harmless: guarded ALTERs
    await DatabaseHelper.upgradeForTesting(db, 21, 22);
    // a v21 write works on the migrated table
    await db.insert('invoices', {'invoice_number': 'INV-NEW', 'shop_id': 1, 'subtotal': 10.01, 'grand_total': 10.51, 'received_amount': 10.51, 'calc_version': 1, 'created_at': DateTime.now().toIso8601String()});
    await db.close();
  }, timeout: const Timeout(Duration(minutes: 3))); // ~20 s alone; the full suite runs files in parallel
}
