import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/planner/llm/constraint_spec.dart';
import 'package:stundenplanner/planner/plan_request.dart';
import 'package:stundenplanner/planner/solver/plan_constraints.dart';
import 'package:stundenplanner/planner/solver/soft_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';

/// Pure scoping tests for the "Fixierte Stunden" rule ([FixedStundenSpec])
/// in [buildPlanRequest] — replace mode plans around locked stunden: they
/// leave `replacing`, become their own pinned/kept placement units, and
/// shrink each blueprint's fresh count by its already-fixed matches.
void main() {
  PreplanBlueprint single(String id, String klasse, String teacher,
          {int count = 1}) =>
      PreplanBlueprint(
        id: id,
        klasseId: klasse,
        kind: BlueprintKind.single,
        count: count,
        members: [BlueprintMember(teacherId: teacher, klasseId: klasse)],
      );

  Stunde stunde(String id, String klasse, String teacher,
          {int day = 1, int slot = 1, bool fixed = false, String? group}) =>
      Stunde(
        id: id,
        klasseId: klasse,
        day: day,
        slot: slot,
        teacherId: teacher,
        fixed: fixed,
        couplingGroupId: group,
      );

  group('replace mode with the hard fixedStunden rule', () {
    PlanRequest build() => buildPlanRequest(
          allBlueprints: [single('a', 'K1', 'T1', count: 2)],
          realRaw: const {},
          // s1 (fixed) matches blueprint `a` — one fewer fresh occurrence.
          fixedRealRaw: const {'a': 1},
          klassenRaum: const {'K1': null, 'K9': null},
          allStunden: [
            stunde('s1', 'K1', 'T1', fixed: true),
            stunde('s2', 'K1', 'T2', slot: 2),
            stunde('s9', 'K9', 'T3'),
          ],
          selectedKlasseIds: {'K1'},
          mode: GenerateMode.replace,
          numDays: 5,
          numSlots: 8,
          constraintSpecs: const [FixedStundenSpec()],
        );

    test('fixed stunde leaves replacing; non-fixed is still replaced', () {
      final req = build();
      expect(req.replacing.map((s) => s.id), ['s2']);
    });

    test('fixed stunde becomes a pinned unit at its (0-based) coord', () {
      final req = build();
      // 1 fresh blueprint unit (2 − 1 fixed match) + 1 fixed placement unit.
      expect(req.input.units, hasLength(2));
      expect(req.newUnitCount, 1);
      expect(req.isEmpty, isFalse);
      final pins = req.input.constraints.whereType<PinSlot>().toList();
      expect(pins, hasLength(1));
      expect(pins.single.coord, const SlotCoord(0, 0));
      expect(pins.single.label, 'Fixierte Stunden bleiben unverändert');
      expect(req.fixedPlacedById, hasLength(1));
      expect(req.fixedPlacedById.values.single.stunden.single.id, 's1');
    });

    test('unselected classes stay plain obstacles', () {
      final req = build();
      expect(req.input.obstacles.map((o) => o.klasseId), ['K9']);
    });
  });

  test('weich rule keeps (not pins) the fixed unit, heavily weighted', () {
    final req = buildPlanRequest(
      allBlueprints: [single('a', 'K1', 'T2')],
      realRaw: const {},
      fixedRealRaw: const {},
      klassenRaum: const {'K1': null},
      allStunden: [stunde('s1', 'K1', 'T1', fixed: true)],
      selectedKlasseIds: {'K1'},
      mode: GenerateMode.replace,
      numDays: 5,
      numSlots: 8,
      constraintSpecs: const [FixedStundenSpec(soft: true)],
    );
    expect(req.replacing, isEmpty);
    expect(req.input.constraints.whereType<PinSlot>(), isEmpty);
    final keeps = req.input.softConstraints.whereType<KeepAtSlot>().toList();
    expect(keeps, hasLength(1));
    expect(keeps.single.weight, kFixedSoftKeepWeight);
    expect(req.fixedPlacedById, hasLength(1),
        reason: 'weich moves must map back onto the existing doc');
  });

  test('without the rule, fixed stunden are replaced like any other', () {
    final req = buildPlanRequest(
      allBlueprints: [single('a', 'K1', 'T1', count: 2)],
      realRaw: const {},
      fixedRealRaw: const {'a': 1}, // must be ignored without the rule
      klassenRaum: const {'K1': null},
      allStunden: [stunde('s1', 'K1', 'T1', fixed: true)],
      selectedKlasseIds: {'K1'},
      mode: GenerateMode.replace,
      numDays: 5,
      numSlots: 8,
    );
    expect(req.replacing.map((s) => s.id), ['s1']);
    expect(req.input.units, hasLength(2), reason: 'full count, no decrement');
    expect(req.input.constraints.whereType<PinSlot>(), isEmpty);
    expect(req.fixedPlacedById, isEmpty);
  });

  test('everything fixed and covered → nothing to plan (fixed units are not work)',
      () {
    final req = buildPlanRequest(
      allBlueprints: [single('a', 'K1', 'T1')],
      realRaw: const {},
      fixedRealRaw: const {'a': 1},
      klassenRaum: const {'K1': null},
      allStunden: [stunde('s1', 'K1', 'T1', fixed: true)],
      selectedKlasseIds: {'K1'},
      mode: GenerateMode.replace,
      numDays: 5,
      numSlots: 8,
      constraintSpecs: const [FixedStundenSpec()],
    );
    expect(req.newUnitCount, 0);
    expect(req.isEmpty, isTrue);
  });

  test('fixed coupling group crossing the selection stays an obstacle', () {
    final req = buildPlanRequest(
      allBlueprints: [single('a', 'K1', 'T3')],
      realRaw: const {},
      fixedRealRaw: const {},
      klassenRaum: const {'K1': null, 'K9': null},
      allStunden: [
        stunde('s1', 'K1', 'T1', fixed: true, group: 'g'),
        stunde('s9', 'K9', 'T2', group: 'g'),
      ],
      selectedKlasseIds: {'K1'},
      mode: GenerateMode.replace,
      numDays: 5,
      numSlots: 8,
      constraintSpecs: const [FixedStundenSpec()],
    );
    // Replanning s1 would touch unselected K9 (same-slot coupling invariant),
    // so it stays put as an obstacle — but is never deleted.
    expect(req.replacing, isEmpty);
    expect(req.fixedPlacedById, isEmpty);
    expect(req.input.obstacles.map((o) => o.klasseId).toSet(), {'K1', 'K9'});
  });

  test('partially-flagged coupling group inside the selection locks whole', () {
    final req = buildPlanRequest(
      allBlueprints: [single('a', 'K1', 'T3')],
      realRaw: const {},
      fixedRealRaw: const {},
      klassenRaum: const {'K1': null, 'K2': null},
      allStunden: [
        stunde('s1', 'K1', 'T1', fixed: true, group: 'g'),
        stunde('s2', 'K2', 'T2', group: 'g'), // flag missing, same group
      ],
      selectedKlasseIds: {'K1', 'K2'},
      mode: GenerateMode.replace,
      numDays: 5,
      numSlots: 8,
      constraintSpecs: const [FixedStundenSpec()],
    );
    // Any-fixed counts as all-fixed: deleting only s2 would orphan the group.
    expect(req.replacing, isEmpty);
    final unit = req.fixedPlacedById.values.single;
    expect(unit.stunden.map((s) => s.id).toSet(), {'s1', 's2'});
    expect(req.input.constraints.whereType<PinSlot>(), hasLength(1));
  });

  test('adjust mode does not apply the rule (respectFixed is replace-only)', () {
    final req = buildPlanRequest(
      allBlueprints: [single('a', 'K1', 'T1', count: 2)],
      realRaw: const {'a': 1},
      fixedRealRaw: const {'a': 1},
      klassenRaum: const {'K1': null},
      allStunden: [stunde('s1', 'K1', 'T1', fixed: true)],
      selectedKlasseIds: {'K1'},
      mode: GenerateMode.adjust,
      numDays: 5,
      numSlots: 8,
      constraintSpecs: const [FixedStundenSpec()],
    );
    expect(req.replacing, isEmpty);
    expect(req.input.units, hasLength(1), reason: 'gap of 1 via realRaw');
    expect(req.input.constraints.whereType<PinSlot>(), isEmpty);
    expect(req.fixedPlacedById, isEmpty);
  });

  test('fixedStunden spec round-trips through json and toggles soft', () {
    const hard = FixedStundenSpec();
    final parsedHard = constraintSpecFromJson(hard.toJson());
    expect(parsedHard, isA<FixedStundenSpec>());
    expect(parsedHard!.soft, isFalse);

    const soft = FixedStundenSpec(soft: true, weight: 2);
    final parsedSoft =
        constraintSpecFromJson(soft.toJson()) as FixedStundenSpec;
    expect(parsedSoft.soft, isTrue);
    expect(parsedSoft.weight, 2);

    expect(constraintTypeSupportsSoft(ConstraintSpec.fixedStunden), isTrue);
    expect(ConstraintSpec.allTypes, isNot(contains('fixedStunden')),
        reason: 'never part of the LLM vocabulary');
  });
}
