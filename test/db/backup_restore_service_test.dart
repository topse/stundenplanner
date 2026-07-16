import 'package:dart_couch/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/db/backup_restore_service.dart';

/// Minimal [DartCouchDb] test double that reproduces real Apache CouchDB's
/// tombstone semantics — the specific behavior [BackupRestoreService.
/// restoreBackup] depends on and that this test guards.
///
/// The project's other DB tests run against `LocalDartCouchServer` (the
/// SQLite-backed local engine), but that engine is deliberately lenient: its
/// `bulkDocsRaw` doc comment states it "continues the version chain from the
/// existing tombstone when a put carries no rev" instead of rejecting the
/// write — see `local_dart_couch_db.dart` (`existingDoc.document.deleted ==
/// false` gates the conflict check, so a *deleted* existing doc never blocks
/// a rev-less PUT). Real CouchDB (what `useHttp = true` / `HttpDartCouchServer`
/// actually talks to in production) does the opposite: recreating a doc under
/// a tombstoned id without the tombstone's `_rev` is a 409. A test against
/// the local engine could not have caught the bug this fixes, so this fake
/// encodes the real-CouchDB contract directly.
///
/// Only the members `restoreBackup` actually calls are implemented;
/// everything else falls through `noSuchMethod` and would fail loudly if the
/// service starts depending on more of the API.
class _FakeCouchDb implements DartCouchDb {
  final Map<String, Map<String, dynamic>> live = {};
  final Map<String, String> tombstones = {};
  final List<Map<String, dynamic>> putCalls = [];
  int _gen = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<ViewResult> allDocs({
    bool includeDocs = false,
    bool attachments = false,
    String? startkey,
    String? endkey,
    bool inclusiveEnd = true,
    int? limit,
    int? skip,
    bool descending = false,
    String? key,
    List<String>? keys,
  }) async {
    if (keys != null) {
      final rows = keys.map((id) {
        if (live.containsKey(id)) {
          return ViewEntry(id: id, key: id, value: {'rev': live[id]!['_rev']});
        }
        if (tombstones.containsKey(id)) {
          return ViewEntry(
            id: id,
            key: id,
            value: {'rev': tombstones[id], 'deleted': true},
          );
        }
        return ViewEntry(key: id, error: 'not_found');
      }).toList();
      return ViewResult(totalRows: rows.length, offset: 0, rows: rows);
    }

    // Plain allDocs() excludes tombstoned documents — mirrors real CouchDB.
    final rows = live.entries
        .map((e) => ViewEntry(id: e.key, key: e.key, value: {'rev': e.value['_rev']}))
        .toList();
    return ViewResult(totalRows: rows.length, offset: 0, rows: rows);
  }

  @override
  Future<Map<String, dynamic>> putRaw(Map<String, dynamic> doc) async {
    putCalls.add(Map<String, dynamic>.from(doc));
    final id = doc['_id'] as String;
    final rev = doc['_rev'] as String?;

    if (live.containsKey(id)) {
      if (rev != live[id]!['_rev']) {
        throw CouchDbException.conflictPut(id);
      }
    } else if (tombstones.containsKey(id)) {
      // The real-CouchDB rule under test: recreating over a tombstone
      // requires that tombstone's own rev, not a bare no-rev create.
      if (rev != tombstones[id]) {
        throw CouchDbException.conflictPut(id);
      }
    } else if (rev != null) {
      throw CouchDbException.conflictPut(id);
    }

    final newRev = '${++_gen}-${id.hashCode}';
    live[id] = Map<String, dynamic>.from(doc)..['_rev'] = newRev;
    tombstones.remove(id);
    return {'ok': true, 'id': id, 'rev': newRev};
  }

  @override
  Future<String> remove(String docid, String rev) async {
    final current = live[docid];
    if (current == null || current['_rev'] != rev) {
      throw CouchDbException.conflictPut(docid);
    }
    final newRev = '${++_gen}-deleted';
    tombstones[docid] = newRev;
    live.remove(docid);
    return newRev;
  }
}

void main() {
  test(
    'restoring a doc that was since deleted in the target db undeletes it '
    'instead of 409-aborting the whole restore',
    () async {
      final db = _FakeCouchDb();

      // Target db state: "a" existed once and was deleted since the backup
      // was taken (the ordinary case for restoring an older backup over a db
      // that's kept being used); "stray" is extra content not in the backup
      // and must be cleaned up by the restore.
      await db.putRaw({'_id': 'a', 'name': 'old-a'});
      await db.remove('a', db.live['a']!['_rev'] as String);
      final tombstoneRev = db.tombstones['a'];
      await db.putRaw({'_id': 'stray', 'name': 'should-be-deleted'});

      final backup = BackupData(
        version: 1,
        created: '2026-01-01T00:00:00.000Z',
        dbname: 'schuljahr_test',
        docs: [
          {'_id': 'a', '_rev': 'stale-backup-rev', 'name': 'restored-a'},
          {'_id': 'b', 'name': 'restored-b'},
        ],
      );

      await BackupRestoreService.restoreBackup(db, backup);

      // The tombstoned doc came back with the backup's content...
      expect(db.live['a']?['name'], 'restored-a');
      // ...via a PUT that carried the tombstone's rev, not a bare create
      // (which is exactly what the pre-fix code sent, and what real CouchDB
      // 409s on). lastWhere, not firstWhere: putCalls also holds the setup
      // put for "a" made above, before the restore itself ran.
      final aPut = db.putCalls.lastWhere((d) => d['_id'] == 'a');
      expect(aPut['_rev'], tombstoneRev);
      expect(db.live['b']?['name'], 'restored-b');

      // Cleanup step 3 actually ran (it wouldn't have, pre-fix, since the
      // 409 aborted the loop before reaching it).
      expect(db.live.containsKey('stray'), isFalse);
    },
  );

  test('restoring into an empty db creates every backup doc', () async {
    final db = _FakeCouchDb();
    final backup = BackupData(
      version: 1,
      created: '2026-01-01T00:00:00.000Z',
      dbname: 'schuljahr_test',
      docs: [
        {'_id': 'x', 'name': 'x'},
        {'_id': 'y', 'name': 'y'},
      ],
    );

    await BackupRestoreService.restoreBackup(db, backup);

    expect(db.live.keys, containsAll(['x', 'y']));
  });

  test('restoring overwrites a currently-live doc using its current rev', () async {
    final db = _FakeCouchDb();
    await db.putRaw({'_id': 'a', 'name': 'old'});
    final currentRev = db.live['a']!['_rev'] as String;

    final backup = BackupData(
      version: 1,
      created: '2026-01-01T00:00:00.000Z',
      dbname: 'schuljahr_test',
      docs: [
        {'_id': 'a', '_rev': 'stale-backup-rev', 'name': 'new'},
      ],
    );

    await BackupRestoreService.restoreBackup(db, backup);

    expect(db.live['a']?['name'], 'new');
    // lastWhere: putCalls also holds the setup put made above.
    final aPut = db.putCalls.lastWhere((d) => d['_id'] == 'a');
    expect(aPut['_rev'], currentRev);
  });
}
