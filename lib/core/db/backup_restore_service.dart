import 'dart:io';
import 'package:sqflite/sqflite.dart';
import '../utils/constants.dart';

/// Result of inspecting a candidate backup file. Never throws.
class BackupCheck {
  final bool ok;
  final String? reason;
  final int? version;
  const BackupCheck.ok(this.version)
      : ok = true,
        reason = null;
  const BackupCheck.bad(this.reason)
      : ok = false,
        version = null;
}

/// Safe backup restoration (QA-BKP-01). The live database is only touched
/// after the candidate file has been copied aside, structurally validated
/// (SQLite header, integrity_check, schema version, required tables) and the
/// current database has been kept as a rollback copy; if anything fails after
/// that point the original is put back, so a bad file can never cost data.
class BackupRestoreService {
  static const requiredTables = [
    'shops',
    'items',
    'customers',
    'invoices',
    'invoice_items',
    'payment_transactions',
    'inventory_transactions',
  ];

  static const _magic = 'SQLite format 3';

  /// Validates [path] as a Vaani backup this build can open.
  static Future<BackupCheck> validate(String path,
      {int maxVersion = AppConstants.dbVersion}) async {
    try {
      final f = File(path);
      if (!await f.exists()) return const BackupCheck.bad('The file could not be found.');
      final len = await f.length();
      if (len < 512) return const BackupCheck.bad('This file is empty or too small to be a Vaani backup.');
      final raf = await f.open();
      final head = await raf.read(16);
      await raf.close();
      if (String.fromCharCodes(head.take(_magic.length)) != _magic) {
        return const BackupCheck.bad('This is not a Vaani backup file (not a database).');
      }
      Database? db;
      try {
        db = await openDatabase(path, readOnly: true, singleInstance: false);
        final integrity = await db.rawQuery('PRAGMA integrity_check');
        if (integrity.length != 1 || integrity.first.values.first != 'ok') {
          return const BackupCheck.bad('This backup file is corrupted and cannot be restored.');
        }
        final version = (await db.rawQuery('PRAGMA user_version')).first.values.first as int;
        if (version > maxVersion) {
          return BackupCheck.bad(
              'This backup was made by a newer version of Vaani (database v$version, this app supports v$maxVersion). Update the app and try again.');
        }
        final names = (await db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table'"))
            .map((r) => r['name'] as String)
            .toSet();
        final missing = requiredTables.where((t) => !names.contains(t)).toList();
        if (missing.isNotEmpty) {
          return BackupCheck.bad('This is not a complete Vaani backup (missing: ${missing.join(', ')}).');
        }
        return BackupCheck.ok(version);
      } finally {
        await db?.close();
      }
    } catch (e) {
      return const BackupCheck.bad('This file could not be read as a Vaani backup (corrupted or not a database).');
    }
  }

  /// Replaces the database at [dbPath] with [pickedPath].
  /// [closeLiveDb] must close every open handle on the live database.
  /// Throws (after rolling back) with a user-readable message on failure.
  static Future<void> restore({
    required String pickedPath,
    required String dbPath,
    required Future<void> Function() closeLiveDb,
    int maxVersion = AppConstants.dbVersion,
  }) async {
    final staged = '$dbPath.restore';
    final safety = '$dbPath.pre_restore';
    Future<void> rm(String path) async {
      final f = File(path);
      if (await f.exists()) await f.delete();
    }

    // 1. Stage + validate the copy (so a file being edited under us is
    //    judged on the bytes we will actually install).
    await rm(staged);
    await File(pickedPath).copy(staged);
    final check = await validate(staged, maxVersion: maxVersion);
    if (!check.ok) {
      await rm(staged);
      throw Exception(check.reason);
    }

    // 2. Keep the current database so we can roll back.
    await closeLiveDb();
    await rm(safety);
    final hadLive = await File(dbPath).exists();
    if (hadLive) await File(dbPath).copy(safety);

    try {
      for (final suffix in ['', '-wal', '-shm']) {
        await rm('$dbPath$suffix');
      }
      await File(staged).rename(dbPath);
      // 3. Verify what is now installed.
      final after = await validate(dbPath, maxVersion: maxVersion);
      if (!after.ok) throw Exception(after.reason);
    } catch (e) {
      // Roll back to the previous database.
      for (final suffix in ['', '-wal', '-shm']) {
        await rm('$dbPath$suffix');
      }
      if (hadLive) await File(safety).copy(dbPath);
      await rm(staged);
      throw Exception('Restore failed and your previous data was kept: $e');
    }
    await rm(staged);
  }
}
