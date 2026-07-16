import 'package:dart_couch/dart_couch.dart';

import '../../models/models.dart';

class ProjectSettingsRepository {
  ProjectSettingsRepository(this._db);

  final DartCouchDb _db;

  Stream<ProjectSettings?> watch() => _db
      .useDoc(ProjectSettings.singletonId)
      .map((doc) => doc is ProjectSettings ? doc : null);

  Future<ProjectSettings> ensureExists({
    String defaultSchoolYear = '',
    bool defaultIncludeSaturday = false,
    int defaultSlotsPerDay = 8,
  }) async {
    final existing = await _db.get(ProjectSettings.singletonId);
    if (existing is ProjectSettings) return existing;
    final fresh = ProjectSettings(
      schoolYear: defaultSchoolYear,
      includeSaturday: defaultIncludeSaturday,
      slotsPerDay: defaultSlotsPerDay,
    );
    return (await _db.put(fresh)) as ProjectSettings;
  }

  Future<ProjectSettings> update(ProjectSettings next) async =>
      (await _db.put(next)) as ProjectSettings;
}
