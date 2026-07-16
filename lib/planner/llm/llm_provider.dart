/// Provider-agnostic LLM interface for the automatic-plan feature
/// (CLAUDE.md §"Automatic plan generation"). The LLM only ever **translates language ↔
/// constraints and narrates results** — it never places lessons (§2). Concrete
/// implementations ([ClaudeProvider], [OpenAiCompatibleProvider]) differ only in
/// the wire shape and the structured-output mechanism; everything else (the
/// constraint vocabulary schema, the prompts, the validation) is shared.
library;

/// Which vendor an [LlmConfig] targets. Ollama and LM Studio both speak the
/// OpenAI-compatible API, so one [OpenAiCompatibleProvider] covers OpenAI,
/// Ollama, and LM Studio — three configs, one implementation (§4.1).
enum LlmProviderKind {
  /// Anthropic Messages API + tool-use forced output.
  claude,

  /// OpenAI / Ollama / LM Studio — chat-completions + JSON-schema response.
  openAiCompatible,
}

/// Resolved connection config for one provider. The API key is supplied here,
/// already fetched from whichever secret store the user chose — the providers
/// are pure given a config and never read settings or storage themselves.
class LlmConfig {
  const LlmConfig({
    required this.kind,
    required this.model,
    this.baseUrl,
    this.apiKey,
  });

  final LlmProviderKind kind;

  /// Model id, e.g. `claude-opus-4-8` or a local model name.
  final String model;

  /// Base URL for the OpenAI-compatible providers (e.g.
  /// `http://localhost:11434/v1`). Ignored by [LlmProviderKind.claude].
  final String? baseUrl;

  /// `null`/empty for local providers; required for cloud (Claude/OpenAI).
  final String? apiKey;
}

/// One prior conversation turn for multi-turn requests (plan.md Item 6).
/// [role] is `'user'` or `'assistant'`.
typedef LlmTurn = ({String role, String text});

/// One request to the model. When [schema] is non-null the provider forces a
/// **structured** response validated against it (the constraint vocabulary —
/// call sites 1 & 3); when null the provider returns free **text** (call site 2,
/// the German infeasibility explanation).
class LlmRequest {
  const LlmRequest({
    required this.system,
    required this.userMessage,
    this.history = const [],
    this.schema,
    this.schemaName = 'planning_constraints',
    this.maxTokens = 4096,
    this.schemaStrict = true,
  });

  /// System prompt — role, schema description, refusal contract, few-shots
  /// (§4.3). Treated as code, versioned in the repo.
  final String system;

  /// Prior conversation turns (plan.md Item 6), inserted between the
  /// (cacheable) system block and the current [userMessage] so follow-ups
  /// ("und dienstags auch") resolve against what came before. **Contract:**
  /// strictly alternating `user`/`assistant`, starting with `user` and ending
  /// with `assistant` — the Anthropic Messages API rejects non-alternating
  /// roles, and the current [userMessage] is always appended as the final
  /// `user` turn. `historyFromEntries` (planner_transcript.dart) produces a
  /// conforming list.
  final List<LlmTurn> history;

  /// The per-request payload: the entity catalog + the planner's NL text.
  final String userMessage;

  /// JSON schema the output must satisfy, or null for a free-text response.
  final Map<String, dynamic>? schema;

  /// Name of the tool / json_schema object carrying [schema].
  final String schemaName;

  final int maxTokens;

  /// Whether to ask the OpenAI-compatible provider for **strict** schema
  /// adherence. Strict mode requires every property to be `required` +
  /// `additionalProperties:false`, which a *variant/union* vocabulary (one
  /// object shape per constraint type) can't satisfy — so call sites with such
  /// a schema pass `false` and rely on the runtime parser (the trust boundary)
  /// to validate. Uniform schemas (all fields always present) keep it `true`.
  final bool schemaStrict;

  bool get wantsStructured => schema != null;
}

/// The model's response — exactly one of [json] (structured) or [text] is set,
/// matching the request's [LlmRequest.wantsStructured].
class LlmResult {
  const LlmResult.structured(Map<String, dynamic> this.json) : text = null;
  const LlmResult.text(String this.text) : json = null;

  final Map<String, dynamic>? json;
  final String? text;
}

/// Raised for any non-recoverable provider failure (transport error, non-2xx
/// status, or an unparseable / malformed response). Surfaced to the user as a
/// "couldn't reach the model" message — never silently swallowed.
class LlmException implements Exception {
  LlmException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() =>
      'LlmException(${statusCode != null ? 'HTTP $statusCode: ' : ''}$message)';
}

/// The single internal interface every vendor implements (§4.1).
abstract class LlmProvider {
  /// Translate / narrate per [request]. Returns a structured or text
  /// [LlmResult]; throws [LlmException] on failure.
  Future<LlmResult> complete(LlmRequest request);

  /// Streaming **text** completion (schema-less requests only — used for the
  /// free-text call sites: the Q&A answer and the infeasibility narration, where
  /// the planner sees the German prose appear live). Yields the answer in
  /// incremental chunks as the model produces them; concatenating every chunk
  /// gives the full text. Throws [LlmException] on transport / HTTP failure.
  Stream<String> completeStream(LlmRequest request);

  /// Release the underlying HTTP client.
  void close();
}

/// Shared connectivity probe for every provider. An *extension* (not an
/// interface method) because the concrete providers `implements LlmProvider`,
/// which wouldn't inherit a default-method body — this gives them all one
/// `ping()` with zero per-provider boilerplate.
extension LlmProviderPing on LlmProvider {
  /// Lightweight connectivity/auth check: a tiny schema-less round-trip
  /// ("hi"). It proves only that the endpoint is reachable and the key is
  /// accepted — deliberately *not* that structured output works (that's the
  /// real run's job). Far cheaper than the full constraint-schema call the
  /// "Verbindung testen" button used to make. Throws [LlmException] on failure.
  Future<void> ping() async {
    await complete(const LlmRequest(
      system: 'Antworte knapp.',
      userMessage: 'hi',
      // Not lower: a thinking model spends tokens on its reasoning channel
      // before any answer text — a 5-token cap made the ping fail as
      // "am Token-Limit abgeschnitten" although the endpoint was fine.
      maxTokens: 256,
    ));
  }
}
