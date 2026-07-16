import 'package:dart_couch/dart_couch.dart';
import 'package:uuid/uuid.dart';

import '../../models/models.dart';
import '../view_keys.dart';

class LehrerRepository {
  LehrerRepository(this._db);

  final DartCouchDb _db;
  static const _uuid = Uuid();

  Stream<List<Lehrer>> watchAll() => _db
      .useView('stundenplanner/lehrer', includeDocs: true)
      .map(_docsFromView);

  Future<Lehrer> upsert(Lehrer lehrer) async {
    final toWrite = lehrer.id == null
        ? lehrer.copyWith(id: _uuid.v4())
        : lehrer;
    return (await _db.put(toWrite)) as Lehrer;
  }

  Future<void> delete(Lehrer lehrer) async {
    if (lehrer.id == null || lehrer.rev == null) return;
    await _db.remove(lehrer.id!, lehrer.rev!);
  }

  /// Cascade-delete the Lehrer and every Stunde that references it
  /// (found via the `stundenByTeacherSlot` view).
  Future<void> deleteWithStunden(Lehrer lehrer) async {
    if (lehrer.id == null) return;
    final range = stundenByTeacherRange(lehrer.id!);
    final stundenResult = await _db.query(
      'stundenplanner/stundenByTeacherSlot',
      startkey: range.startkey,
      endkey: range.endkey,
      includeDocs: true,
    );
    if (stundenResult != null) {
      for (final row in stundenResult.rows) {
        final doc = row.doc;
        if (doc != null && doc.id != null && doc.rev != null) {
          await _db.remove(doc.id!, doc.rev!);
        }
      }
    }
    if (lehrer.rev != null) {
      await _db.remove(lehrer.id!, lehrer.rev!);
    }
  }

  /// Count of Stunden currently referencing [lehrerId] via `teacherId`.
  /// Used by the admin screen to block deletion when references exist —
  /// dropping a referenced Lehrer would crash the SanityChecker (and in
  /// release silently leave dangling foreign keys).
  Future<int> referencingStundenCount(String lehrerId) async {
    final range = stundenByTeacherRange(lehrerId);
    final result = await _db.query(
      'stundenplanner/stundenByTeacherSlot',
      startkey: range.startkey,
      endkey: range.endkey,
    );
    return result?.rows.length ?? 0;
  }

  /// Resolve the Fach documents referenced by `lehrer.fachIds` in a single
  /// `_all_docs?keys=…` round-trip. Unknown ids are skipped.
  Future<List<Fach>> fachesOf(Lehrer lehrer) async {
    if (lehrer.fachIds.isEmpty) return const [];
    final result = await _db.allDocs(keys: lehrer.fachIds, includeDocs: true);
    return [
      for (final row in result.rows)
        if (row.doc is Fach) row.doc as Fach,
    ];
  }

  static List<Lehrer> _docsFromView(ViewResult? result) {
    if (result == null) return const [];
    return [
      for (final row in result.rows)
        if (row.doc is Lehrer) row.doc as Lehrer,
    ];
  }
}
