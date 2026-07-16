import 'package:dart_couch/dart_couch.dart';
import 'package:uuid/uuid.dart';

import '../../models/models.dart';

class AttributeCategoryRepository {
  AttributeCategoryRepository(this._db);

  final DartCouchDb _db;
  static const _uuid = Uuid();

  Stream<List<AttributeCategory>> watchAll() => _db
      .useView('stundenplanner/attributeCategoriesByOrder', includeDocs: true)
      .map(_docsFromView);

  Future<AttributeCategory> upsert(AttributeCategory category) async {
    final toWrite =
        category.id == null ? category.copyWith(id: _uuid.v4()) : category;
    return (await _db.put(toWrite)) as AttributeCategory;
  }

  Future<void> delete(AttributeCategory category) async {
    if (category.id == null || category.rev == null) return;
    await _db.remove(category.id!, category.rev!);
  }

  static List<AttributeCategory> _docsFromView(ViewResult? result) {
    if (result == null) return const [];
    return [
      for (final row in result.rows)
        if (row.doc is AttributeCategory) row.doc as AttributeCategory,
    ];
  }
}
