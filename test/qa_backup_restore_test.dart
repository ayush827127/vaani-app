import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vaani/core/db/backup_restore_service.dart';
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/core/utils/constants.dart';

/// QA-BKP-01 regression + round trip, corruption and version-compatibility
/// cases for BackupRestoreService, run against the production schema.
void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late Directory tmp;
  late String live; // the "installed app" database
  late String backup;

  Future<void> seed(Database db) async {
    final now = DateTime.now().toIso8601String();
    await db.insert('shops', {'id': 1, 'name': 'Shop', 'owner_name': 'O', 'phone': '9999999999', 'created_at': now, 'updated_at': now});
    for (var i = 1; i <= 25; i++) {
      await db.insert('items', {'shop_id': 1, 'name': 'Item $i', 'selling_price': 10.0 + i, 'cost_price': 5.0, 'gst_rate': 5.0, 'stock_quantity': 100 + i, 'created_at': now, 'updated_at': now});
    }
    for (var i = 1; i <= 8; i++) {
      await db.insert('customers', {'shop_id': 1, 'name': 'Cust $i', 'total_outstanding': i * 10.5, 'advance_balance': i % 2 == 0 ? 20.0 : 0.0, 'created_at': now, 'updated_at': now});
    }
  }

  Future<Map<String, Object?>> snapshot(String path) async {
    final db = await openDatabase(path, readOnly: true, singleInstance: false);
    final out = <String, Object?>{
      'items': (await db.rawQuery('SELECT COUNT(*) c, SUM(stock_quantity) s FROM items')).first,
      'cust': (await db.rawQuery('SELECT COUNT(*) c, SUM(total_outstanding) o, SUM(advance_balance) a FROM customers')).first,
      'version': (await db.rawQuery('PRAGMA user_version')).first.values.first,
    };
    await db.close();
    return out;
  }

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('vaani_bkp_');
    live = p.join(tmp.path, 'vaani.db');
    backup = p.join(tmp.path, 'Vaani_Backup.db');
    // Build a production-schema database, then write it out as the live file.
    await DatabaseHelper.openInMemoryForTesting();
    final mem = await DatabaseHelper.instance.database;
    await seed(mem);
    await mem.execute("VACUUM INTO '${live.replaceAll("'", "''")}'");
    await DatabaseHelper.instance.close();
  });
  tearDown(() async => tmp.delete(recursive: true));

  Future<void> noopClose() async {}

  test('valid backup is accepted and reports the schema version', () async {
    await File(live).copy(backup);
    final c = await BackupRestoreService.validate(backup);
    expect(c.ok, isTrue, reason: c.reason);
    expect(c.version, AppConstants.dbVersion);
  });

  test('round trip: backup -> change data -> restore returns EXACTLY the backed-up data', () async {
    await File(live).copy(backup);
    final before = await snapshot(live);
    // the shop keeps trading after the backup
    final db = await openDatabase(live, singleInstance: false);
    await db.delete('items', where: 'id <= 10');
    await db.update('customers', {'total_outstanding': 0});
    await db.insert('customers', {'shop_id': 1, 'name': 'New', 'created_at': 'x', 'updated_at': 'x'});
    await db.close();
    expect(await snapshot(live), isNot(equals(before)));

    await BackupRestoreService.restore(pickedPath: backup, dbPath: live, closeLiveDb: noopClose);
    expect(await snapshot(live), equals(before));
    expect((await BackupRestoreService.validate(live)).ok, isTrue);
    // no staging files left behind
    expect(File('$live.restore').existsSync(), isFalse);
  });

  test('restoring the same backup twice is idempotent', () async {
    await File(live).copy(backup);
    final before = await snapshot(live);
    for (var i = 0; i < 2; i++) {
      await BackupRestoreService.restore(pickedPath: backup, dbPath: live, closeLiveDb: noopClose);
    }
    expect(await snapshot(live), equals(before));
  });

  test('corrupted backup (flipped bytes mid-file) is rejected and live data is untouched', () async {
    await File(live).copy(backup);
    final bytes = await File(backup).readAsBytes();
    // damage table/index pages (everything after the first page)
    for (var i = 4200; i < bytes.length; i += 3) {
      bytes[i] = bytes[i] ^ 0xFF;
    }
    await File(backup).writeAsBytes(bytes);
    final before = await snapshot(live);
    await expectLater(
        BackupRestoreService.restore(pickedPath: backup, dbPath: live, closeLiveDb: noopClose), throwsException);
    expect(await snapshot(live), equals(before));
  });

  test('truncated file, empty file and plain text are rejected with a clear reason', () async {
    final bytes = await File(live).readAsBytes();
    await File(backup).writeAsBytes(bytes.sublist(0, bytes.length ~/ 2));
    var c = await BackupRestoreService.validate(backup);
    expect(c.ok, isFalse);
    await File(backup).writeAsBytes(const []);
    c = await BackupRestoreService.validate(backup);
    expect(c.ok, isFalse);
    expect(c.reason, contains('empty'));
    await File(backup).writeAsString('hello, this is not a database ' * 50);
    c = await BackupRestoreService.validate(backup);
    expect(c.ok, isFalse);
    expect(c.reason, contains('not a Vaani backup'));
    c = await BackupRestoreService.validate(p.join(tmp.path, 'missing.db'));
    expect(c.ok, isFalse);
  });

  test('a valid SQLite database that is not a Vaani backup is rejected', () async {
    final other = await openDatabase(backup, singleInstance: false);
    await other.execute('CREATE TABLE notes(id INTEGER PRIMARY KEY, body TEXT)');
    for (var i = 0; i < 200; i++) {
      await other.insert('notes', {'body': 'x' * 40});
    }
    await other.close();
    final c = await BackupRestoreService.validate(backup);
    expect(c.ok, isFalse);
    expect(c.reason, contains('missing'));
  });

  test('a backup from a NEWER app version is refused; an OLDER one is accepted', () async {
    await File(live).copy(backup);
    final db = await openDatabase(backup, singleInstance: false);
    await db.execute('PRAGMA user_version = ${AppConstants.dbVersion + 1}');
    await db.close();
    var c = await BackupRestoreService.validate(backup);
    expect(c.ok, isFalse);
    expect(c.reason, contains('newer version'));
    final before = await snapshot(live);
    await expectLater(
        BackupRestoreService.restore(pickedPath: backup, dbPath: live, closeLiveDb: noopClose), throwsException);
    expect(await snapshot(live), equals(before), reason: 'live data kept');

    final old = await openDatabase(backup, singleInstance: false);
    await old.execute('PRAGMA user_version = ${AppConstants.dbVersion - 3}');
    await old.close();
    c = await BackupRestoreService.validate(backup);
    expect(c.ok, isTrue, reason: 'older schemas are migrated by the app on open');
  });

  test('if the live database cannot be closed the restore aborts and nothing changes', () async {
    await File(live).copy(backup);
    final before = await snapshot(live);
    await expectLater(
        BackupRestoreService.restore(
            pickedPath: backup, dbPath: live, closeLiveDb: () async => throw StateError('busy')),
        throwsA(isA<StateError>()));
    expect(await snapshot(live), equals(before));
  });

  test('restore with a missing picked file fails without touching the live database', () async {
    final before = await snapshot(live);
    await expectLater(
        BackupRestoreService.restore(pickedPath: p.join(tmp.path, 'nope.db'), dbPath: live, closeLiveDb: noopClose),
        throwsA(anything));
    expect(await snapshot(live), equals(before));
  });
}
