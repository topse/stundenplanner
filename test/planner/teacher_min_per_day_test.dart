import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/planner/llm/constraint_compiler.dart';
import 'package:stundenplanner/planner/llm/constraint_spec.dart';
import 'package:stundenplanner/planner/plan_generation_service.dart';
import 'package:stundenplanner/planner/solver/plan_constraints.dart';
import 'package:stundenplanner/planner/solver/soft_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';
import 'package:stundenplanner/planner/solver/timetable_solver.dart';

PlacementUnit single(String id, String klasse, String teacher) =>
    PlacementUnit(id: id, members: [
      UnitMember(klasseId: klasse, teacherId: teacher),
    ]);

Map<String, SlotCoord>? solve(SolverInput input) {
  final r = TimetableSolver().solve(input);
  return r.feasible ? r.placements : null;
}

/// The rule's complete-plan penalty, computed directly from the placements:
/// per teacher, sum over unit-used days of `max(0, min − (units + base))`.
int directPenalty(
  Map<String, SlotCoord> placements,
  Map<String, PlacementUnit> unitsById,
  int min,
  Map<String, Map<int, int>> base,
) {
  final byTeacherDay = <String, Map<int, int>>{};
  placements.forEach((id, coord) {
    for (final t in unitsById[id]!.teacherIds) {
      final byDay = byTeacherDay[t] ??= {};
      byDay[coord.day] = (byDay[coord.day] ?? 0) + 1;
    }
  });
  var penalty = 0;
  byTeacherDay.forEach((t, days) {
    days.forEach((day, n) {
      final total = n + (base[t]?[day] ?? 0);
      if (total < min) penalty += min - total;
    });
  });
  return penalty;
}

