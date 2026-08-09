import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/planner/llm/constraint_spec.dart';
import 'package:stundenplanner/planner/llm/constraint_translator.dart';
import 'package:stundenplanner/planner/llm/llm_provider.dart';

/// A provider scripted for the **decomposed pipeline**: `translate` makes a
/// router call (schema `rules`) then one focused extractor call per rule (schema
/// `slot`/`day`/`latest`/`count`/`target`). [bySchema] maps a request's
/// `schemaName` to the canned JSON that stage should return; schema-less calls
/// (answerQuestion / explainInfeasibility) get [text]. Records every request.
class ScriptedProvider implements LlmProvider {
  ScriptedProvider({this.bySchema = const {}, this.text = ''});
  final Map<String, Map<String, dynamic>> bySchema;
  final String text;
  final requests = <LlmRequest>[];

  LlmRequest? get lastRequest => requests.isEmpty ? null : requests.last;

  @override
  Future<LlmResult> complete(LlmRequest request) async {
    requests.add(request);
    final json = bySchema[request.schemaName];
    return json != null ? LlmResult.structured(json) : LlmResult.text(text);
  }

  @override
  Stream<String> completeStream(LlmRequest request) async* {
    requests.add(request);
    final mid = text.length ~/ 2;
    if (mid > 0) yield text.substring(0, mid);
    yield text.substring(mid);
  }

  @override
  void close() {}
}

const catalog = EntityCatalog(
  teacherNames: {'T1': 'Müller'},
  classNames: {'K1': '10a'},
  blueprintLabels: {'bp': 'Mathe'},
);

// Two teachers sharing a Kürzel — the ambiguity case a shortName can't resolve.
const ambiguousCatalog = EntityCatalog(
  teacherNames: {'T1': 'SA', 'T2': 'SA'},
);

// Catalog for the `block` rule (teachers + a class + Fächer).
const blockCatalog = EntityCatalog(
  teacherNames: {'t-meier': 'Meier', 't-schulze': 'Schulze'},
  classNames: {'k-ebt': 'EBT'},
  fachNames: {'f-eng': 'Englisch', 'f-ft': 'Fachtheorie'},
  numDays: 5,
  slotsPerDay: 8,
);

/// One router rule + (optionally) one extractor payload, keyed by schema name.
Map<String, Map<String, dynamic>> _script({
  required String type,
  required String text,
  bool soft = false,
  String? extractorSchema,
  Map<String, dynamic>? extractorJson,
}) =>
    {
      'rules': {
        'rules': [
          {'type': type, 'text': text, 'soft': soft},
        ],
      },
      if (extractorSchema != null && extractorJson != null)
        extractorSchema: extractorJson,
    };

