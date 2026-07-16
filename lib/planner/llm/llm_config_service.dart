import 'package:http/http.dart' as http;

import '../../db/repositories/llm_settings_repository.dart';
import '../../db/write_conflict.dart';
import '../../models/models.dart';
import 'claude_provider.dart';
import 'llm_provider.dart';
import 'openai_compatible_provider.dart';
import 'personal_key_store.dart';

/// Where the API key lives (CLAUDE.md §"Automatic plan generation"). Mirrors the string
/// stored in [LlmSettings.keyScope]; the two are mapped at this boundary so the
/// persisted model stays free of a dependency on the planner layer.
enum LlmKeyScope {
  /// No key configured (a local provider, or not set up yet).
  none,

  /// Shared by the whole school, stored in the replicated [LlmSettings] doc.
  global,

  /// This device only, stored in `shared_preferences`, never replicated.
  personal;

  static LlmKeyScope fromName(String? name) =>
      LlmKeyScope.values.asNameMap()[name] ?? LlmKeyScope.none;
}

/// Bridges the persisted [LlmSettings] (+ the per-device key store) to a runtime
/// [LlmConfig] the providers consume. The providers stay pure — they never read
/// settings or storage; this service resolves the key from whichever scope the
/// admin chose and hands over a fully-populated config.
///
/// Also the single place that knows how to build a concrete [LlmProvider] from a
/// config ([buildProvider]), so call sites (the generate flow, the settings
/// "Verbindung testen" button) don't branch on provider kind themselves.
class LlmConfigService {
  LlmConfigService({
    required LlmSettingsRepository repo,
    required PersonalLlmKeyStore personalKeys,
  })  : _repo = repo,
        _personalKeys = personalKeys;

  final LlmSettingsRepository _repo;
  final PersonalLlmKeyStore _personalKeys;

  /// The raw persisted settings (for the settings UI), or `null` if unset.
  Future<LlmSettings?> loadSettings() => _repo.load();

  Stream<LlmSettings?> watchSettings() => _repo.watch();

  /// Persist the non-secret config + the chosen [keyScope], routing the key to
  /// the right store: `global` → the replicated doc; `personal` → this device's
  /// `shared_preferences`; `none` → neither (and any personal key is cleared).
  /// Tolerates a revision conflict (drops the doc write, keeps the personal
  /// write) like other non-optimistic settings writes.
  Future<void> saveSettings({
    required LlmProviderKind providerKind,
    required String model,
    String? baseUrl,
    required LlmKeyScope keyScope,
    String? apiKey,
  }) async {
    // Personal key lives off-CouchDB. Always reconcile it: set it when the
    // scope is personal, clear it otherwise so a downgrade doesn't strand a key.
    if (keyScope == LlmKeyScope.personal) {
      await _personalKeys.write(apiKey);
    } else {
      await _personalKeys.write(null);
    }

    final existing = await _repo.load();
    final next = (existing ?? LlmSettings()).copyWith(
      providerKind: providerKind.name,
      model: model,
      baseUrl: baseUrl,
      keyScope: keyScope.name,
      globalApiKey: keyScope == LlmKeyScope.global ? apiKey : null,
    );
    try {
      await _repo.save(next);
    } catch (e) {
      if (!isRevisionConflict(e)) rethrow;
      // Lost the rev race; the watch stream re-delivers the winning doc.
    }
  }

  /// Resolve a runtime [LlmConfig] from the stored settings + key store, or
  /// `null` when no provider is configured at all. The resolved [LlmConfig.apiKey]
  /// is non-null only when the chosen scope actually yields a key — a cloud
  /// provider with an empty key is still returned (the provider raises a clear
  /// "kein Schlüssel hinterlegt" error), so the caller can surface a precise
  /// message instead of a silent no-op.
  Future<LlmConfig?> resolveConfig() async {
    final s = await _repo.load();
    if (s == null) return null;
    return _toConfig(s);
  }

  Future<LlmConfig> _toConfig(LlmSettings s) async {
    final scope = LlmKeyScope.fromName(s.keyScope);
    final key = switch (scope) {
      LlmKeyScope.none => null,
      LlmKeyScope.global => s.globalApiKey,
      LlmKeyScope.personal => await _personalKeys.read(),
    };
    return LlmConfig(
      kind: _kindFromName(s.providerKind),
      model: s.model,
      baseUrl: s.baseUrl,
      apiKey: (key != null && key.isNotEmpty) ? key : null,
    );
  }

  /// Construct the concrete provider for [config]. The optional [client] is for
  /// tests; production passes none and each provider owns its `http.Client`.
  static LlmProvider buildProvider(LlmConfig config, {http.Client? client}) {
    return switch (config.kind) {
      LlmProviderKind.claude => ClaudeProvider(config: config, client: client),
      LlmProviderKind.openAiCompatible =>
        OpenAiCompatibleProvider(config: config, client: client),
    };
  }

  static LlmProviderKind _kindFromName(String name) =>
      LlmProviderKind.values.asNameMap()[name] ?? LlmProviderKind.claude;
}
