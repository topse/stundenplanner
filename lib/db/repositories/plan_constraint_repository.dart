import 'package:dart_couch/dart_couch.dart';
import 'package:uuid/uuid.dart';

import '../../models/models.dart';

/// Persistence for the school-wide [PlanConstraintDoc] set (CLAUDE.md §"Automatic
/// plan generation"). A small collection: read reactively via the
/// `planConstraints` view, written by `put`, removed by `remove`. The planner
/// sidebar watches [watchAll]; generation runs read [loadAll] once and apply
/// every `enabled` doc.
class PlanConstraintRepository {
  PlanConstraintRepository(this._db);

  final DartCouchDb _db;
  static const _uuid = Uuid();

  Stream<List<PlanConstraintDoc>> watchAll() => _db
      .useView('stundenplanner/planConstraints', includeDocs: true)
      .map(_docsFromView);

  /// One-shot read of every constraint doc (generation reads this, not the
  /// stream — it needs a snapshot, not live updates mid-solve).
  Future<List<PlanConstraintDoc>> loadAll() async => _docsFromView(
      await _db.query('stundenplanner/planConstraints', includeDocs: true));

  Future<PlanConstraintDoc> upsert(PlanConstraintDoc doc) async {
    final toWrite = doc.id == null ? doc.copyWith(id: _uuid.v4()) : doc;
    return (await _db.put(toWrite)) as PlanConstraintDoc;
  }

  Future<void> delete(PlanConstraintDoc doc) async {
    if (doc.id == null || doc.rev == null) return;
    await _db.remove(doc.id!, doc.rev!);
  }

  static List<PlanConstraintDoc> _docsFromView(ViewResult? result) {
    if (result == null) return const [];
    return [
      for (final row in result.rows)
        if (row.doc is PlanConstraintDoc) row.doc as PlanConstraintDoc,
    ];
  }
}
