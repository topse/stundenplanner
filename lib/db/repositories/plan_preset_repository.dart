import 'package:dart_couch/dart_couch.dart';
import 'package:uuid/uuid.dart';

import '../../models/models.dart';

/// Persistence for the school-wide [PlanPresetDoc] set (THEMENSPEICHER
/// "automatic plan calculation"). A small collection: read reactively via the
/// `planPresets` view, written by `put`, removed by `remove`. The planner
/// sidebar watches [watchAll] for its preset picker; the built-in "Standard"
/// preset is virtual and never appears here.
class PlanPresetRepository {
  PlanPresetRepository(this._db);

  final DartCouchDb _db;
  static const _uuid = Uuid();

  Stream<List<PlanPresetDoc>> watchAll() => _db
      .useView('stundenplanner/planPresets', includeDocs: true)
      .map(_docsFromView);

  /// One-shot read of every preset doc.
  Future<List<PlanPresetDoc>> loadAll() async => _docsFromView(
      await _db.query('stundenplanner/planPresets', includeDocs: true));

  Future<PlanPresetDoc> upsert(PlanPresetDoc doc) async {
    final toWrite = doc.id == null ? doc.copyWith(id: _uuid.v4()) : doc;
    return (await _db.put(toWrite)) as PlanPresetDoc;
  }

  Future<void> delete(PlanPresetDoc doc) async {
    if (doc.id == null || doc.rev == null) return;
    await _db.remove(doc.id!, doc.rev!);
  }

  static List<PlanPresetDoc> _docsFromView(ViewResult? result) {
    if (result == null) return const [];
    return [
      for (final row in result.rows)
        if (row.doc is PlanPresetDoc) row.doc as PlanPresetDoc,
    ];
  }
}
