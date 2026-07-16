import 'package:dart_couch/dart_couch.dart';

import '../../models/models.dart';

/// Persistence for the school-wide [LlmSettings] singleton (the automatic-plan
/// LLM provider config). Mirrors [ProjectSettingsRepository]: a single doc with
/// a fixed id, read by `get`/`useDoc`, written by `put`.
class LlmSettingsRepository {
  LlmSettingsRepository(this._db);

  final DartCouchDb _db;

  Stream<LlmSettings?> watch() => _db
      .useDoc(LlmSettings.singletonId)
      .map((doc) => doc is LlmSettings ? doc : null);

  /// The current settings doc, or `null` when the school hasn't configured a
  /// provider yet.
  Future<LlmSettings?> load() async {
    final doc = await _db.get(LlmSettings.singletonId);
    return doc is LlmSettings ? doc : null;
  }

  /// Upsert the settings doc. Caller passes the doc carrying the current rev
  /// (from [load]/[watch]) so the put doesn't 409 against itself.
  Future<LlmSettings> save(LlmSettings next) async =>
      (await _db.put(next)) as LlmSettings;
}
