import 'package:dart_couch/dart_couch.dart';
import 'package:uuid/uuid.dart';

import '../../models/models.dart';

class RaumRepository {
  RaumRepository(this._db);

  final DartCouchDb _db;
  static const _uuid = Uuid();

  Stream<List<Raum>> watchAll() => _db
      .useView('stundenplanner/raeume', includeDocs: true)
      .map(_docsFromView);

  Future<Raum> upsert(Raum raum) async {
    final toWrite = raum.id == null ? raum.copyWith(id: _uuid.v4()) : raum;
    return (await _db.put(toWrite)) as Raum;
  }

  Future<void> delete(Raum raum) async {
    if (raum.id == null || raum.rev == null) return;
    await _db.remove(raum.id!, raum.rev!);
  }

  static List<Raum> _docsFromView(ViewResult? result) {
    if (result == null) return const [];
    return [
      for (final row in result.rows)
        if (row.doc is Raum) row.doc as Raum,
    ];
  }
}
