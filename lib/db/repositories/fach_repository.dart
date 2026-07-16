import 'package:dart_couch/dart_couch.dart';
import 'package:uuid/uuid.dart';

import '../../models/models.dart';

class FachRepository {
  FachRepository(this._db);

  final DartCouchDb _db;
  static const _uuid = Uuid();

  Stream<List<Fach>> watchAll() => _db
      .useView('stundenplanner/faecher', includeDocs: true)
      .map(_docsFromView);

  Future<Fach> upsert(Fach fach) async {
    final toWrite = fach.id == null ? fach.copyWith(id: _uuid.v4()) : fach;
    return (await _db.put(toWrite)) as Fach;
  }

  Future<void> delete(Fach fach) async {
    if (fach.id == null || fach.rev == null) return;
    await _db.remove(fach.id!, fach.rev!);
  }

  /// References to [fachId] in the database. Used by the admin screen to
  /// block deletion: a Fach that is still on a Stunde would crash the
  /// SanityChecker; one in a Lehrer's `fachIds` list would be silently lost.
  ///
  /// Scans the `stundenByKlasse` and `lehrer` views (no dedicated view exists
  /// for `fachId`); fine for the small document counts we expect (~100s).
  Future<FachReferences> referenceCounts(String fachId) async {
    final stundenResult = await _db.query(
      'stundenplanner/stundenByKlasse',
      includeDocs: true,
    );
    var stundenCount = 0;
    if (stundenResult != null) {
      for (final row in stundenResult.rows) {
        final doc = row.doc;
        if (doc is Stunde && doc.fachId == fachId) stundenCount++;
      }
    }
    final lehrerResult = await _db.query(
      'stundenplanner/lehrer',
      includeDocs: true,
    );
    var lehrerCount = 0;
    if (lehrerResult != null) {
      for (final row in lehrerResult.rows) {
        final doc = row.doc;
        if (doc is Lehrer && doc.fachIds.contains(fachId)) lehrerCount++;
      }
    }
    return FachReferences(stunden: stundenCount, lehrer: lehrerCount);
  }

  static List<Fach> _docsFromView(ViewResult? result) {
    if (result == null) return const [];
    return [
      for (final row in result.rows)
        if (row.doc is Fach) row.doc as Fach,
    ];
  }
}

class FachReferences {
  const FachReferences({required this.stunden, required this.lehrer});

  final int stunden;
  final int lehrer;

  bool get isEmpty => stunden == 0 && lehrer == 0;
  int get total => stunden + lehrer;
}
