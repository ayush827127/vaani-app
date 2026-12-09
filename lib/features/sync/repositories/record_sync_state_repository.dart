import 'package:sqflite/sqflite.dart';

import '../../../core/db/database_helper.dart';

/// A record (item or customer) the server did not apply, kept so the owner can see why and fix it.
class RecordSyncIssue {
  final String entity; // 'item' | 'customer'
  final int localId;
  final String code;
  final String? field;
  final String message;
  final DateTime createdAt;
  const RecordSyncIssue({
    required this.entity,
    required this.localId,
    required this.code,
    this.field,
    required this.message,
    required this.createdAt,
  });
  bool get isConflict => code == 'STALE_VERSION';
}

/// Server record versions (QA-SYNC-11) and per-record sync issues (QA-VAL-ITEM-01).
/// Kept in their own tables so an INSERT OR REPLACE of an item/customer row can never wipe them.
class RecordSyncStateRepository {
  final DatabaseHelper _db = DatabaseHelper.instance;

  Future<Map<int, int>> versions(String entity, Iterable<int> ids) async {
    final list = ids.toList();
    if (list.isEmpty) return {};
    final db = await _db.database;
    final out = <int, int>{};
    for (var i = 0; i < list.length; i += 500) {
      final chunk = list.sublist(i, i + 500 > list.length ? list.length : i + 500);
      final rows = await db.query('record_versions',
          where: 'entity = ? AND local_id IN (${List.filled(chunk.length, '?').join(',')})',
          whereArgs: [entity, ...chunk]);
      for (final r in rows) {
        out[r['local_id'] as int] = r['version'] as int;
      }
    }
    return out;
  }

  /// Stores versions; never moves a version backwards.
  Future<void> setVersions(String entity, Map<int, int> versions) async {
    if (versions.isEmpty) return;
    final db = await _db.database;
    final batch = db.batch();
    versions.forEach((id, v) {
      batch.rawInsert(
          'INSERT INTO record_versions(entity, local_id, version) VALUES(?,?,?) '
          'ON CONFLICT(entity, local_id) DO UPDATE SET version = excluded.version WHERE excluded.version > record_versions.version',
          [entity, id, v]);
    });
    await batch.commit(noResult: true);
  }

  /// Forces the stored version (used when a conflict makes the server copy win).
  Future<void> forceVersion(String entity, int localId, int version) async {
    final db = await _db.database;
    await db.insert('record_versions', {'entity': entity, 'local_id': localId, 'version': version},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> recordIssue(String entity, int localId,
      {required String code, String? field, required String message}) async {
    final db = await _db.database;
    await db.insert(
        'record_sync_issues',
        {
          'entity': entity,
          'local_id': localId,
          'code': code,
          'field': field,
          'message': message,
          'created_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> clearIssues(String entity, Iterable<int> ids) async {
    final list = ids.toList();
    if (list.isEmpty) return;
    final db = await _db.database;
    final batch = db.batch();
    for (final id in list) {
      batch.delete('record_sync_issues', where: 'entity = ? AND local_id = ?', whereArgs: [entity, id]);
    }
    await batch.commit(noResult: true);
  }

  Future<List<RecordSyncIssue>> listIssues() async {
    final db = await _db.database;
    final rows = await db.query('record_sync_issues', orderBy: 'created_at DESC');
    return rows
        .map((r) => RecordSyncIssue(
              entity: r['entity'] as String,
              localId: r['local_id'] as int,
              code: r['code'] as String,
              field: r['field'] as String?,
              message: r['message'] as String,
              createdAt: DateTime.tryParse(r['created_at'] as String) ?? DateTime.now(),
            ))
        .toList();
  }

  Future<int> countIssues() async {
    final db = await _db.database;
    return Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM record_sync_issues')) ?? 0;
  }
}
