// Guards the "Besser-geht-nicht" optimality certificate (THEMENSPEICHER
// "876 shown as deviation is strange"): sound per-constraint floors
// ([SoftConstraint.lowerBound] / [softObjectiveLowerBound]), the solver's
// exhaustion proof ([TimetableSolver.onProvenOptimal]), and the
// [SolutionPool]'s provenOptimal flagging. The labels built on top may only
// ever claim optimality when one of these certificates holds.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/models/stunde.dart';
import 'package:stundenplanner/planner/plan_generation_service.dart';
import 'package:stundenplanner/planner/solver/soft_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';
import 'package:stundenplanner/planner/solver/timetable_solver.dart';

PlacementUnit _unit(String id, String klasse, String teacher) => PlacementUnit(
      id: id,
      members: [UnitMember(klasseId: klasse, teacherId: teacher)],
    );

Map<String, PlacementUnit> _byId(List<PlacementUnit> units) =>
    {for (final u in units) u.id: u};

void main() {
  group('soft-constraint floors', () {
    test('SpreadAcrossDays: even-split triangular minimum, scaled by weight',
        () {
      final units = _byId([for (var i = 0; i < 6; i++) _unit('u$i', 'K1', 'T$i')]);
      // 6 lessons over 5 days → one day carries 2 (cost 1), four carry 1 → 1.
      const spread = SpreadAcrossDays(label: 'verteilt', weight: 1);
      expect(spread.lowerBound(5, 8, units), 1);
      const weighted = SpreadAcrossDays(label: 'verteilt', weight: 3);
      expect(weighted.lowerBound(5, 8, units), 3);
      // 10 lessons over 5 days → 2 per day → 5 × (0+1) = 5.
      final ten = _byId([for (var i = 0; i < 10; i++) _unit('u$i', 'K1', 'T$i')]);
      expect(spread.lowerBound(5, 8, ten), 5);
    });

    test('PreferEarlySlots: per-conflict-group packing floor', () {
      // 10 lessons of ONE class over 5 days: at best 2 per day in slots 0+1 →
      // 5 × (0+1) = 5. Lessons of different classes can share slots, so two
      // classes of 4 over 2 days floor independently: 2 × (2 × (0+1)) = 4.
      const early = PreferEarlySlots(label: 'früh', weight: 1);
      final oneClass =
          _byId([for (var i = 0; i < 10; i++) _unit('u$i', 'K1', 'T$i')]);
      expect(early.lowerBound(5, 8, oneClass), 5);
      final twoClasses = _byId([
        for (var i = 0; i < 4; i++) _unit('a$i', 'K1', 'T$i'),
        for (var i = 0; i < 4; i++) _unit('b$i', 'K2', 'U$i'),
      ]);
      expect(early.lowerBound(2, 8, twoClasses), 4);
    });

    test('softObjectiveLowerBound sums the floors; solver reaches it', () {
      // The roomy 6-unit spread instance: floor 1 — and the exact optimise
      // really finds a cost-1 plan, so the certificate is attainable.
      final input = SolverInput(
        numDays: 5,
        numSlots: 8,
        units: [for (var i = 0; i < 6; i++) _unit('u$i', 'K1', 'T$i')],
        softConstraints: [const SpreadAcrossDays(label: 'verteilt', weight: 1)],
      );
      expect(softObjectiveLowerBound(input), 1);
      var lastCost = -1;
      final result =
          TimetableSolver(onIncumbent: (c, _) => lastCost = c).solve(input);
      expect(result.feasible, isTrue);
      expect(lastCost, 1, reason: 'the floor is tight here — optimum reaches it');
    });
  });

  group('exhaustion proof (onProvenOptimal)', () {
    // 3 lessons of one class on a 2×2 grid: tiny tree, no plateau → the
    // optimise pass exhausts and proves its best (cost 1: two lessons in
    // slots 0+1 on one day, one in slot 0 on the other).
    SolverInput tiny() => SolverInput(
          numDays: 2,
          numSlots: 2,
          units: [for (var i = 0; i < 3; i++) _unit('u$i', 'K1', 'T$i')],
          softConstraints: [const PreferEarlySlots(label: 'früh', weight: 1)],
        );

    test('fires with the proven cost on a single solve', () {
      final proven = <int>[];
      final result = TimetableSolver(
        seed: 1,
        onProvenOptimal: proven.add,
      ).solve(tiny());
      expect(result.feasible, isTrue);
      expect(proven, [1]);
    });

    test('fires once per multi-solution run despite repeated rounds', () {
      final proven = <int>[];
      TimetableSolver(
        seed: 1,
        multiSolution: true,
        onProvenOptimal: proven.add,
      ).solve(tiny());
      expect(proven, [1], reason: 'later exhausted rounds re-prove the same '
          'optimum and must not re-fire');
    });

    test('does not fire when the plateau cuts the optimise off', () {
      // A roomier instance with a 1-step plateau: the pass is abandoned almost
      // immediately after the seed — an abandonment is never a proof.
      final proven = <int>[];
      TimetableSolver(
        seed: 1,
        optimizePlateauSteps: 1,
        onProvenOptimal: proven.add,
      ).solve(SolverInput(
        numDays: 5,
        numSlots: 8,
        units: [for (var i = 0; i < 6; i++) _unit('u$i', 'K1', 'T$i')],
        softConstraints: [const SpreadAcrossDays(label: 'verteilt', weight: 1)],
      ));
      expect(proven, isEmpty);
    });
  });

  group('SolutionPool provenOptimal flags', () {
    Map<String, SlotCoord> placement(int k) => {'u': SlotCoord(0, k)};

    test('a plan reaching provenOptimalAt is flagged on arrival', () {
      final pool = SolutionPool((_) => <Stunde>[],
          provenOptimalAt: 876, floors: const {'verteilt': 876});
      final worse = pool.offer(900, placement(0))!;
      expect(worse.single.provenOptimal, isFalse);
      final vs = pool.offer(876, placement(1))!;
      expect(vs.last.provenOptimal, isTrue,
          reason: 'appended in arrival order, flagged from the floor');
      expect(vs.last.floorByConstraint, {'verteilt': 876});
    });

    test('noteProvenOptimal upgrades kept variants and reports the change',
        () {
      final pool = SolutionPool((_) => <Stunde>[]);
      pool.offer(900, placement(0));
      pool.offer(876, placement(1));
      expect(pool.variants.last.provenOptimal, isFalse);
      final updated = pool.noteProvenOptimal(876);
      expect(updated, isNotNull);
      expect(updated!.last.provenOptimal, isTrue);
      expect(updated.last.planned, same(pool.variants.last.planned),
          reason: 'the planned list identity survives the re-wrap (the '
              'preview controller tracks picks by it)');
      expect(updated.first.provenOptimal, isFalse,
          reason: 'the cost-900 plan is not at the proven optimum');
      expect(pool.noteProvenOptimal(876), isNull,
          reason: 'nothing left to upgrade → no churn');
      // Plans arriving after the proof are flagged directly.
      final later = pool.offer(876, placement(2))!;
      expect(later[2].provenOptimal, isTrue);
    });
  });
}
