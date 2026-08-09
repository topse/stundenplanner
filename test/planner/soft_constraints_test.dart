import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/planner/solver/soft_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';
import 'package:stundenplanner/planner/solver/timetable_solver.dart';

PlacementUnit unit(String id, String klasse, String teacher) =>
    PlacementUnit(id: id, members: [UnitMember(klasseId: klasse, teacherId: teacher)]);

/// The soft-objective optimisation pass (§3.4): with no soft constraints the
/// solver is unchanged (first feasible); with them it minimises the additive
/// objective via branch-and-bound.
void main() {
  test('no soft constraints → first feasible (default day-major order)', () {
    final result = TimetableSolver().solve(SolverInput(
      numDays: 2,
      numSlots: 1,
      units: [unit('u', 'K1', 'T1')],
    ));
    expect(result.feasible, isTrue);
    // Day-major iteration places the unit in the first slot, day 0.
    expect(result.placements['u'], const SlotCoord(0, 0));
  });

  test('AvoidDay steers the only unit off the penalised day', () {
    // Two slots: (0,0) and (1,0). Default order would pick day 0; the soft
    // penalty on day 0 makes day 1 cheaper, so the optimiser moves it.
    final result = TimetableSolver().solve(SolverInput(
      numDays: 2,
      numSlots: 1,
      units: [unit('u', 'K1', 'T1')],
      softConstraints: const [
        AvoidDay(resourceId: 'T1', day: 0, weight: 5, label: 'T1 nicht Mo'),
      ],
    ));
    expect(result.feasible, isTrue);
    expect(result.placements['u'], const SlotCoord(1, 0));
  });

  test('PreferEarlySlots minimises the total slot index across units', () {
    // Two units share teacher T1 → must take distinct slots. Of {0,1,2} the
    // cheapest pair by summed slot index is {0,1} (cost 1), beating {0,2}/{1,2}.
    final result = TimetableSolver().solve(SolverInput(
      numDays: 1,
      numSlots: 3,
      units: [unit('a', 'K1', 'T1'), unit('b', 'K2', 'T1')],
      softConstraints: const [PreferEarlySlots(label: 'früh', weight: 1)],
    ));
    expect(result.feasible, isTrue);
    final slots = {
      result.placements['a']!.slot,
      result.placements['b']!.slot,
    };
    expect(slots, {0, 1}, reason: 'lowest-cost distinct pair');
  });

  test('soft objective never overrides a hard constraint (stays feasible/valid)',
      () {
    // PreferEarlySlots wants slot 0 for both, but the shared teacher forbids it;
    // the optimiser must still hand back a conflict-free placement.
    final result = TimetableSolver().solve(SolverInput(
      numDays: 1,
      numSlots: 2,
      units: [unit('a', 'K1', 'T1'), unit('b', 'K2', 'T1')],
      softConstraints: const [PreferEarlySlots(label: 'früh')],
    ));
    expect(result.feasible, isTrue);
    expect(result.placements['a'], isNot(result.placements['b']));
  });

  test('SpreadAcrossDays balances a class\'s lessons over the days (convex)', () {
    // Four lessons of class K1 (distinct teachers → they only clash at the same
    // slot, never the same day). Without spreading, the first-feasible day-major
    // order piles all four onto day 0; the convex penalty (0+1+2+3=6 on one day
    // vs (0+1)+(0+1)=2 split 2/2) makes an even split strictly cheapest.
    final result = TimetableSolver().solve(SolverInput(
      numDays: 2,
      numSlots: 4,
      units: [
        unit('a', 'K1', 'T1'),
        unit('b', 'K1', 'T2'),
        unit('c', 'K1', 'T3'),
        unit('d', 'K1', 'T4'),
      ],
      softConstraints: const [SpreadAcrossDays(label: 'gleichmäßig')],
    ));
    expect(result.feasible, isTrue);
    final perDay = <int, int>{};
    for (final c in result.placements.values) {
      perDay[c.day] = (perDay[c.day] ?? 0) + 1;
    }
    expect(perDay, {0: 2, 1: 2}, reason: 'even split minimises the convex cost');
  });

  test('SpreadAcrossDays scoped to a class ignores other classes', () {
    // K1 (3 lessons) is spread; K2 (1 lesson) is out of scope and should not
    // perturb the K1 balance. With 2 days, K1\'s cheapest split is 2/1.
    final result = TimetableSolver().solve(SolverInput(
      numDays: 2,
      numSlots: 3,
      units: [
        unit('a', 'K1', 'T1'),
        unit('b', 'K1', 'T2'),
        unit('c', 'K1', 'T3'),
        unit('z', 'K2', 'T9'),
      ],
      softConstraints: const [
        SpreadAcrossDays(label: 'K1 gleichmäßig', klasseId: 'K1'),
      ],
    ));
    expect(result.feasible, isTrue);
    final k1PerDay = <int, int>{};
    for (final e in result.placements.entries) {
      if (e.key == 'z') continue;
      k1PerDay[e.value.day] = (k1PerDay[e.value.day] ?? 0) + 1;
    }
    expect(k1PerDay.values.toList()..sort(), [1, 2],
        reason: '3 lessons over 2 days → 2/1, never 3/0');
  });

  test('SoftEarliestSlot steers the unit off a too-early slot when possible', () {
    final result = TimetableSolver().solve(SolverInput(
      numDays: 1,
      numSlots: 2,
      units: [unit('u', 'K1', 'T1')],
      softConstraints: const [
        SoftEarliestSlot(resourceId: 'T1', earliestSlot: 1, label: 'x'),
      ],
    ));
    expect(result.feasible, isTrue);
    expect(result.placements['u'], const SlotCoord(0, 1), reason: 'steered off slot 0');
  });

  test('SoftEarliestSlot still allows the early slot when it is the only option', () {
    final result = TimetableSolver().solve(SolverInput(
      numDays: 1,
      numSlots: 1,
      units: [unit('u', 'K1', 'T1')],
      softConstraints: const [
        SoftEarliestSlot(resourceId: 'T1', earliestSlot: 1, label: 'x'),
      ],
    ));
    expect(result.feasible, isTrue);
    expect(result.placements['u'], const SlotCoord(0, 0), reason: 'soft never forbids');
  });

  test('SoftLatestSlot/SoftEarliestSlot with no resource steer every unit', () {
    // Two units, distinct teachers/classes → free to share slot 1 (the cheap
    // one under both boundaries); the whole-school scope must reach both.
    final result = TimetableSolver().solve(SolverInput(
      numDays: 1,
      numSlots: 3,
      units: [unit('a', 'K1', 'T1'), unit('b', 'K2', 'T2')],
      softConstraints: const [
        SoftLatestSlot(latestSlot: 1, label: 'l'),
        SoftEarliestSlot(earliestSlot: 1, label: 'e'),
      ],
    ));
    expect(result.feasible, isTrue);
    expect(result.placements['a']!.slot, 1);
    expect(result.placements['b']!.slot, 1);
  });

  test('infeasible problem stays infeasible under an objective', () {
    // Two same-teacher units, one slot → no valid plan regardless of cost.
    final result = TimetableSolver().solve(SolverInput(
      numDays: 1,
      numSlots: 1,
      units: [unit('a', 'K1', 'T1'), unit('b', 'K2', 'T1')],
      softConstraints: const [PreferEarlySlots(label: 'früh')],
    ));
    expect(result.feasible, isFalse);
  });
}
