import 'package:dart_couch/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stundenplanner/db/repositories/llm_settings_repository.dart';
import 'package:stundenplanner/db/stundenplanner_migration.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/planner/llm/claude_provider.dart';
import 'package:stundenplanner/planner/llm/llm_config_service.dart';
import 'package:stundenplanner/planner/llm/llm_provider.dart';
import 'package:stundenplanner/planner/llm/openai_compatible_provider.dart';
import 'package:stundenplanner/planner/llm/personal_key_store.dart';

/// In-memory [PersonalLlmKeyStore] so tests never touch real device storage.
class _FakeKeyStore implements PersonalLlmKeyStore {
  String? value;
  @override
  Future<String?> read() async => (value?.isEmpty ?? true) ? null : value;
  @override
  Future<void> write(String? key) async => value = key;
}

/// Resolution of the persisted [LlmSettings] (+ per-device key store) into a
/// runtime [LlmConfig], covering the three key scopes (§10.8) and the provider
/// factory. Runs against a real local CouchDB so the doc round-trip + the
/// secret-routing (global → replicated doc, personal → off-CouchDB store) are
/// both exercised.
void main() {
  late Directory dir;
  late LocalDartCouchServer server;
  late DartCouchDb db;
  late LlmSettingsRepository repo;
  late _FakeKeyStore keys;
  late LlmConfigService service;

  setUpAll(() {
    DartCouchDb.ensureInitialized();
    initializeMappers();
  });

  setUp(() async {
    dir = Directory(p.join(Directory.systemTemp.path,
        'sp_llmcfg_${DateTime.now().microsecondsSinceEpoch}'));
    server = LocalDartCouchServer(dir, migration: StundenplannerMigration());
    var existing = await server.db('testdb');
    if (existing == null) {
      await server.createDatabase('testdb');
      existing = await server.db('testdb');
    }
    db = existing!;
    repo = LlmSettingsRepository(db);
    keys = _FakeKeyStore();
    service = LlmConfigService(repo: repo, personalKeys: keys);
  });

  tearDown(() async {
    await server.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('unconfigured: resolveConfig is null', () async {
    expect(await service.resolveConfig(), isNull);
  });

  test('global scope: key lives in the replicated doc, not the device', () async {
    await service.saveSettings(
      providerKind: LlmProviderKind.claude,
      model: 'claude-opus-4-8',
      keyScope: LlmKeyScope.global,
      apiKey: 'sk-global',
    );

    final doc = await repo.load();
    expect(doc!.globalApiKey, 'sk-global', reason: 'shared key in the doc');
    expect(keys.value, isNull, reason: 'personal store untouched');

    final config = await service.resolveConfig();
    expect(config!.kind, LlmProviderKind.claude);
    expect(config.model, 'claude-opus-4-8');
    expect(config.apiKey, 'sk-global');
  });

  test('personal scope: key lives on the device, never in the doc', () async {
    await service.saveSettings(
      providerKind: LlmProviderKind.claude,
      model: 'claude-opus-4-8',
      keyScope: LlmKeyScope.personal,
      apiKey: 'sk-personal',
    );

    final doc = await repo.load();
    expect(doc!.globalApiKey, isNull, reason: 'personal key never replicates');
    expect(keys.value, 'sk-personal');

    final config = await service.resolveConfig();
    expect(config!.apiKey, 'sk-personal');
  });

  test('none scope (local provider): resolved key is null', () async {
    await service.saveSettings(
      providerKind: LlmProviderKind.openAiCompatible,
      model: 'llama3',
      baseUrl: 'http://localhost:11434/v1',
      keyScope: LlmKeyScope.none,
    );

    final config = await service.resolveConfig();
    expect(config!.kind, LlmProviderKind.openAiCompatible);
    expect(config.baseUrl, 'http://localhost:11434/v1');
    expect(config.apiKey, isNull);
  });

  test('downgrade from personal to global clears the device key', () async {
    await service.saveSettings(
      providerKind: LlmProviderKind.claude,
      model: 'm',
      keyScope: LlmKeyScope.personal,
      apiKey: 'sk-device',
    );
    expect(keys.value, 'sk-device');

    await service.saveSettings(
      providerKind: LlmProviderKind.claude,
      model: 'm',
      keyScope: LlmKeyScope.global,
      apiKey: 'sk-shared',
    );
    expect(keys.value, isNull, reason: 'stale device key cleared on downgrade');
    expect((await repo.load())!.globalApiKey, 'sk-shared');
  });

  test('buildProvider picks the impl from the kind', () {
    expect(
      LlmConfigService.buildProvider(
          const LlmConfig(kind: LlmProviderKind.claude, model: 'm')),
      isA<ClaudeProvider>(),
    );
    expect(
      LlmConfigService.buildProvider(const LlmConfig(
          kind: LlmProviderKind.openAiCompatible,
          model: 'm',
          baseUrl: 'http://x/v1')),
      isA<OpenAiCompatibleProvider>(),
    );
  });
}
