import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:stundenplanner/planner/llm/claude_provider.dart';
import 'package:stundenplanner/planner/llm/llm_provider.dart';
import 'package:stundenplanner/planner/llm/openai_compatible_provider.dart';

const _schema = {'type': 'object'};

LlmRequest structuredReq() => const LlmRequest(
      system: 'sys',
      userMessage: 'usr',
      schema: _schema,
      schemaName: 'planning_constraints',
    );

LlmRequest textReq() =>
    const LlmRequest(system: 'sys', userMessage: 'usr');

void main() {
  group('ClaudeProvider', () {
    test('forces tool-use for structured output and parses tool_use.input',
        () async {
      late Map<String, dynamic> sentBody;
      late Map<String, String> sentHeaders;
      final mock = MockClient((req) async {
        sentBody = jsonDecode(req.body) as Map<String, dynamic>;
        sentHeaders = req.headers;
        return http.Response(
          jsonEncode({
            'content': [
              {
                'type': 'tool_use',
                'name': 'planning_constraints',
                'input': {'constraints': [], 'unsupported': []},
              },
            ],
          }),
          200,
        );
      });
      final provider = ClaudeProvider(
        config: const LlmConfig(
          kind: LlmProviderKind.claude,
          model: 'claude-opus-4-8',
          apiKey: 'sk-test',
        ),
        client: mock,
      );

      final result = await provider.complete(structuredReq());

      // Request shape: forced tool-use with the schema embedded.
      expect(sentBody['model'], 'claude-opus-4-8');
      expect(sentBody['tool_choice'],
          {'type': 'tool', 'name': 'planning_constraints'});
      expect((sentBody['tools'] as List).single['input_schema'], _schema);
      expect(sentHeaders['x-api-key'], 'sk-test');
      expect(sentHeaders['anthropic-version'], '2023-06-01');
      // Parsed structured result.
      expect(result.json, {'constraints': [], 'unsupported': []});
    });

    test('text request omits tools and parses text blocks', () async {
      final mock = MockClient((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body.containsKey('tools'), isFalse);
        return http.Response(
          jsonEncode({
            'content': [
              {'type': 'text', 'text': 'Kein gültiger Plan.'},
            ],
          }),
          200,
        );
      });
      final provider = ClaudeProvider(
        config: const LlmConfig(
            kind: LlmProviderKind.claude,
            model: 'claude-opus-4-8',
            apiKey: 'sk-test'),
        client: mock,
      );
      final result = await provider.complete(textReq());
      expect(result.text, 'Kein gültiger Plan.');
    });

    test('missing api key throws before any request', () async {
      var called = false;
      final mock = MockClient((req) async {
        called = true;
        return http.Response('', 200);
      });
      final provider = ClaudeProvider(
        config: const LlmConfig(
            kind: LlmProviderKind.claude, model: 'claude-opus-4-8'),
        client: mock,
      );
      expect(provider.complete(structuredReq()), throwsA(isA<LlmException>()));
      expect(called, isFalse);
    });

    test('non-2xx throws LlmException with status', () async {
      final mock = MockClient((req) async => http.Response('nope', 401));
      final provider = ClaudeProvider(
        config: const LlmConfig(
            kind: LlmProviderKind.claude,
            model: 'claude-opus-4-8',
            apiKey: 'bad'),
        client: mock,
      );
      await expectLater(
        provider.complete(structuredReq()),
        throwsA(isA<LlmException>()
            .having((e) => e.statusCode, 'statusCode', 401)),
      );
    });
  });

  group('OpenAiCompatibleProvider', () {
    test('sends json_schema response_format and decodes content JSON',
        () async {
      late Map<String, dynamic> sentBody;
      late Map<String, String> sentHeaders;
      late String sentUrl;
      final mock = MockClient((req) async {
        sentBody = jsonDecode(req.body) as Map<String, dynamic>;
        sentHeaders = req.headers;
        sentUrl = req.url.toString();
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({'constraints': []}),
                },
              },
            ],
          }),
          200,
        );
      });
      final provider = OpenAiCompatibleProvider(
        config: const LlmConfig(
          kind: LlmProviderKind.openAiCompatible,
          model: 'llama3',
          baseUrl: 'http://localhost:11434/v1/', // trailing slash trimmed
          apiKey: 'key',
        ),
        client: mock,
      );

      final result = await provider.complete(structuredReq());

      expect(sentUrl, 'http://localhost:11434/v1/chat/completions');
      expect(sentHeaders['authorization'], 'Bearer key');
      final rf = sentBody['response_format'] as Map;
      expect(rf['type'], 'json_schema');
      expect((rf['json_schema'] as Map)['schema'], _schema);
      expect(result.json, {'constraints': []});
    });

    test('appends /v1 when the base URL omits it (LM Studio default)', () async {
      late String sentUrl;
      final mock = MockClient((req) async {
        sentUrl = req.url.toString();
        return http.Response(
          jsonEncode({
            'choices': [
              {'message': {'content': jsonEncode({'constraints': []})}},
            ],
          }),
          200,
        );
      });
      final provider = OpenAiCompatibleProvider(
        config: const LlmConfig(
          kind: LlmProviderKind.openAiCompatible,
          model: 'gemma',
          baseUrl: 'http://localhost:1234', // no /v1, no trailing slash
        ),
        client: mock,
      );

      await provider.complete(structuredReq());
      expect(sentUrl, 'http://localhost:1234/v1/chat/completions');
    });

    test('no api key → no Authorization header (local provider)', () async {
      late Map<String, String> sentHeaders;
      final mock = MockClient((req) async {
        sentHeaders = req.headers;
        return http.Response(
          jsonEncode({
            'choices': [
              {'message': {'content': 'prose'}},
            ],
          }),
          200,
        );
      });
      final provider = OpenAiCompatibleProvider(
        config: const LlmConfig(
          kind: LlmProviderKind.openAiCompatible,
          model: 'local',
          baseUrl: 'http://localhost:1234/v1',
        ),
        client: mock,
      );
      final result = await provider.complete(textReq());
      expect(sentHeaders.containsKey('authorization'), isFalse);
      expect(result.text, 'prose');
    });

    test('invalid JSON content throws', () async {
      final mock = MockClient((req) async => http.Response(
            jsonEncode({
              'choices': [
                {'message': {'content': 'not json {'}},
              ],
            }),
            200,
          ));
      final provider = OpenAiCompatibleProvider(
        config: const LlmConfig(
          kind: LlmProviderKind.openAiCompatible,
          model: 'local',
          baseUrl: 'http://localhost:1234/v1',
        ),
        client: mock,
      );
      await expectLater(
          provider.complete(structuredReq()), throwsA(isA<LlmException>()));
    });

    // Thinking models (Qwen3, DeepSeek-R1, …) route output through a
    // reasoning channel; the provider must strip it, and must name the token
    // limit instead of "ungültiges JSON" when reasoning ate the whole budget.
    OpenAiCompatibleProvider localProvider(http.Client mock) =>
        OpenAiCompatibleProvider(
          config: const LlmConfig(
            kind: LlmProviderKind.openAiCompatible,
            model: 'local',
            baseUrl: 'http://localhost:1234/v1',
          ),
          client: mock,
        );

    http.Response chatResponse(Map<String, dynamic> message,
            {String? finishReason}) =>
        http.Response(
          jsonEncode({
            'choices': [
              {
                'message': message,
                'finish_reason': ?finishReason,
              },
            ],
          }),
          200,
        );

    test('inline <think> block is stripped before the JSON parse', () async {
      final provider = localProvider(MockClient((req) async => chatResponse({
            'content':
                '<think>rule oder edit? Wohl rule.</think>\n{"intent":"rule"}',
          }, finishReason: 'stop')));
      final result = await provider.complete(structuredReq());
      expect(result.json, {'intent': 'rule'});
    });

    test('empty content + finish_reason length → token-limit error, not JSON',
        () async {
      final provider = localProvider(MockClient((req) async => chatResponse({
            'content': '',
            'reasoning_content': 'Hmm, ist das eine Regel oder',
          }, finishReason: 'length')));
      await expectLater(
        provider.complete(structuredReq()),
        throwsA(isA<LlmException>()
            .having((e) => e.message, 'message', contains('Token-Limit'))),
      );
    });

    test('unclosed <think> cut off by length → token-limit error', () async {
      final provider = localProvider(MockClient((req) async => chatResponse({
            'content': '<think>Der Nutzer möchte, dass',
          }, finishReason: 'length')));
      await expectLater(
        provider.complete(structuredReq()),
        throwsA(isA<LlmException>()
            .having((e) => e.message, 'message', contains('Token-Limit'))),
      );
    });

    test('reasoning-only answer without truncation → clear error', () async {
      final provider = localProvider(MockClient((req) async => chatResponse({
            'content': '',
            'reasoning_content': 'nur Denktext',
          }, finishReason: 'stop')));
      await expectLater(
        provider.complete(structuredReq()),
        throwsA(isA<LlmException>()
            .having((e) => e.message, 'message', contains('Denktext'))),
      );
    });

    test('truncated JSON (finish_reason length) names the token limit',
        () async {
      final provider = localProvider(MockClient((req) async => chatResponse({
            'content': '{"intent": "ru',
          }, finishReason: 'length')));
      await expectLater(
        provider.complete(structuredReq()),
        throwsA(isA<LlmException>()
            .having((e) => e.message, 'message', contains('Token-Limit'))),
      );
    });
  });
}
