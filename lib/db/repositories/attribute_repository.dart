import 'package:dart_couch/dart_couch.dart';
import 'package:uuid/uuid.dart';

import '../../models/models.dart';

class AttributeRepository {
  AttributeRepository(this._db);

  final DartCouchDb _db;
  static const _uuid = Uuid();

  Stream<List<Attribute>> watchAll() => _db
      .useView('stundenplanner/attributesByCategory', includeDocs: true)
      .map(_docsFromView);

  Future<Attribute> upsert(Attribute attribute) async {
    final toWrite =
        attribute.id == null ? attribute.copyWith(id: _uuid.v4()) : attribute;
    return (await _db.put(toWrite)) as Attribute;
  }

  Future<void> delete(Attribute attribute) async {
    if (attribute.id == null || attribute.rev == null) return;
    await _db.remove(attribute.id!, attribute.rev!);
  }

  static List<Attribute> _docsFromView(ViewResult? result) {
    if (result == null) return const [];
    return [
      for (final row in result.rows)
        if (row.doc is Attribute) row.doc as Attribute,
    ];
  }
}
