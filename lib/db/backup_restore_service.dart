import 'package:dart_couch/dart_couch.dart';

/// Result of a backup operation.
class BackupData {
  final int version;
  final String created;
  final String dbname;
  final List<Map<String, dynamic>> docs;

  const BackupData({
    required this.version,
    required this.created,
    required this.dbname,
    required this.docs,
  });

  Map<String, dynamic> toJson() => {
    'version': version,
    'created': created,
    'dbname': dbname,
    'docs': docs,
  };

  factory BackupData.fromJson(Map<String, dynamic> json) {
    return BackupData(
      version: json['version'] as int? ?? 1,
      created: json['created'] as String? ?? '',
      dbname: json['dbname'] as String? ?? '',
      docs: (json['docs'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>(),
    );
  }
}

/// Pure backup/restore logic operating on [DartCouchDb] instances.
class BackupRestoreService {
  /// Reads all documents (including `!migration_document` and design docs)
  /// from [db] using `allDocs` (no includeDocs) + individual `getRaw` calls.
  ///
  /// Local documents (`_local/…`) are excluded — they contain replication
  /// state that must not be restored.
  static Future<BackupData> createBackup(
    DartCouchDb db, {
    void Function(int done, int total)? onProgress,
  }) async {
    final allDocsResult = await db.allDocs(includeDocs: false);
    final rows = allDocsResult.rows
        .where((r) => r.id != null && !r.id!.startsWith('_local/'))
        .toList();

    final total = rows.length;
    final docs = <Map<String, dynamic>>[];

    for (int i = 0; i < rows.length; i++) {
      final id = rows[i].id!;
      final raw = await db.getRaw(id);
      if (raw != null) {
        docs.add(raw);
      }
      onProgress?.call(i + 1, total);
    }

    return BackupData(
      version: 1,
      created: DateTime.now().toIso8601String(),
      dbname: db.dbname,
      docs: docs,
    );
  }

  /// Restores [backup] into [httpDb], which must be a live HTTP database.
  ///
  /// Strategy:
  /// 1. Fetch current doc IDs + revs via `allDocs`.
  /// 2. For each backup doc: overwrite if ID exists (provide current `_rev`),
  ///    otherwise create fresh (no `_rev`).
  /// 3. Delete any current doc not present in the backup.
  ///
  /// The `!migration_document` in the backup preserves the version. After
  /// this, callers should invoke [StundenplannerMigration.migrate] if needed.
  static Future<void> restoreBackup(
    DartCouchDb httpDb,
    BackupData backup, {
    void Function(int done, int total)? onProgress,
  }) async {
    final docs = backup.docs;
    final backupIds = docs
        .map((d) => d['_id'] as String?)
        .whereType<String>()
        .toSet();

    // --- Step 1: collect current IDs + revs ---
    final allDocsResult = await httpDb.allDocs(includeDocs: false);
    final currentRevMap = <String, String>{};
    for (final row in allDocsResult.rows) {
      final id = row.id;
      if (id == null || id.startsWith('_local/')) continue;
      final rev = (row.value as Map<String, dynamic>?)?['rev'] as String?;
      if (rev != null) currentRevMap[id] = rev;
    }

    // Plain `allDocs()` silently excludes deleted documents, so a backup doc
    // whose id was since deleted in the target db (the common case when
    // restoring an older backup over a db that's had edits/deletions since)
    // looks "new" here. But CouchDB refuses to recreate a doc under an
    // existing id without the tombstone's `_rev` — PUTting without one 409s,
    // and that exception was unhandled below, aborting step 2 partway
    // through and skipping step 3's cleanup entirely, leaving the db in a
    // mixed old/new state ("some old data stays alive"). Querying `allDocs`
    // with the backup's own ids surfaces those tombstone revs (CouchDB
    // returns `{"value": {"rev": ..., "deleted": true}}` for a deleted id
    // when queried by key) so step 2 can attach them and properly undelete.
    if (backupIds.isNotEmpty) {
      final tombstoneCheck = await httpDb.allDocs(keys: backupIds.toList());
      for (final row in tombstoneCheck.rows) {
        final id = row.id;
        final value = row.value as Map<String, dynamic>?;
        if (id == null || value == null || value['deleted'] != true) continue;
        final rev = value['rev'] as String?;
        if (rev != null) currentRevMap[id] = rev;
      }
    }

    final toDelete = currentRevMap.keys
        .where((id) => !backupIds.contains(id))
        .toList();

    final total = docs.length + toDelete.length;
    var done = 0;

    // --- Step 2: restore backup docs ---
    for (final backupDoc in docs) {
      final doc = Map<String, dynamic>.from(backupDoc);
      final id = doc['_id'] as String?;
      if (id == null) continue;

      // Use current rev to overwrite existing doc; omit _rev for new docs.
      doc.remove('_rev');
      final currentRev = currentRevMap[id];
      if (currentRev != null) {
        doc['_rev'] = currentRev;
      }

      await httpDb.putRaw(doc);
      done++;
      onProgress?.call(done, total);
    }

    // --- Step 3: delete docs not in backup ---
    for (final id in toDelete) {
      final rev = currentRevMap[id]!;
      await httpDb.remove(id, rev);
      done++;
      onProgress?.call(done, total);
    }
  }
}
