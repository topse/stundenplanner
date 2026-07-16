import 'package:dart_mappable/dart_mappable.dart';
import 'package:dart_couch/dart_couch.dart';

part 'llm_settings.mapper.dart';

/// School-wide LLM provider configuration for the automatic-plan feature
/// (CLAUDE.md §"Automatic plan generation") — a singleton doc, admin-managed, replicating
/// with the schuljahr db so every planner shares the same provider/model.
///
/// **Secret handling (§10.8).** The non-secret config (which provider, model,
/// base URL) always lives here. The API key does **not**, by default: where it
/// lives is recorded in [keyScope]:
///   * `none`     — no key yet (local provider, or not configured).
///   * `personal` — the key is on *this device only*, in `shared_preferences`,
///     never in CouchDB (so a personal cloud key isn't replicated to the whole
///     school). [globalApiKey] stays null.
///   * `global`   — the school shares one key; it is stored in [globalApiKey]
///     here (the deliberate "global admin-settings store"). This *does*
///     replicate — that is the point of the shared scope — so it is an explicit
///     admin choice, not the default.
///
/// `providerKind` / `keyScope` are stored as strings to keep this model free of
/// a dependency on the planner layer's enums; the boundary maps them in
/// `LlmConfigService`.
@MappableClass(discriminatorValue: 'llmSettings')
class LlmSettings extends CouchDocumentBase with LlmSettingsMappable {
  static const singletonId = 'llmSettings';

  /// `claude` (Anthropic Messages API) or `openAiCompatible` (OpenAI / Ollama /
  /// LM Studio). Maps to `LlmProviderKind`.
  @MappableField()
  final String providerKind;

  /// Model id, e.g. `claude-opus-4-8` or a local model name. Empty until set.
  @MappableField()
  final String model;

  /// Base URL for the OpenAI-compatible providers (e.g.
  /// `http://localhost:11434/v1`). Null for Claude.
  @MappableField()
  final String? baseUrl;

  /// Where the API key lives: `none` / `personal` / `global`. Maps to
  /// `LlmKeyScope`.
  @MappableField()
  final String keyScope;

  /// The shared API key — **only** populated (and replicated) when
  /// [keyScope] is `global`. Null otherwise.
  @MappableField()
  final String? globalApiKey;

  LlmSettings({
    this.providerKind = 'claude',
    this.model = '',
    this.baseUrl,
    this.keyScope = 'none',
    this.globalApiKey,
    super.id = singletonId,
    super.rev,
    super.attachments,
    super.revisions,
    super.revsInfo,
    super.deleted,
    super.unmappedProps,
  });

  static final fromMap = LlmSettingsMapper.fromMap;
  static final fromJson = LlmSettingsMapper.fromJson;
}
