import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:stundenplanner/planner/llm/claude_provider.dart';
import 'package:stundenplanner/planner/llm/constraint_translator.dart';
import 'package:stundenplanner/planner/llm/llm_provider.dart';
import 'package:stundenplanner/planner/llm/openai_compatible_provider.dart';
import 'package:stundenplanner/widgets/planner_transcript.dart';

/// plan.md Items 5 + 6: multi-turn history serialization (transcript →
/// [LlmTurn]s → provider wire format) and the auto-intent classifier.
class _FakeProvider implements LlmProvider {
  _FakeProvider(this.result);
  final LlmResult result;
  LlmRequest? lastRequest;

  @override
  Future<LlmResult> complete(LlmRequest request) async {
    lastRequest = request;
    return result;
  }

  @override
  Stream<String> completeStream(LlmRequest request) async* {
    lastRequest = request;
    yield result.text ?? '';
  }

  @override
  void close() {}
}

void main() {
  group('historyFromEntries', () {
    test('maps entries to alternating turns with compact assistant text', () {
      final history = historyFromEntries([
        UserChatMessage('Herr Müller nur mittwochs', intentLabel: 'Regel'),
        RuleResultEntry(savedLabels: const ['Müller: nur Mi']),
        UserChatMessage('und dienstags auch', intentLabel: 'Regel'),
        RuleResultEntry(savedLabels: const ['Müller: nur Di/Mi']),
      ]);
      expect(history, [
        (role: 'user', text: 'Herr Müller nur mittwochs'),
        (role: 'assistant', text: 'Regeln gespeichert: Müller: nur Mi'),
        (role: 'user', text: 'und dienstags auch'),
        (role: 'assistant', text: 'Regeln gespeichert: Müller: nur Di/Mi'),
      ]);
    });

    test('merges consecutive same-role turns and skips streaming answers', () {
      final history = historyFromEntries([
        UserChatMessage('Frage 1', intentLabel: 'Frage'),
        AnswerEntry('unfertig', done: false), // skipped
        SolveResultEntry('Plan erstellt: 3 Stunden platziert.', success: true),
        ErrorEntry('kaputt'),
      ]);
      expect(history, [
        (role: 'user', text: 'Frage 1'),
        (
          role: 'assistant',
          text: 'Plan erstellt: 3 Stunden platziert.\nFehler: kaputt'
        ),
      ]);
    });

    test('trims a leading assistant and a trailing user turn', () {
      final history = historyFromEntries([
        SolveResultEntry('Plan erstellt.', success: true), // leading assistant
        UserChatMessage('a', intentLabel: 'Regel'),
        RuleResultEntry(savedLabels: const ['x']),
        UserChatMessage('b', intentLabel: 'Regel'), // trailing user
      ]);
      expect(history, [
        (role: 'user', text: 'a'),
        (role: 'assistant', text: 'Regeln gespeichert: x'),
      ]);
    });

    test('maxTurns keeps the tail, then re-trims the edges', () {
      final entries = <ChatEntry>[
        for (var i = 0; i < 5; i++) ...[
          UserChatMessage('frage $i', intentLabel: 'Frage'),
          AnswerEntry('antwort $i', done: true),
        ],
      ];
      final history = historyFromEntries(entries, maxTurns: 3);
      // Tail of 3 = [answer 3, frage 4, antwort 4] → leading assistant trimmed.
      expect(history, [
        (role: 'user', text: 'frage 4'),
        (role: 'assistant', text: 'antwort 4'),
      ]);
    });
  });

  group('provider wire format with history', () {
    const turns = <LlmTurn>[
      (role: 'user', text: 'Herr Müller nur mittwochs'),
      (role: 'assistant', text: 'Regeln gespeichert: Müller: nur Mi'),
    ];

    test('Claude: history sits between system block and current message',
        () async {
      late Map<String, dynamic> sentBody;
      final mock = MockClient((req) async {
        sentBody = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'content': [
              {'type': 'text', 'text': 'ok'},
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
      await provider.complete(const LlmRequest(
          system: 'sys', userMessage: 'und dienstags auch', history: turns));

      expect(sentBody['messages'], [
        {'role': 'user', 'content': 'Herr Müller nur mittwochs'},
        {'role': 'assistant', 'content': 'Regeln gespeichert: Müller: nur Mi'},
        {'role': 'user', 'content': 'und dienstags auch'},
      ]);
      // System stays a separate (cacheable) block, not a message.
      expect((sentBody['system'] as List).single['text'], 'sys');
    });

    test('OpenAI-compatible: system first, then history, then current message',
        () async {
      late Map<String, dynamic> sentBody;
      final mock = MockClient((req) async {
        sentBody = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'content': 'ok'},
              },
            ],
          }),
          200,
        );
      });
      final provider = OpenAiCompatibleProvider(
        config: const LlmConfig(
            kind: LlmProviderKind.openAiCompatible,
            model: 'm',
            baseUrl: 'http://localhost:1234'),
        client: mock,
      );
      await provider.complete(const LlmRequest(
          system: 'sys', userMessage: 'und dienstags auch', history: turns));

      expect(sentBody['messages'], [
        {'role': 'system', 'content': 'sys'},
        {'role': 'user', 'content': 'Herr Müller nur mittwochs'},
        {'role': 'assistant', 'content': 'Regeln gespeichert: Müller: nur Mi'},
        {'role': 'user', 'content': 'und dienstags auch'},
      ]);
    });
  });

  group('classifyIntent', () {
    test('maps each vocabulary value to its kind', () async {
      for (final (value, kind) in [
        ('rule', ChatIntentKind.rule),
        ('edit', ChatIntentKind.edit),
        ('question', ChatIntentKind.question),
      ]) {
        final provider = _FakeProvider(LlmResult.structured({'intent': value}));
        final result =
            await ConstraintTranslator(provider).classifyIntent('text');
        expect(result, kind);
        // Strict single-enum schema, small budget.
        expect(provider.lastRequest!.wantsStructured, isTrue);
        expect(provider.lastRequest!.schemaStrict, isTrue);
      }
    });

    test('off-vocabulary answer degrades to null, never a guess', () async {
      final provider =
          _FakeProvider(const LlmResult.structured({'intent': 'banana'}));
      expect(
          await ConstraintTranslator(provider).classifyIntent('x'), isNull);
    });

    test('forwards conversation history for follow-up classification',
        () async {
      final provider =
          _FakeProvider(const LlmResult.structured({'intent': 'rule'}));
      await ConstraintTranslator(provider).classifyIntent(
        'und dienstags auch',
        history: const [
          (role: 'user', text: 'Herr Müller nur mittwochs'),
          (role: 'assistant', text: 'Regeln gespeichert: Müller: nur Mi'),
        ],
      );
      expect(provider.lastRequest!.history, hasLength(2));
      expect(provider.lastRequest!.history.first.role, 'user');
    });
  });
}
