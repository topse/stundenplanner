import 'package:dart_couch/dart_couch.dart';
import 'package:uuid/uuid.dart';

import '../../models/models.dart';
import '../view_keys.dart';

class KlasseRepository {
  KlasseRepository(this._db);

  final DartCouchDb _db;
  static const _uuid = Uuid();

  Stream<List<Klasse>> watchOrdered() => _db
      .useView('stundenplanner/klassenByName', includeDocs: true)
      .map(_docsFromView);

  Future<Klasse> rename(Klasse klasse, String name) async =>
      (await _db.put(klasse.copyWith(name: name))) as Klasse;

  /// Insert-or-update used by the admin Klassen screen, which manages the
  /// row controllers and writes the whole doc on each save. New docs (no
  /// id yet) get a fresh uuid; existing docs round-trip through their
  /// current rev. Wall-level quick edits keep using the field-specific
  /// methods so they remain narrow.
  Future<Klasse> upsert(Klasse klasse) async {
    final toWrite = klasse.id == null ? klasse.copyWith(id: _uuid.v4()) : klasse;
    return (await _db.put(toWrite)) as Klasse;
  }

  Future<Klasse> setColor(Klasse klasse, int color) async =>
      (await _db.put(klasse.copyWith(color: color))) as Klasse;

  Future<Klasse> setKlassenRaum(Klasse klasse, String? raumId) async =>
      (await _db.put(klasse.copyWith(klassenRaumId: raumId))) as Klasse;

  Future<Klasse> setLehrerStundenFaktor(Klasse klasse, double faktor) async =>
      (await _db.put(klasse.copyWith(lehrerStundenFaktor: faktor))) as Klasse;

  /// Delete the class document and cascade-delete every Stunde that belongs
  /// to it (found via the `stundenByKlasse` view).
  Future<void> delete(Klasse klasse) async {
    if (klasse.id == null) return;
    final range = stundenByKlasseRange(klasse.id!);
    final stundenResult = await _db.query(
      'stundenplanner/stundenByKlasse',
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
    if (klasse.rev != null) {
      await _db.remove(klasse.id!, klasse.rev!);
    }
  }

  /// Count of Stunden currently referencing [klasseId]. Used by the admin
  /// screen to surface "this klasse has N stunden" before delete so the
  /// confirmation flow can match Lehrer's "delete + cascade" prompt.
  Future<int> referencingStundenCount(String klasseId) async {
    final range = stundenByKlasseRange(klasseId);
    final result = await _db.query(
      'stundenplanner/stundenByKlasse',
      startkey: range.startkey,
      endkey: range.endkey,
    );
    return result?.rows.length ?? 0;
  }

  static List<Klasse> _docsFromView(ViewResult? result) {
    if (result == null) return const [];
    return [
      for (final row in result.rows)
        if (row.doc is Klasse) row.doc as Klasse,
    ];
  }
}