void main() {
  group('translate — pipeline', () {
    test('router → extractor → resolved spec (happy path)', () async {
      final provider = ScriptedProvider(
        bySchema: _script(
          type: 'dayOff',
          text: 'Müller hat montags frei',
          extractorSchema: 'day',
          extractorJson: {'target': 'Müller', 'days': [0]},
        ),
      );
      final result = await ConstraintTranslator(provider)
          .translate(nlText: 'Müller hat montags frei', catalog: catalog);

      expect(result.specs.map((s) => s.type), ['dayOff']);
      expect((result.specs.single as DayOffSpec).resourceId, 'T1');
      expect(result.hasRejections, isFalse);
      // Router first, then exactly one extractor (schema 'day').
      expect(provider.requests.first.schemaName, 'rules');
      expect(provider.requests[1].schemaName, 'day');
    });

    test('honorific/first-last name resolves via teacherKeys', () async {
      const namedCatalog = EntityCatalog(
        teacherNames: {'T1': 'MÜ'},
        teacherKeys: {
          'T1': ['Müller', 'Anna', 'Anna Müller']
        },
      );
      final provider = ScriptedProvider(
        bySchema: _script(
          type: 'dayOff',
          text: 'Herr Müller hat montags frei',
          extractorSchema: 'day',
          extractorJson: {'target': 'Herr Müller', 'days': [0]},
        ),
      );
      final result = await ConstraintTranslator(provider).translate(
          nlText: 'Herr Müller hat montags frei', catalog: namedCatalog);
      expect((result.specs.single as DayOffSpec).resourceId, 'T1');
    });

    test('trust boundary: an off-vocabulary type is dropped, not solved',
        () async {
      final provider = ScriptedProvider(
        bySchema: _script(type: 'teleport', text: 'irgendwas'),
      );
      final result = await ConstraintTranslator(provider)
          .translate(nlText: 'irgendwas', catalog: catalog);
      expect(result.specs, isEmpty);
      expect(result.unsupported.any((s) => s.contains('teleport')), isTrue);
      // No extractor is called for an unknown type.
      expect(provider.requests.length, 1);
    });

    test('unknown name → unresolved (never guessed)', () async {
      final provider = ScriptedProvider(
        bySchema: _script(
          type: 'dayOff',
          text: 'Wagner hat montags frei',
          extractorSchema: 'day',
          extractorJson: {'target': 'Wagner', 'days': [0]},
        ),
      );
      final result = await ConstraintTranslator(provider)
          .translate(nlText: 'Wagner hat montags frei', catalog: catalog);
      expect(result.specs, isEmpty);
      expect(result.unresolved, contains('Wagner'));
    });

    test('ambiguous name → surfaced for disambiguation, not guessed', () async {
      final provider = ScriptedProvider(
        bySchema: _script(
          type: 'dayOff',
          text: 'SA hat montags frei',
          extractorSchema: 'day',
          extractorJson: {'target': 'SA', 'days': [0]},
        ),
      );
      final result = await ConstraintTranslator(provider)
          .translate(nlText: 'SA hat montags frei', catalog: ambiguousCatalog);
      expect(result.specs, isEmpty);
      expect(result.ambiguous.single.name, 'SA');
      expect(result.ambiguous.single.candidateIds.toSet(), {'T1', 'T2'});
      expect(result.hasRejections, isTrue);
    });

    test('unknown time slang ("Block") is refused deterministically', () async {
      // forbidSlot is a slot-shape rule; the code-level denylist catches "Block"
      // BEFORE any extractor call, so refusal never depends on the model.
      final provider = ScriptedProvider(
        bySchema: _script(type: 'forbidSlot', text: 'Müller nur im 3. Block'),
      );
      final result = await ConstraintTranslator(provider)
          .translate(nlText: 'Müller nur im 3. Block', catalog: catalog);
      expect(result.specs, isEmpty);
      expect(result.unsupported.any((s) => s.toLowerCase().contains('block')),
          isTrue);
      expect(provider.requests.length, 1, reason: 'no extractor call');
    });

    test('doppelstunden routes to an all-blueprints spec (no extractor)',
        () async {
      final provider = ScriptedProvider(
        bySchema: _script(
            type: 'doppelstunden', text: 'Unterricht in Doppelstunden'),
      );
      final result = await ConstraintTranslator(provider).translate(
          nlText: 'Unterricht in Doppelstunden', catalog: catalog);
      expect(result.specs.map((s) => s.type), ['doppelstunden']);
      expect(provider.requests.length, 1, reason: 'router only');
    });

    test('startsAtFirstSlot keeps "alle Klassen außer X" as exceptions',
        () async {
      const twoClasses =
          EntityCatalog(classNames: {'K1': '10a', 'K2': '10b'});
      final provider = ScriptedProvider(
        bySchema: _script(
          type: 'startsAtFirstSlot',
          text: 'Alle Klassen beginnen in der 1. Stunde, außer der 10b',
          extractorSchema: 'target',
          extractorJson: {
            'target': '',
            'except': ['10b'],
          },
        ),
      );
      final result = await ConstraintTranslator(provider).translate(
          nlText: 'Alle Klassen beginnen in der 1. Stunde, außer der 10b',
          catalog: twoClasses);
      final spec = result.specs.single as StartsAtFirstSlotSpec;
      expect(spec.classId, isNull);
      expect(spec.exceptClassIds, {'K2'});
    });

    test('slot extractor emits 1-based Stunden; code does the −1 to slots',
        () async {
      // Regression for the model's unreliable arithmetic: the extractor copies
      // the spoken Stunde numbers verbatim ("5+6" → [5,6]); the −1 happens here.
      final provider = ScriptedProvider(
        bySchema: _script(
          type: 'forbidSlot',
          text: 'Müller nicht mittwochs 5+6',
          extractorSchema: 'slot',
          extractorJson: {
            'target': 'Müller',
            'entries': [
              {'day': 2, 'stunden': [5, 6]},
            ],
          },
        ),
      );
      final result = await ConstraintTranslator(provider)
          .translate(nlText: 'Müller nicht mittwochs 5+6', catalog: catalog);
      final spec = result.specs.single as ForbidSlotSpec;
      expect(spec.resourceId, 'T1');
      expect(spec.slots, {4, 5}, reason: '5+6 → slots 4,5 (Stunde−1)');
      expect(spec.days, {2});
    });

    test('latest extractor emits 1-based Stunde; code does the −1', () async {
      final provider = ScriptedProvider(
        bySchema: _script(
          type: 'latestSlot',
          text: 'Müller höchstens bis zur 4. Stunde',
          extractorSchema: 'latest',
          extractorJson: {'target': 'Müller', 'latestStunde': 4, 'days': []},
        ),
      );
      final result = await ConstraintTranslator(provider).translate(
          nlText: 'Müller höchstens bis zur 4. Stunde', catalog: catalog);
      final spec = result.specs.single as LatestSlotSpec;
      expect(spec.resourceId, 'T1');
      expect(spec.latestSlot, 3, reason: '4. Stunde → slot 3');
    });

    test('latest extractor with an empty target → whole-school (resourceId null)',
        () async {
      final provider = ScriptedProvider(
        bySchema: _script(
          type: 'latestSlot',
          text: 'Am Freitag keinen Unterricht ab der 7. Stunde',
          extractorSchema: 'latest',
          extractorJson: {'target': '', 'latestStunde': 6, 'days': [4]},
        ),
      );
      final result = await ConstraintTranslator(provider).translate(
          nlText: 'Am Freitag keinen Unterricht ab der 7. Stunde', catalog: catalog);
      final spec = result.specs.single as LatestSlotSpec;
      expect(spec.resourceId, isNull);
      expect(spec.latestSlot, 5, reason: '7. Stunde nicht mehr → bis zur 6. → slot 5');
      expect(spec.days, {4});
    });

    test('earliest extractor emits 1-based Stunde; code does the −1', () async {
      final provider = ScriptedProvider(
        bySchema: _script(
          type: 'earliestSlot',
          text: 'Müller frühestens ab der 3. Stunde',
          extractorSchema: 'earliest',
          extractorJson: {'target': 'Müller', 'earliestStunde': 3, 'days': []},
        ),
      );
      final result = await ConstraintTranslator(provider).translate(
          nlText: 'Müller frühestens ab der 3. Stunde', catalog: catalog);
      final spec = result.specs.single as EarliestSlotSpec;
      expect(spec.resourceId, 'T1');
      expect(spec.earliestSlot, 2, reason: '3. Stunde → slot 2');
    });

    test(
        'earliest extractor with an empty target → whole-school (resourceId null)',
        () async {
      final provider = ScriptedProvider(
        bySchema: _script(
          type: 'earliestSlot',
          text: 'Dienstags kein Unterricht vor der 3. Stunde',
          extractorSchema: 'earliest',
          extractorJson: {'target': '', 'earliestStunde': 3, 'days': [1]},
        ),
      );
      final result = await ConstraintTranslator(provider).translate(
          nlText: 'Dienstags kein Unterricht vor der 3. Stunde', catalog: catalog);
      final spec = result.specs.single as EarliestSlotSpec;
      expect(spec.resourceId, isNull);
      expect(spec.earliestSlot, 2, reason: '3. Stunde → slot 2');
      expect(spec.days, {1});
    });

    test('generic "eine Klasse" → for-all minPerDay (no class field)', () async {
      final provider = ScriptedProvider(
        bySchema: _script(
          type: 'minPerDay',
          text: 'Eine Klasse mindestens 4 Stunden pro Tag',
          extractorSchema: 'count',
          extractorJson: {'target': 'Eine Klasse', 'number': 4},
        ),
      );
      final result = await ConstraintTranslator(provider).translate(
          nlText: 'Eine Klasse mindestens 4 Stunden pro Tag', catalog: catalog);
      final spec = result.specs.single as MinPerDaySpec;
      expect(spec.min, 4);
      expect(spec.classId, isNull);
    });

    Future<BlockSpec> block(String text, Map<String, dynamic> extractorJson,
        {EntityCatalog cat = blockCatalog}) async {
      final provider = ScriptedProvider(
        bySchema: _script(
          type: 'block',
          text: text,
          extractorSchema: 'block',
          extractorJson: extractorJson,
        ),
      );
      final result =
          await ConstraintTranslator(provider).translate(nlText: text, catalog: cat);
      expect(result.hasRejections, isFalse, reason: '$text → ${result.unsupported}${result.unresolved}');
      return result.specs.single as BlockSpec;
    }

    test('block: teacher+class "am Stück" → all', () async {
      final s = await block(
        'Die Stunden von Herrn Meier in der EBT müssen direkt hintereinander sein',
        {'class': 'EBT', 'teachers': ['Herr Meier'], 'mode': 'all'},
      );
      expect(s.mode, BlockMode.all);
      expect(s.classId, 'k-ebt');
      expect(s.teacherIds, {'t-meier'});
    });

    test('block: "4 direkt nacheinander" → count 4', () async {
      final s = await block(
        'Von den Stunden von Herrn Meier in der EBT müssen 4 direkt nacheinander sein',
        {'class': 'EBT', 'teachers': ['Meier'], 'mode': 'count', 'count': 4},
      );
      expect(s.mode, BlockMode.count);
      expect(s.count, 4);
    });

    test('block: "in 4er-Blöcken" → blocks 4', () async {
      final s = await block(
        'Die Stunden von Herrn Meier in der EBT müssen in 4er Blöcken stattfinden',
        {'class': 'EBT', 'teachers': ['Meier'], 'mode': 'blocks', 'count': 4},
      );
      expect(s.mode, BlockMode.blocks);
      expect(s.count, 4);
    });

    test('block: fach+class "zusammen" → all with fach', () async {
      final s = await block(
        'Die Englisch Stunden in der EBT müssen zusammen stattfinden',
        {'class': 'EBT', 'fach': 'Englisch', 'mode': 'all'},
      );
      expect(s.fachId, 'f-eng');
      expect(s.classId, 'k-ebt');
      expect(s.teacherIds, isEmpty);
    });

    test('block: two teachers "gemeinsam" → both required', () async {
      final s = await block(
        'Die Stunden in der EBT, die Meier und Schulze gemeinsam geben, müssen direkt aneinander anschließen',
        {'class': 'EBT', 'teachers': ['Meier', 'Schulze'], 'mode': 'all'},
      );
      expect(s.teacherIds, {'t-meier', 't-schulze'});
    });

    test('block: teacher+fach, no class → classId null (group per class)', () async {
      final s = await block(
        'Die Fachtheoriestunden von Herrn Meier müssen direkt hintereinander folgen',
        {'teachers': ['Herr Meier'], 'fach': 'Fachtheorie', 'mode': 'all'},
      );
      expect(s.classId, isNull);
      expect(s.teacherIds, {'t-meier'});
      expect(s.fachId, 'f-ft');
    });

    test('block: an unknown teacher name is surfaced, never guessed', () async {
      final provider = ScriptedProvider(
        bySchema: _script(
          type: 'block',
          text: 'Die Stunden von Herrn Wagner in der EBT am Stück',
          extractorSchema: 'block',
          extractorJson: {'class': 'EBT', 'teachers': ['Wagner'], 'mode': 'all'},
        ),
      );
      final result = await ConstraintTranslator(provider).translate(
          nlText: 'Die Stunden von Herrn Wagner in der EBT am Stück',
          catalog: blockCatalog);
      expect(result.specs, isEmpty);
      expect(result.unresolved, contains('Wagner'));
    });
  });

  group('other call sites (unchanged)', () {
    test('explainInfeasibility returns the model prose', () async {
      final provider = ScriptedProvider(text: 'Es gibt keinen Plan…');
      final text = await ConstraintTranslator(provider)
          .explainInfeasibility(['Regel A', 'Regel B']);
      expect(text, 'Es gibt keinen Plan…');
      expect(provider.lastRequest!.wantsStructured, isFalse);
      expect(provider.lastRequest!.userMessage, contains('Regel A'));
    });

    test('answerQuestion sends rules + question as free text and returns prose',
        () async {
      final provider =
          ScriptedProvider(text: 'Die Sporthalle ist nur Di 3./4. frei.');
      final text = await ConstraintTranslator(provider).answerQuestion(
        rulesText: '- Raum Sporthalle: nur Di 3./4. Stunde [aktiv, hart]',
        question: 'Welche Regeln gelten für die Sporthalle?',
      );
      expect(text, 'Die Sporthalle ist nur Di 3./4. frei.');
      expect(provider.lastRequest!.wantsStructured, isFalse);
      expect(provider.lastRequest!.userMessage, contains('Sporthalle'));
      expect(provider.lastRequest!.userMessage, contains('Welche Regeln'));
    });

    test('answerQuestion streams incrementally to onDelta and returns full text',
        () async {
      final provider = ScriptedProvider(text: 'Erste Hälfte zweite');
      final deltas = <String>[];
      final text = await ConstraintTranslator(provider).answerQuestion(
        rulesText: '- Regel [aktiv, hart]',
        question: 'Was gilt?',
        onDelta: deltas.add,
      );
      expect(text, 'Erste Hälfte zweite');
      expect(deltas.length, greaterThan(1), reason: 'streamed in chunks');
      expect(deltas.last, 'Erste Hälfte zweite',
          reason: 'onDelta carries full text so far');
    });
  });
}
