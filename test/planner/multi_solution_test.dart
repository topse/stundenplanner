// Guards the solver's [TimetableSolver.multiSolution] mode: after the first
// optimised plan it re-seeds and keeps finding *distinct* valid plans, streaming
// each via onIncumbent. `maxSteps` is the **per-round** budget there — an
// exhausted round abandons its seed and a fresh one starts. Bounded runs
// (finite barrenSeedLimit / maxDistinctSolutions, the constructor defaults)
// terminate on those limits; **null** limits are the app's endless mode, which
// ends only on a *proven* infeasibility or the caller cancelling the pull.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/planner/solver/soft_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';
import 'package:stundenplanner/planner/solver/timetable_solver.dart';

PlacementUnit _unit(String id, String klasse, String teacher) => PlacementUnit(
      id: id,
      members: [UnitMember(klasseId: klasse, teacherId: teacher)],
    );

String _sig(Map<String, SlotCoord> p) {
  final keys = p.keys.toList()..sort();
  return [for (final k in keys) '$k:${p[k]!.day},${p[k]!.slot}'].join(';');
}

/// Stand-in for the web driver's cancel: thrown out of `onYield` to stop the
/// cooperative pump between steps.
class _Cancelled implements Exception {
  const _Cancelled();
}

void main() {
  // 6 lessons in one class over a 5x8 grid → lots of room for distinct layouts.
  SolverInput roomy() => SolverInput(
        numDays: 5,
        numSlots: 8,
        units: [for (var i = 0; i < 6; i++) _unit('u$i', 'K1', 'T$i')],
        softConstraints: [const SpreadAcrossDays(label: 'verteilt', weight: 1)],
      );

  test('multiSolution streams several distinct valid plans and terminates', () {
    final distinct = <String>{};
    final result = TimetableSolver(
      seed: 1,
      multiSolution: true,
      optimizePlateauSteps: 3000, // small → rounds end quickly
      maxSteps: 600000,
      onIncumbent: (cost, p) {
        expect(p, hasLength(6), reason: 'every emitted plan places all units');
        distinct.add(_sig(p));
      },
    ).solve(roomy());

    expect(result.feasible, isTrue);
    expect(distinct.length, greaterThanOrEqualTo(2),
        reason: 'more than one distinct plan was offered to choose from');
  });

  test('multiSolution terminates on the barren-round limit (unique-ish plan)',
      () {
    // A fully-packed instance: 8 lessons in one class over a single day of 8
    // slots — exactly one assignment up to symmetry, so rounds quickly stop
    // finding anything new and the barren limit ends it (no hang).
    final tight = SolverInput(
      numDays: 1,
      numSlots: 8,
      units: [for (var i = 0; i < 8; i++) _unit('u$i', 'K1', 'T$i')],
      softConstraints: [const PreferEarlySlots(label: 'früh', weight: 1)],
    );
    final result = TimetableSolver(
      seed: 7,
      multiSolution: true,
      optimizePlateauSteps: 2000,
      maxSteps: 2000000,
      barrenSeedLimit: 3,
    ).solve(tight);
    expect(result.feasible, isTrue);
    expect(result.placements, hasLength(8));
  });

  test('feasibility-only multiSolution offers distinct plans', () {
    final distinct = <String>{};
    TimetableSolver(
      seed: 3,
      multiSolution: true,
      maxSteps: 300000,
      onIncumbent: (cost, p) => distinct.add(_sig(p)),
    ).solve(SolverInput(
      numDays: 5,
      numSlots: 8,
      units: [for (var i = 0; i < 5; i++) _unit('u$i', 'K1', 'T$i')],
      // no softConstraints → feasibility-only path
    ));
    expect(distinct.length, greaterThanOrEqualTo(2));
  });

  group('endless mode (null round limits — THEMENSPEICHER "indefinite calc")', () {
    test('a round that exhausts its budget re-seeds instead of ending the run',
        () async {
      // 12 units but a 10-step round budget: no round can even place them all
      // (each placement costs ≥1 step), so under the old global-budget
      // semantics the whole solve ended at ~10 steps as "kein Plan". Endless
      // mode must instead re-seed round after round — observable as the
      // cumulative step counter marching far past many round budgets — until
      // the caller cancels (here: the pump's onYield throws, the web path's
      // cancel mechanism).
      final input = SolverInput(
        numDays: 5,
        numSlots: 8,
        units: [for (var i = 0; i < 12; i++) _unit('u$i', 'K1', 'T$i')],
        softConstraints: [const SpreadAcrossDays(label: 'verteilt', weight: 1)],
      );
      var lastSteps = 0;
      final solver = TimetableSolver(
        seed: 1,
        multiSolution: true,
        maxSteps: 10,
        barrenSeedLimit: null,
        maxDistinctSolutions: null,
        progressEvery: 10,
        onProgress: (steps, _) => lastSteps = steps,
      );
      await expectLater(
        solver.solveCooperatively(
          input,
          yieldEvery: 5,
          onYield: () {
            if (lastSteps > 500) throw const _Cancelled();
            return Future<void>.value();
          },
        ),
        throwsA(isA<_Cancelled>()),
      );
      expect(lastSteps, greaterThan(500),
          reason: 'the search out-lived ≥50 exhausted round budgets');
    });

    test('distinct plans keep streaming past the bounded-mode cap', () async {
      final distinct = <String>{};
      final solver = TimetableSolver(
        seed: 1,
        multiSolution: true,
        optimizePlateauSteps: 3000,
        maxSteps: 600000,
        barrenSeedLimit: null,
        maxDistinctSolutions: null,
        onIncumbent: (cost, p) => distinct.add(_sig(p)),
      );
      await expectLater(
        solver.solveCooperatively(
          roomy(),
          yieldEvery: 2000,
          onYield: () {
            // The bounded default caps at 20 distinct plans; endless mode has
            // no cap, so the stream must grow beyond it (then we cancel).
            if (distinct.length > 20) throw const _Cancelled();
            return Future<void>.value();
          },
        ),
        throwsA(isA<_Cancelled>()),
      );
      expect(distinct.length, greaterThan(20));
    });

    test('a proven infeasibility still terminates the endless search', () {
      // 3 lessons of one class on a 1x2 grid — the full tree is exhausted in a
      // few steps, which *proves* no plan exists; no re-seed can change that,
      // so even with no round limits the solve must return promptly.
      final result = TimetableSolver(
        seed: 1,
        multiSolution: true,
        barrenSeedLimit: null,
        maxDistinctSolutions: null,
      ).solve(SolverInput(
        numDays: 1,
        numSlots: 2,
        units: [for (var i = 0; i < 3; i++) _unit('u$i', 'K1', 'T$i')],
      ));
      expect(result.feasible, isFalse);
    });
  });

  test('perConstraintCost covers every soft goal and sums to the total', () {
    final input = SolverInput(
      numDays: 5,
      numSlots: 8,
      units: [for (var i = 0; i < 6; i++) _unit('u$i', 'K1', 'T$i')],
      softConstraints: [
        const SpreadAcrossDays(label: 'verteilt', weight: 1),
        const PreferEarlySlots(label: 'früh', weight: 1),
      ],
    );
    // The last incumbent the single solve emits is its final result plan.
    var lastCost = -1;
    final result = TimetableSolver(seed: 5, onIncumbent: (c, _) => lastCost = c)
        .solve(input);
    expect(result.feasible, isTrue);
    final unitsById = {for (final u in input.units) u.id: u};
    final breakdown = TimetableSolver.perConstraintCost(
        result.placements, input.softConstraints, unitsById);
    expect(breakdown.keys, containsAll(<String>['verteilt', 'früh']));
    expect(breakdown.values.every((v) => v >= 0), isTrue);
    expect(breakdown.values.fold<int>(0, (a, b) => a + b), lastCost,
        reason: 'the per-goal split sums to the plan total');
  });
}
