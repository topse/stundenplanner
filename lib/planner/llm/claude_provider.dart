import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

import 'llm_provider.dart';

final _log = Logger('Llm.Claude');

/// [LlmProvider] for the Anthropic **Messages API**
/// (`POST https://api.anthropic.com/v1/messages`). Raw HTTP by necessity —
/// there is no official Anthropic Dart SDK — using `package:http`, which runs
/// on web (BrowserClient) and desktop alike.
///
/// **Structured output via forced tool-use** (the canonical Messages-API way to
/// pin output to a JSON schema): the request declares a single tool whose
/// `input_schema` is the constraint vocabulary and sets
/// `tool_choice: {type: "tool", name: ...}`, so the model must answer with a
/// `tool_use` block whose `input` already validates against the schema. A
/// schema-less request is an ordinary text completion (the infeasibility-prose
/// call site).
///
/// Pinned to model id `claude-opus-4-8` by default via [LlmConfig.model]. No
/// `temperature`/`top_p` and no assistant prefill — both are rejected on
/// Opus 4.8. The `anthropic-version` header is required.
class ClaudeProvider implements LlmProvider {
  ClaudeProvider({required this.config, http.Client? client})
      : _client = client ?? http.Client();

  final LlmConfig config;
  final http.Client _client;

  static final _endpoint = Uri.parse('https://api.anthropic.com/v1/messages');
  static const _anthropicVersion = '2023-06-01';

  @override
  Future<LlmResult> complete(LlmRequest request) async {
    final apiKey = config.apiKey;
    if (apiKey == null || apiKey.isEmpty) {
      throw LlmException('Kein Anthropic-API-Schlüssel hinterlegt.');
    }

    final body = _buildBody(request);

    _log.info(
      '→ POST $_endpoint model=${config.model} '
      'system=${request.system.length}c user=${request.userMessage.length}c '
      'maxTokens=${request.maxTokens} structured=${request.wantsStructured}',
    );
    _log.fine(() => 'system prompt:\n${request.system}');
    _log.fine(() => 'user message:\n${request.userMessage}');

    final sw = Stopwatch()..start();
    final http.Response response;
    try {
      response = await _client.post(
        _endpoint,
        headers: _headers(apiKey),
        body: jsonEncode(body),
      );
    } catch (e) {
      _log.warning('transport error after ${sw.elapsedMilliseconds}ms: $e');
      throw LlmException('Verbindung zur Anthropic-API fehlgeschlagen: $e');
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      _log.warning('← ${response.statusCode} in ${sw.elapsedMilliseconds}ms: '
          '${response.body}');
      throw LlmException(
        'Anthropic-API-Fehler: ${response.body}',
        statusCode: response.statusCode,
      );
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    _log.info(
      '← ${response.statusCode} in ${sw.elapsedMilliseconds}ms '
      'body=${response.body.length}c usage=${decoded['usage'] ?? '-'}',
    );
    final content = decoded['content'];
    if (content is! List) {
      throw LlmException('Unerwartete Antwort der Anthropic-API.');
    }

    if (request.wantsStructured) {
      for (final block in content) {
        if (block is Map && block['type'] == 'tool_use') {
          final input = block['input'];
          if (input is Map<String, dynamic>) return LlmResult.structured(input);
          if (input is Map) {
            return LlmResult.structured(Map<String, dynamic>.from(input));
          }
        }
      }
      throw LlmException('Modell lieferte kein strukturiertes Ergebnis.');
    }

    final text = StringBuffer();
    for (final block in content) {
      if (block is Map && block['type'] == 'text' && block['text'] is String) {
        text.write(block['text']);
      }
    }
    return LlmResult.text(text.toString());
  }

  @override
  Stream<String> completeStream(LlmRequest request) async* {
    final apiKey = config.apiKey;
    if (apiKey == null || apiKey.isEmpty) {
      throw LlmException('Kein Anthropic-API-Schlüssel hinterlegt.');
    }
    final httpReq = http.Request('POST', _endpoint)
      ..headers.addAll(_headers(apiKey))
      ..body = jsonEncode(_buildBody(request, stream: true));

    _log.info('→ STREAM $_endpoint model=${config.model}');
    final http.StreamedResponse resp;
    try {
      resp = await _client.send(httpReq);
    } catch (e) {
      throw LlmException('Verbindung zur Anthropic-API fehlgeschlagen: $e');
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      final body = await resp.stream.bytesToString();
      _log.warning('← stream ${resp.statusCode}: $body');
      throw LlmException('Anthropic-API-Fehler: $body', statusCode: resp.statusCode);
    }

    final lines =
        resp.stream.transform(utf8.decoder).transform(const LineSplitter());
    await for (final line in lines) {
      if (!line.startsWith('data:')) continue;
      final data = line.substring(5).trim();
      if (data.isEmpty) continue;
      final Map<String, dynamic> json;
      try {
        json = jsonDecode(data) as Map<String, dynamic>;
      } catch (_) {
        continue; // ignore keep-alives / non-JSON
      }
      if (json['type'] == 'content_block_delta') {
        final delta = json['delta'];
        if (delta is Map &&
            delta['type'] == 'text_delta' &&
            delta['text'] is String) {
          yield delta['text'] as String;
        }
      } else if (json['type'] == 'error') {
        throw LlmException('Anthropic-Streaming-Fehler: ${json['error']}');
      }
    }
  }

  /// Request body with a **cacheable** system block + tool definition: both are
  /// static code, so marking them `cache_control: ephemeral` lets Anthropic
  /// reuse the prefix across calls (a no-op below the model's minimum cacheable
  /// length). The per-request catalog stays in the user message, uncached.
  Map<String, dynamic> _buildBody(LlmRequest request, {bool stream = false}) {
    final body = <String, dynamic>{
      'model': config.model,
      'max_tokens': request.maxTokens,
      'system': [
        {
          'type': 'text',
          'text': request.system,
          'cache_control': {'type': 'ephemeral'},
        },
      ],
      'messages': [
        // History (plan.md Item 6) sits after the cacheable system block, so
        // the cached prefix stays stable across turns.
        for (final t in request.history) {'role': t.role, 'content': t.text},
        {'role': 'user', 'content': request.userMessage},
      ],
      if (stream) 'stream': true,
    };
    if (request.wantsStructured) {
      body['tools'] = [
        {
          'name': request.schemaName,
          'description':
              'Gibt die interpretierten Planungs-Constraints strukturiert zurück.',
          'input_schema': request.schema,
          'cache_control': {'type': 'ephemeral'},
        },
      ];
      body['tool_choice'] = {'type': 'tool', 'name': request.schemaName};
    }
    return body;
  }

  Map<String, String> _headers(String apiKey) => {
        'content-type': 'application/json',
        'x-api-key': apiKey,
        'anthropic-version': _anthropicVersion,
        // Required for direct browser (web) calls; harmless on desktop.
        'anthropic-dangerous-direct-browser-access': 'true',
      };

  @override
  void close() => _client.close();
}
