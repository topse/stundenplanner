import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/planner/llm/constraint_spec.dart';
import 'package:stundenplanner/planner/plan_request.dart';
import 'package:stundenplanner/planner/solver/plan_constraints.dart';

PreplanBlueprint single(String id, String klasse, String teacher,
        {int count = 1}) =>
    PreplanBlueprint(
      id: id,
      klasseId: klasse,
      kind: BlueprintKind.single,
      count: count,
      members: [BlueprintMember(teacherId: teacher, klasseId: klasse)],
    );

PreplanBlueprint pairedBp(String id, Map<String, String> klasseToTeacher) =>
    PreplanBlueprint(
      id: id,
      klasseId: (klasseToTeacher.keys.toList()..sort()).first,
      kind: BlueprintKind.paired,
      count: 1,
      members: [
        for (final e in klasseToTeacher.entries)
          BlueprintMember(teacherId: e.value, klasseId: e.key),
      ],
    );

void main() {
  group('replace mode', () {
    test('places count units for in-scope blueprints; replaces selected stunden',
        () {
      final req = buildPlanRequest(
        allBlueprints: [single('a', 'K1', 'T1', count: 2)],
        realRaw: const {'a': 1}, // ignored in replace mode
        klassenRaum: const {'K1': null},
        allStunden: [
          Stunde(id: 's1', klasseId: 'K1', day: 1, slot: 1, teacherId: 'T1'),
          Stunde(id: 's2', klasseId: 'K9', day: 1, slot: 1, teacherId: 'T2'),
        ],
        selectedKlasseIds: {'K1'},
        mode: GenerateMode.replace,
        numDays: 5,
        numSlots: 8,
      );
      expect(req.input.units.length, 2, reason: 'full count, not the gap');
      // K1's existing stunde is replaced; K9's is an obstacle.
      expect(req.replacing.map((s) => s.id), ['s1']);
      expect(req.input.obstacles.map((o) => o.klasseId), ['K9']);
    });
  });

  test('paired blueprint with a partially-selected class is skipped', () {
    final req = buildPlanRequest(
      allBlueprints: [pairedBp('p', {'K1': 'T1', 'K2': 'T2'})],
      realRaw: const {},
      klassenRaum: const {'K1': null, 'K2': null},
      allStunden: const [],
      selectedKlasseIds: {'K1'}, // K2 not selected
      mode: GenerateMode.replace,
      numDays: 5,
      numSlots: 8,
    );
    expect(req.isEmpty, isTrue, reason: 'cannot place without touching K2');
  });

  test('paired blueprint with both classes selected is placed', () {
    final req = buildPlanRequest(
      allBlueprints: [pairedBp('p', {'K1': 'T1', 'K2': 'T2'})],
      realRaw: const {},
      klassenRaum: const {'K1': null, 'K2': null},
      allStunden: const [],
      selectedKlasseIds: {'K1', 'K2'},
      mode: GenerateMode.replace,
      numDays: 5,
      numSlots: 8,
    );
    expect(req.input.units.length, 1);
    expect(req.input.units.single.klasseIds, {'K1', 'K2'});
  });

  test('unselected blueprint never contributes units', () {
    final req = buildPlanRequest(
      allBlueprints: [single('a', 'K9', 'T1')],
      realRaw: const {},
      klassenRaum: const {'K9': null},
      allStunden: const [],
      selectedKlasseIds: {'K1'},
      mode: GenerateMode.replace,
      numDays: 5,
      numSlots: 8,
    );
    expect(req.isEmpty, isTrue);
  });

  group('constraint specs are compiled and threaded into the solver', () {
    test('a unary spec (forbidSlot) compiles into input.constraints', () {
      final req = buildPlanRequest(
        allBlueprints: [single('a', 'K1', 'T1')],
        realRaw: const {},
        klassenRaum: const {'K1': null},
        allStunden: const [],
        selectedKlasseIds: {'K1'},
        mode: GenerateMode.replace,
        numDays: 5,
        numSlots: 8,
        constraintSpecs: const [
          ForbidSlotSpec(resourceId: 'T1', slots: {0, 1}),
        ],
        catalog: const EntityCatalog(teacherNames: {'T1': 'Mü'}),
      );
      expect(req.input.constraints, hasLength(1));
      expect(req.input.constraints.single, isA<ForbidSlot>());
      // The catalog supplies the German label for the confirmation/infeasibility UI.
      expect(req.input.constraints.single.label, contains('Mü'));
    });

    test('consecutive spec binds to the blueprint\'s minted unit ids', () {
      final req = buildPlanRequest(
        allBlueprints: [single('a', 'K1', 'T1', count: 3)],
        realRaw: const {},
        klassenRaum: const {'K1': null},
        allStunden: const [],
        selectedKlasseIds: {'K1'},
        mode: GenerateMode.replace,
        numDays: 5,
        numSlots: 8,
        constraintSpecs: const [ConsecutiveSpec(blueprintId: 'a', count: 2)],
      );
      final c = req.input.constraints.single as Consecutive;
      // Mirrors the adapter's "<id>#<i>" minting for the first `count` units.
      expect(c.unitIds, ['a#0', 'a#1']);
    });

    test('consecutive spec is dropped when too few units remain (gap)', () {
      final req = buildPlanRequest(
        allBlueprints: [single('a', 'K1', 'T1', count: 3)],
        realRaw: const {'a': 2}, // only 1 occurrence left to place
        klassenRaum: const {'K1': null},
        allStunden: const [],
        selectedKlasseIds: {'K1'},
        mode: GenerateMode.adjust,
        numDays: 5,
        numSlots: 8,
        constraintSpecs: const [ConsecutiveSpec(blueprintId: 'a', count: 2)],
      );
      expect(req.input.constraints, isEmpty,
          reason: 'cannot place 2 back-to-back when only 1 unit remains');
    });
  });
}
