// Guards the 0–10 solution score (THEMENSPEICHER "876 is not easy to
// understand"): the [solutionScore] normalisation between a goal's provable
// floor (10) and worst-case ceiling (0), the per-constraint
// [SoftConstraint.upperBound] ceilings, and the [SolutionPool] stamping
// score + ceiling maps onto every kept variant. Scores are static — they
// depend only on the plan and the instance bounds, never on other solutions.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/models/stunde.dart';
import 'package:stundenplanner/planner/plan_generation_service.dart';
import 'package:stundenplanner/planner/solver/soft_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';

PlacementUnit _unit(String id, String klasse, String teacher) => PlacementUnit(
      id: id,
      members: [UnitMember(klasseId: klasse, teacherId: teacher)],
    );

Map<String, PlacementUnit> _byId(List<PlacementUnit> units) =>
    {for (final u in units) u.id: u};

void main() {
  group('solutionScore', () {
    test('anchors: floor → 10, ceiling → 0, linear in between', () {
      expect(solutionScore(cost: 10, floor: 10, ceiling: 30), 10);
      expect(solutionScore(cost: 30, floor: 10, ceiling: 30), 0);
      expect(solutionScore(cost: 20, floor: 10, ceiling: 30), 5);
    });

    test('clamps beyond both ends; degenerate no-headroom instance', () {
      expect(solutionScore(cost: 5, floor: 10, ceiling: 30), 10,
          reason: 'below a (loose) floor still reads perfect');
      expect(solutionScore(cost: 99, floor: 10, ceiling: 30), 0,
          reason: 'an undercut ceiling clamps, never goes negative');
      expect(solutionScore(cost: 7, floor: 7, ceiling: 7), 10,
          reason: 'no headroom + at the floor = perfect');
      expect(solutionScore(cost: 8, floor: 7, ceiling: 7), 0,
          reason: 'no headroom + any excess = 0');
    });
  });

  group('soft-constraint ceilings (upperBound)', () {
    test('SpreadAcrossDays scoped: pack days to the numSlots cap', () {
      // 10 lessons of one class, 4 slots/day → worst = 4+4+2 on three days:
      // tri(4)+tri(4)+tri(2) = 6+6+1 = 13. Floor: even 2/day = 5×tri(2) = 5.
      final units = _byId(
          [for (var i = 0; i < 10; i++) _unit('u$i', 'K1', 'T$i')]);
      const spread = SpreadAcrossDays(label: 'verteilt', klasseId: 'K1');
      expect(spread.upperBound(5, 4, units), 13);
      expect(spread.lowerBound(5, 4, units), 5);
    });

    test('SpreadAcrossDays global: cap grows with the class count', () {
      // 5 lessons in each of two classes, 8 slots/day → one day can hold all
      // 10 (2 classes × 8 slots ≥ 10) → ceiling = tri(10) = 45.
      final units = _byId([
        for (var i = 0; i < 5; i++) _unit('a$i', 'K1', 'T$i'),
        for (var i = 0; i < 5; i++) _unit('b$i', 'K2', 'U$i'),
      ]);
      const spread = SpreadAcrossDays(label: 'verteilt');
      expect(spread.upperBound(5, 8, units), 45);
    });

    test('PreferEarlySlots: mirror image of the floor', () {
      // 10 lessons of one class over 5 days × 8 slots: worst = packed as late
      // as possible = 10×7 − evenSplitMin(10,5) = 70 − 5 = 65; floor = 5.
      final units = _byId(
          [for (var i = 0; i < 10; i++) _unit('u$i', 'K1', 'T$i')]);
      const early = PreferEarlySlots(label: 'früh', weight: 1);
      expect(early.upperBound(5, 8, units), 65);
      expect(early.lowerBound(5, 8, units), 5);
    });

    test('AvoidDay: capped at one lesson per slot of the avoided day', () {
      final units = _byId(
          [for (var i = 0; i < 10; i++) _unit('u$i', 'K$i', 'T1')]);
      const avoid =
          AvoidDay(resourceId: 'T1', day: 0, label: 'nicht Mo', weight: 2);
      expect(avoid.upperBound(5, 8, units), 2 * 8,
          reason: '10 lessons but only 8 slots on the avoided day');
      final few = _byId([for (var i = 0; i < 3; i++) _unit('u$i', 'K$i', 'T1')]);
      expect(avoid.upperBound(5, 8, few), 2 * 3);
    });

    test('default upperBound claims no headroom (ceiling = floor)', () {
      // KeepAtSlot overrides; a hypothetical constraint without an override
      // must fall back to its floor so any excess scores 0, never negative.
      const keep = KeepAtSlot(
          unitId: 'u0', coord: SlotCoord(0, 0), label: 'behalten', weight: 3);
      final units = _byId([_unit('u0', 'K1', 'T1')]);
      expect(keep.upperBound(5, 8, units), 3,
          reason: 'the tracked unit either stays (0) or moves (weight)');
      expect(keep.upperBound(5, 8, _byId([_unit('x', 'K1', 'T1')])), 0);
    });
  });

  group('SolutionPool stamps scores and ceilings', () {
    Map<String, SlotCoord> placement(int k) => {'u': SlotCoord(0, k)};

    test('score from the summed floors/ceilings; maps attached per variant',
        () {
      final pool = SolutionPool(
        (_) => <Stunde>[],
        floors: const {'verteilt': 10},
        ceilings: const {'verteilt': 30},
        provenOptimalAt: 10,
      );
      final worse = pool.offer(20, placement(0))!;
      expect(worse.single.score, 5.0);
      expect(worse.single.ceilingByConstraint, {'verteilt': 30});
      expect(worse.single.provenOptimal, isFalse);
      final best = pool.offer(10, placement(1))!;
      expect(best.last.score, 10.0);
      expect(best.last.provenOptimal, isTrue);
      expect(worse.single.score, 5.0,
          reason: 'an earlier variant\'s score never changes — it is static');
    });

    test('no floors/ceilings → no score (feasibility-only path)', () {
      final pool = SolutionPool((_) => <Stunde>[]);
      final vs = pool.offer(20, placement(0))!;
      expect(vs.single.score, isNull);
      expect(vs.single.ceilingByConstraint, isNull);
    });
  });
}
