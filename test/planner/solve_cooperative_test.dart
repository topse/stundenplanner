// Guards the cooperative web solve path ([TimetableSolver.solveCooperatively] /
// the [CooperativeSearch] mixin): it must return **exactly** what the
// synchronous [TimetableSolver.solve] returns (the `yield`-pause points must not
// change the search), cooperate (call onYield), and abort when onYield throws.
// Runs on the VM — the cooperative machinery is platform-agnostic, only the
// web driver ([_webCooperative]) supplies a real event-loop yield.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/planner/solver/soft_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';
import 'package:stundenplanner/planner/solver/timetable_solver.dart';

PlacementUnit _unit(String id, String klasse, String teacher) => PlacementUnit(
      id: id,
      members: [UnitMember(klasseId: klasse, teacherId: teacher)],
    );

void main() {
  // Feasibility-only instance (no objective → first-feasible path).
  SolverInput feasible() => SolverInput(
        numDays: 3,
        numSlots: 4,
        units: [
          _unit('u0', 'k0', 't0'),
          _unit('u1', 'k0', 't1'),
          _unit('u2', 'k1', 't0'),
          _unit('u3', 'k1', 't2'),
          _unit('u4', 'k2', 't1'),
          _unit('u5', 'k2', 't2'),
        ],
      );

  // Objective instance (exercises the branch-and-bound / incumbent path).
  SolverInput objective() => SolverInput(
        numDays: 5,
        numSlots: 8,
        units: [for (var i = 0; i < 4; i++) _unit('u$i', 'K1', 'T$i')],
        softConstraints: [const PreferEarlySlots(label: 'früh', weight: 1)],
      );

  // A no-op event-loop yield (the search still pauses, we just resume at once).
  Future<void> noYield() async {}

  test('cooperative == synchronous on the feasibility path (same seed)',
      () async {
    const seed = 0xC0FFEE;
    final sync = TimetableSolver(seed: seed).solve(feasible());
    // A tiny yieldEvery forces many pause points — the strongest test that the
    // pauses don't perturb the search.
    final coop = await TimetableSolver(seed: seed)
        .solveCooperatively(feasible(), onYield: noYield, yieldEvery: 3);
    expect(coop.feasible, isTrue);
    expect(coop.placements, equals(sync.placements));
  });

  test('cooperative == synchronous on the objective path (same seed)', () async {
    const seed = 0x1234;
    final sync = TimetableSolver(seed: seed).solve(objective());
    final coop = await TimetableSolver(seed: seed)
        .solveCooperatively(objective(), onYield: noYield, yieldEvery: 5);
    expect(coop.feasible, isTrue);
    expect(coop.placements, equals(sync.placements));
  });

  test('actually cooperates: onYield is called during the solve', () async {
    var yields = 0;
    final r = await TimetableSolver(seed: 1).solveCooperatively(
      objective(),
      yieldEvery: 2,
      onYield: () async => yields++,
    );
    expect(r.feasible, isTrue);
    expect(yields, greaterThan(0), reason: 'the search handed control back');
  });

  test('onYield throwing aborts the cooperative solve', () async {
    await expectLater(
      TimetableSolver(seed: 1).solveCooperatively(
        feasible(),
        yieldEvery: 1,
        onYield: () async => throw StateError('abort'),
      ),
      throwsA(isA<StateError>()),
    );
  });
}