void main() {
  group('TeacherMinPerDay (hard)', () {
    test('forces a teacher to bundle instead of leaving a thin day', () {
      // 4 lessons for T1 (distinct classes), min 2/day on a 2×4 grid: every
      // used day must hold ≥2 — a 3+1 split is rejected.
      final input = SolverInput(
        numDays: 2,
        numSlots: 4,
        units: [
          single('a', 'K1', 'T1'),
          single('b', 'K2', 'T1'),
          single('c', 'K3', 'T1'),
          single('d', 'K4', 'T1'),
        ],
        constraints: const [TeacherMinPerDay(min: 2, label: 'x')],
      );
      final placed = solve(input)!;
      final perDay = <int, int>{};
      for (final c in placed.values) {
        perDay[c.day] = (perDay[c.day] ?? 0) + 1;
      }
      for (final n in perDay.values) {
        expect(n, greaterThanOrEqualTo(2));
      }
    });

    test('a teacher with fewer lessons than the minimum is infeasible', () {
      final input = SolverInput(
        numDays: 5,
        numSlots: 8,
        units: [single('a', 'K1', 'T1')],
        constraints: const [TeacherMinPerDay(min: 2, label: 'x')],
      );
      expect(solve(input), isNull);
    });

    test('base counts from other classes fill the minimum', () {
      // T1 has 1 plannable lesson but already teaches 1 obstacle lesson on
      // day 0 — placing the unit there reaches the minimum; day 1 would not.
      final input = SolverInput(
        numDays: 2,
        numSlots: 4,
        units: [single('a', 'K1', 'T1')],
        constraints: const [
          TeacherMinPerDay(
            min: 2,
            baseCounts: {
              'T1': {0: 1},
            },
            label: 'x',
          ),
        ],
      );
      expect(solve(input)!['a']!.day, 0);
    });

    test('scoped rule ignores other teachers', () {
      final input = SolverInput(
        numDays: 5,
        numSlots: 8,
        units: [single('a', 'K1', 'T2')],
        constraints: const [
          TeacherMinPerDay(teacherId: 'T1', min: 4, label: 'x'),
        ],
      );
      expect(solve(input), isNotNull);
    });
  });

  group('SoftTeacherMinPerDay', () {
    test('optimiser bundles a teacher onto one day (penalty 0)', () {
      const soft = SoftTeacherMinPerDay(min: 2, label: 'weich');
      final units = [single('a', 'K1', 'T1'), single('b', 'K2', 'T1')];
      final input = SolverInput(
        numDays: 2,
        numSlots: 4,
        units: units,
        softConstraints: const [soft],
      );
      final placed = solve(input)!;
      expect(placed['a']!.day, placed['b']!.day);
      final unitsById = {for (final u in units) u.id: u};
      expect(
        TimetableSolver.perConstraintCost(placed, const [soft], unitsById),
        {'weich': 0},
      );
    });

    test('accumulated marginals equal the exact penalty at completion', () {
      const base = {
        'T1': {0: 1},
      };
      const soft =
          SoftTeacherMinPerDay(min: 3, baseCounts: base, label: 'weich');
      final units = [
        single('a', 'K1', 'T1'),
        single('b', 'K2', 'T1'),
        single('c', 'K3', 'T1'),
        single('d', 'K1', 'T2'),
      ];
      final unitsById = {for (final u in units) u.id: u};
      // A deliberately bad spread: T1 on three different days, T2 alone.
      final placements = {
        'a': const SlotCoord(0, 0),
        'b': const SlotCoord(1, 0),
        'c': const SlotCoord(2, 0),
        'd': const SlotCoord(0, 1),
      };
      final replayed = TimetableSolver.perConstraintCost(
          placements, const [soft], unitsById)['weich'];
      expect(
        replayed,
        directPenalty(placements, unitsById, 3, base),
      );
      // T1: day0 = 1+1 base → deficit 1; day1/day2 = 1 → deficit 2 each.
      // T2: day0 = 1 → deficit 2.
      expect(replayed, 1 + 2 + 2 + 2);
    });

    test('marginals are non-negative along any placement order', () {
      const soft = SoftTeacherMinPerDay(min: 4, label: 'weich');
      final units = [
        for (var i = 0; i < 5; i++) single('u$i', 'K$i', 'T1'),
      ];
      final unitsById = {for (final u in units) u.id: u};
      final coords = [
        const SlotCoord(0, 0),
        const SlotCoord(1, 0),
        const SlotCoord(0, 1),
        const SlotCoord(2, 0),
        const SlotCoord(0, 2),
      ];
      final assignment = <String, SlotCoord>{};
      for (var i = 0; i < units.length; i++) {
        final cost =
            soft.costFor(units[i], coords[i], assignment, unitsById);
        expect(cost, greaterThanOrEqualTo(0));
        assignment[units[i].id] = coords[i];
      }
    });

    test('floor and ceiling bracket the exact penalty', () {
      const soft = SoftTeacherMinPerDay(min: 4, label: 'weich');
      final units = [
        single('a', 'K1', 'T1'),
        single('b', 'K2', 'T1'),
      ];
      final unitsById = {for (final u in units) u.id: u};
      // T = 2, min = 4 → best case bundles both on one day: deficit 2.
      expect(soft.lowerBound(5, 8, unitsById), 2);
      // Worst case: each alone on its own day → 2 × (4−1) = 6.
      expect(soft.upperBound(5, 8, unitsById), 6);
      final bundled = {
        'a': const SlotCoord(0, 0),
        'b': const SlotCoord(0, 1),
      };
      expect(
        TimetableSolver.perConstraintCost(
            bundled, const [soft], unitsById)['weich'],
        2,
      );
    });
  });

  group('teacherMinPerDayInfeasibility (preflight)', () {
    test('flags a teacher with too few lessons for the hard minimum', () {
      final input = SolverInput(
        numDays: 5,
        numSlots: 8,
        units: [single('a', 'K1', 'T1'), single('b', 'K2', 'T1')],
        constraints: const [
          TeacherMinPerDay(min: 4, label: 'Lehrer-Minimum'),
        ],
      );
      final diagnosis = capacityInfeasibility(input, const EntityCatalog());
      expect(diagnosis, isNotNull);
      expect(diagnosis!.ruleLabels, ['Lehrer-Minimum']);
      expect(diagnosis.reason, contains('T1'));
    });

    test('base lessons on one day make the same instance reachable', () {
      final input = SolverInput(
        numDays: 5,
        numSlots: 8,
        units: [single('a', 'K1', 'T1'), single('b', 'K2', 'T1')],
        obstacles: const [
          FixedAssignment(
              klasseId: 'KX', teacherId: 'T1', coord: SlotCoord(0, 5)),
          FixedAssignment(
              klasseId: 'KX', teacherId: 'T1', coord: SlotCoord(0, 6)),
        ],
        constraints: const [
          TeacherMinPerDay(
            min: 4,
            baseCounts: {
              'T1': {0: 2},
            },
            label: 'Lehrer-Minimum',
          ),
        ],
      );
      expect(capacityInfeasibility(input, const EntityCatalog()), isNull);
    });

    test('a reachable minimum is not flagged', () {
      final input = SolverInput(
        numDays: 5,
        numSlots: 8,
        units: [for (var i = 0; i < 8; i++) single('u$i', 'K$i', 'T1')],
        constraints: const [TeacherMinPerDay(min: 4, label: 'x')],
      );
      expect(capacityInfeasibility(input, const EntityCatalog()), isNull);
    });

    test('diffusion: enough lessons but pinned days make it unreachable', () {
      // T1 has 5 plannable lessons but only 4 slots per day: no single day
      // can hold them all, and two days would need 8 — 5 is stuck between.
      final input = SolverInput(
        numDays: 5,
        numSlots: 4,
        units: [for (var i = 0; i < 5; i++) single('u$i', 'K$i', 'T1')],
        constraints: const [TeacherMinPerDay(min: 4, label: 'x')],
      );
      final diagnosis = capacityInfeasibility(input, const EntityCatalog());
      expect(diagnosis, isNotNull);
      expect(diagnosis!.ruleLabels, ['x']);
    });
  });

  group('TeacherMinPerDaySpec', () {
    test('round-trips through JSON and is hard/soft toggleable', () {
      const spec = TeacherMinPerDaySpec(min: 4, soft: true);
      final back = constraintSpecFromJson(spec.toJson());
      expect(back, isA<TeacherMinPerDaySpec>());
      expect((back! as TeacherMinPerDaySpec).min, 4);
      expect(back.soft, isTrue);
      expect(constraintTypeSupportsSoft(spec.type), isTrue);
      // Deliberately app-level: never offered to the LLM.
      expect(ConstraintSpec.allTypes, isNot(contains(spec.type)));
    });

    test('compiles to the hard/soft twin with the obstacle base counts', () {
      const base = {
        'T1': {2: 3},
      };
      final hard = compileConstraintSpecs(
        const [TeacherMinPerDaySpec(min: 4)],
        unitIdsByBlueprint: const {},
        catalog: const EntityCatalog(),
        teacherObstacleDayCounts: base,
      );
      expect(hard.hard, hasLength(1));
      expect(hard.soft, isEmpty);
      expect((hard.hard.single as TeacherMinPerDay).baseCounts, base);

      final soft = compileConstraintSpecs(
        const [TeacherMinPerDaySpec(min: 4, soft: true)],
        unitIdsByBlueprint: const {},
        catalog: const EntityCatalog(),
        teacherObstacleDayCounts: base,
      );
      expect(soft.hard, isEmpty);
      expect(soft.soft, hasLength(1));
      expect((soft.soft.single as SoftTeacherMinPerDay).baseCounts, base);
    });
  });
}
