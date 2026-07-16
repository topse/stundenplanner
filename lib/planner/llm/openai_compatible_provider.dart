import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

import 'llm_provider.dart';

final _log = Logger('Llm.OpenAiCompatible');

/// One [LlmProvider] for **every OpenAI-compatible endpoint** — OpenAI, Ollama
/// (`:11434`), and LM Studio (`:1234`) — parametrised only by
/// [LlmConfig.baseUrl] / `model` / `apiKey` (§4.1). Posts to
/// `<baseUrl>/v1/chat/completions`; the `/v1` segment is appended automatically
/// when the configured base URL doesn't already carry one (see [_endpoint]).
///
/// **Structured output via `response_format: json_schema`** (the OpenAI-style
/// mechanism the local servers also implement): the constraint vocabulary is
/// sent as a `strict` json_schema and the model's answer arrives as JSON text in
/// `choices[0].message.content`, which we decode. A schema-less request is a
/// plain text completion.
///
/// The API key is optional — local servers ignore it; when present it is sent as
/// a bearer token (OpenAI).
class OpenAiCompatibleProvider implements LlmProvider {
  OpenAiCompatibleProvider({required this.config, http.Client? client})
      : _client = client ?? http.Client();

  final LlmConfig config;
  final http.Client _client;

  Uri get _endpoint {
    var base = (config.baseUrl ?? '').trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty) {
      throw LlmException('Keine Basis-URL für den Anbieter hinterlegt.');
    }
    // OpenAI, Ollama and LM Studio all serve the chat API under `/v1`. Tolerate
    // a base URL entered with *or* without it: a user who pastes LM Studio's
    // default `http://localhost:1234` would otherwise hit `/chat/completions`,
    // which LM Studio answers with a 200 HTML error page → "unerwartete
    // Antwort". Append `/v1` only when no version segment is already present.
    if (!RegExp(r'/v\d+$').hasMatch(base)) {
      base = '$base/v1';
    }
    return Uri.parse('$base/chat/completions');
  }

  @override
  Future<LlmResult> complete(LlmRequest request) async {
    final body = <String, dynamic>{
      'model': config.model,
      'max_tokens': request.maxTokens,
      'messages': [
        {'role': 'system', 'content': request.system},
        // Prior turns (plan.md Item 6) between system and the current message.
        for (final t in request.history) {'role': t.role, 'content': t.text},
        {'role': 'user', 'content': request.userMessage},
      ],
    };
    if (request.wantsStructured) {
      body['response_format'] = {
        'type': 'json_schema',
        'json_schema': {
          'name': request.schemaName,
          'schema': request.schema,
          'strict': request.schemaStrict,
        },
      };
    }

    final headers = <String, String>{'content-type': 'application/json'};
    final apiKey = config.apiKey;
    if (apiKey != null && apiKey.isNotEmpty) {
      headers['authorization'] = 'Bearer $apiKey';
    }

    final endpoint = _endpoint;
    _log.info(
      '→ POST $endpoint model=${config.model} '
      'system=${request.system.length}c user=${request.userMessage.length}c '
      'maxTokens=${request.maxTokens} structured=${request.wantsStructured} '
      'strict=${request.schemaStrict} hasKey=${apiKey != null && apiKey.isNotEmpty}',
    );
    // Full prompts only at FINE — opt-in, since they can be large.
    _log.fine(() => 'system prompt:\n${request.system}');
    _log.fine(() => 'user message:\n${request.userMessage}');

    final sw = Stopwatch()..start();
    final http.Response response;
    try {
      response = await _client.post(endpoint,
          headers: headers, body: jsonEncode(body));
    } catch (e) {
      _log.warning('transport error after ${sw.elapsedMilliseconds}ms: $e');
      throw LlmException('Verbindung zum Anbieter fehlgeschlagen: $e');
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      _log.warning('← ${response.statusCode} in ${sw.elapsedMilliseconds}ms: '
          '${response.body}');
      throw LlmException(
        'Anbieter-Fehler: ${response.body}',
        statusCode: response.statusCode,
      );
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty) {
      throw LlmException('Unerwartete Antwort des Anbieters.');
    }
    final choice = choices.first as Map;
    final finishReason = choice['finish_reason'];
    _log.info(
      '← ${response.statusCode} in ${sw.elapsedMilliseconds}ms '
      'body=${response.body.length}c finish=$finishReason '
      'usage=${decoded['usage'] ?? '-'}',
    );
    final message = choice['message'];
    final rawContent = (message is Map) ? message['content'] : null;
    if (rawContent is! String) {
      throw LlmException('Anbieter lieferte keinen Antworttext.');
    }
    _log.fine(() => 'content (${rawContent.length}c):\n$rawContent');

    // Thinking models (Qwen3, DeepSeek-R1, …) spend tokens on a reasoning
    // channel before the answer. LM Studio / Ollama put it in
    // `reasoning_content`; some servers inline it as a `<think>…</think>`
    // prefix in `content`. Either way it must not reach the JSON parser, and
    // an answer starved by `max_tokens` mid-reasoning must say so instead of
    // masquerading as "ungültiges JSON".
    final content = _stripInlineReasoning(rawContent);
    final truncated = finishReason == 'length';
    if (content.isEmpty) {
      final reasoning = (message as Map)['reasoning_content'];
      final wasReasoning = (reasoning is String &&
              reasoning.trim().isNotEmpty) ||
          rawContent.trim().startsWith('<think>');
      if (truncated) {
        throw LlmException(
          'Antwort wurde am Token-Limit abgeschnitten, bevor Antworttext '
          'entstand${wasReasoning ? ' (Denk-Modell: Ausgabe ging in den Reasoning-Kanal)' : ''} '
          '— maxTokens erhöhen oder das Reasoning des Modells deaktivieren.',
        );
      }
      if (wasReasoning) {
        throw LlmException(
          'Modell lieferte nur Denktext (Reasoning), keinen Antworttext.',
        );
      }
      throw LlmException('Anbieter lieferte keinen Antworttext.');
    }

    if (!request.wantsStructured) return LlmResult.text(content);

    final Object? parsed;
    try {
      parsed = jsonDecode(content);
    } catch (_) {
      throw LlmException(truncated
          ? 'Antwort wurde am Token-Limit abgeschnitten — unvollständiges '
              'JSON. maxTokens erhöhen.'
          : 'Modell lieferte ungültiges JSON.');
    }
    if (parsed is Map<String, dynamic>) return LlmResult.structured(parsed);
    if (parsed is Map) {
      return LlmResult.structured(Map<String, dynamic>.from(parsed));
    }
    throw LlmException('Modell lieferte kein strukturiertes Ergebnis.');
  }

  /// Removes a leading `<think>…</think>` reasoning block that some
  /// OpenAI-compatible servers inline into `content`. An *unclosed* `<think>`
  /// means the model was cut off while still reasoning — no answer text
  /// exists, so the result is empty (the caller turns that into a clear
  /// token-limit error).
  static String _stripInlineReasoning(String content) {
    final trimmed = content.trim();
    if (!trimmed.startsWith('<think>')) return trimmed;
    final end = trimmed.indexOf('</think>');
    if (end < 0) return '';
    return trimmed.substring(end + '</think>'.length).trim();
  }

  @override
  Stream<String> completeStream(LlmRequest request) async* {
    final endpoint = _endpoint;
    final headers = <String, String>{'content-type': 'application/json'};
    final apiKey = config.apiKey;
    if (apiKey != null && apiKey.isNotEmpty) {
      headers['authorization'] = 'Bearer $apiKey';
    }
    final httpReq = http.Request('POST', endpoint)
      ..headers.addAll(headers)
      ..body = jsonEncode(<String, dynamic>{
        'model': config.model,
        'max_tokens': request.maxTokens,
        'messages': [
          {'role': 'system', 'content': request.system},
          for (final t in request.history) {'role': t.role, 'content': t.text},
          {'role': 'user', 'content': request.userMessage},
        ],
        'stream': true,
      });

    _log.info('→ STREAM $endpoint model=${config.model}');
    final http.StreamedResponse resp;
    try {
      resp = await _client.send(httpReq);
    } catch (e) {
      throw LlmException('Verbindung zum Anbieter fehlgeschlagen: $e');
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      final body = await resp.stream.bytesToString();
      _log.warning('← stream ${resp.statusCode}: $body');
      throw LlmException('Anbieter-Fehler: $body', statusCode: resp.statusCode);
    }

    final lines =
        resp.stream.transform(utf8.decoder).transform(const LineSplitter());
    await for (final line in lines) {
      if (!line.startsWith('data:')) continue;
      final data = line.substring(5).trim();
      if (data.isEmpty) continue;
      if (data == '[DONE]') break;
      final Map<String, dynamic> json;
      try {
        json = jsonDecode(data) as Map<String, dynamic>;
      } catch (_) {
        continue;
      }
      final choices = json['choices'];
      if (choices is List && choices.isNotEmpty) {
        final delta = (choices.first as Map)['delta'];
        final content = delta is Map ? delta['content'] : null;
        if (content is String && content.isNotEmpty) yield content;
      }
    }
  }

  @override
  void close() => _client.close();
}
