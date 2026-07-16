import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/planner/llm/constraint_spec.dart';
import 'package:stundenplanner/planner/llm/constraint_translator.dart';
import 'package:stundenplanner/planner/llm/edit_spec.dart';
import 'package:stundenplanner/planner/llm/llm_provider.dart';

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
    if (result.text != null) yield result.text!;
  }

  @override
  void close() {}
}

const catalog = EntityCatalog(
  teacherNames: {'T1': 'Müller'},
  classNames: {'K1': '10a'},
);

void main() {
  group('parseEditSpecs', () {
    test('each verb parses to its spec type', () {
      final r = parseEditSpecs([
        {'type': 'move', 'class': 'K1', 'fromDay': 0, 'fromSlot': 0, 'toDay': 1, 'toSlot': 2},
        {'type': 'swap', 'class': 'K1', 'fromDay': 0, 'fromSlot': 0, 'toDay': 0, 'toSlot': 3},
        {'type': 'delete', 'class': 'K1', 'fromDay': 4, 'fromSlot': 5},
        {'type': 'add', 'class': 'K1', 'teacher': 'T1', 'toDay': 0, 'toSlot': 0},
      ], catalog);
      expect(r.unsupported, isEmpty);
      expect(r.unresolved, isEmpty);
      expect(r.edits.map((e) => e.type), ['move', 'swap', 'delete', 'add']);
      expect((r.edits[2] as DeleteSpec).slot, 5);
      expect((r.edits[3] as AddSpec).teacherId, 'T1');
    });

    test('unknown class → unresolved; unknown teacher on add → unresolved', () {
      final r = parseEditSpecs([
        {'type': 'move', 'class': 'K9', 'fromDay': 0, 'fromSlot': 0, 'toDay': 0, 'toSlot': 1},
        {'type': 'add', 'class': 'K1', 'teacher': 'T9', 'toDay': 0, 'toSlot': 0},
      ], catalog);
      expect(r.edits, isEmpty);
      expect(r.unresolved, hasLength(2));
    });

    test('class/teacher display names resolve to ids (name→id fallback)', () {
      final r = parseEditSpecs([
        {'type': 'delete', 'class': '10a', 'fromDay': 0, 'fromSlot': 0},
        {'type': 'add', 'class': '10a', 'teacher': 'Müller', 'toDay': 0, 'toSlot': 0},
      ], catalog);
      expect(r.unresolved, isEmpty);
      expect((r.edits[0] as DeleteSpec).classId, 'K1');
      expect((r.edits[1] as AddSpec).teacherId, 'T1');
    });

    test('malformed / unknown verb → unsupported', () {
      final r = parseEditSpecs([
        {'type': 'move', 'class': 'K1', 'fromDay': 0}, // missing coords
        {'type': 'teleport', 'class': 'K1'},
        'nope',
      ], catalog);
      expect(r.edits, isEmpty);
      expect(r.unsupported, hasLength(3));
    });

    test('toJson round-trips through the parser', () {
      const specs = [
        MoveSpec(classId: 'K1', fromDay: 0, fromSlot: 1, toDay: 2, toSlot: 3),
        DeleteSpec(classId: 'K1', day: 3, slot: 2),
        AddSpec(classId: 'K1', teacherId: 'T1', day: 1, slot: 1, fachId: 'F1'),
      ];
      final r = parseEditSpecs([for (final s in specs) s.toJson()], catalog);
      expect(r.edits.map((e) => e.type), ['move', 'delete', 'add']);
      expect((r.edits[2] as AddSpec).fachId, 'F1');
    });

    test('grid range checks reject out-of-range coordinates', () {
      const grid = EntityCatalog(
        teacherNames: {'T1': 'Müller'},
        classNames: {'K1': '10a'},
        numDays: 5,
        slotsPerDay: 10,
      );
      final ok = parseEditSpecs([
        {'type': 'move', 'class': 'K1', 'fromDay': 4, 'fromSlot': 9, 'toDay': 0, 'toSlot': 0},
      ], grid);
      expect(ok.unsupported, isEmpty);
      expect(ok.edits, hasLength(1));

      final r = parseEditSpecs([
        {'type': 'move', 'class': 'K1', 'fromDay': 5, 'fromSlot': 0, 'toDay': 0, 'toSlot': 0},
        {'type': 'delete', 'class': 'K1', 'fromDay': 0, 'fromSlot': 10},
        {'type': 'add', 'class': 'K1', 'teacher': 'T1', 'toDay': 6, 'toSlot': 0},
      ], grid);
      expect(r.edits, isEmpty);
      expect(r.unsupported, hasLength(3));
      expect(r.unsupported.first, contains('Zeitraster'));
    });

    test('schema is flat (no oneOf) with a verb enum', () {
      final schema = editVocabularyJsonSchema();
      final items = (schema['properties'] as Map)['edits']['items'] as Map;
      expect(items.containsKey('oneOf'), isFalse);
      final typeEnum = (items['properties'] as Map)['type']['enum'] as List;
      expect(typeEnum.toSet(), EditSpec.allTypes.toSet());
    });
  });

  group('translateEdits (trust boundary)', () {
    test('sends edit schema (non-strict) + catalog, parses edits', () async {
      final provider = _FakeProvider(const LlmResult.structured({
        'edits': [
          {'type': 'delete', 'class': 'K1', 'fromDay': 0, 'fromSlot': 0},
        ],
      }));
      final r = await ConstraintTranslator(provider)
          .translateEdits(nlText: 'lösche', catalog: catalog);
      expect(provider.lastRequest!.wantsStructured, isTrue);
      expect(provider.lastRequest!.schemaStrict, isFalse);
      expect(provider.lastRequest!.userMessage, contains('K1 = 10a'));
      expect(r.edits.single, isA<DeleteSpec>());
    });

    test('an unknown-class edit is rejected, not solved', () async {
      final provider = _FakeProvider(const LlmResult.structured({
        'edits': [
          {'type': 'move', 'class': 'K9', 'fromDay': 0, 'fromSlot': 0, 'toDay': 0, 'toSlot': 1},
        ],
        'unsupported': ['„tausche alle" zu unspezifisch'],
      }));
      final r = await ConstraintTranslator(provider)
          .translateEdits(nlText: 'x', catalog: catalog);
      expect(r.edits, isEmpty);
      expect(r.unresolved.any((s) => s.contains('K9')), isTrue);
      expect(r.unsupported, contains('„tausche alle" zu unspezifisch'));
    });
  });
}
