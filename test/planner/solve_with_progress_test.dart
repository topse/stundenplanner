// Exercises the real off-thread solve entry point [solveWithProgress] — the
// seed portfolio (parallel isolates on this native test VM). Existing solver
// tests call `TimetableSolver.solve` directly and never touch the isolate
// plumbing (spawn / race first-feasible / all-infeasible / cleanup), so this is
// the guard for that layer.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/planner/plan_solve_isolate.dart';
import 'package:stundenplanner/planner/solver/soft_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';

PlacementUnit _unit(String id, String klasse, String teacher) => PlacementUnit(
      id: id,
      members: [UnitMember(klasseId: klasse, teacherId: teacher)],
    );

void main() {
  test('solveWithProgress: portfolio finds a plan for a feasible instance',
      () async {
    final input = SolverInput(
      numDays: 2,
      numSlots: 4,
      units: [
        _unit('u0', 'k0', 't0'),
        _unit('u1', 'k0', 't1'),
        _unit('u2', 'k1', 't0'),
      ],
    );
    final result = await solveWithProgress(input);
    expect(result.feasible, isTrue);
    expect(result.placements, hasLength(3));
  });

  test('solveWithProgress: portfolio reports infeasible when no plan exists',
      () async {
    // Two units share a class but there is a single slot — cannot both be placed.
    final input = SolverInput(
      numDays: 1,
      numSlots: 1,
      units: [
        _unit('u0', 'k0', 't0'),
        _unit('u1', 'k0', 't1'),
      ],
    );
    final result = await solveWithProgress(input);
    expect(result.feasible, isFalse);
  });

  test('solverPortfolioWidth is at least 1', () {
    expect(solverPortfolioWidth(), greaterThanOrEqualTo(1));
  });

  test('progress heartbeats are aggregated and monotone across workers',
      () async {
    // Raw per-worker heartbeats interleave (worker A at 8.3M steps, worker B
    // at 8.2M — the counter would jump backwards and the best cost flicker;
    // the user-visible symptom behind the "logs are strange" report). The
    // portfolio must forward the summed step count and the global best cost,
    // so the reported sequence never regresses. A deliberately hard objective
    // instance in endless mode guarantees a steady heartbeat stream; the test
    // cancels once a dozen samples are in.
    final input = SolverInput(
      numDays: 5,
      numSlots: 8,
      units: [for (var i = 0; i < 10; i++) _unit('u$i', 'K1', 'T$i')],
      softConstraints: [
        const PreferEarlySlots(label: 'früh', weight: 1),
        const SpreadAcrossDays(label: 'verteilt', weight: 1),
      ],
    );
    final token = SolveCancelToken();
    final steps = <int>[];
    final costs = <int>[];
    await expectLater(
      solveWithProgress(
        input,
        untilCancelled: true,
        cancelToken: token,
        onProgress: (s, c) {
          steps.add(s);
          costs.add(c);
          if (steps.length >= 12) token.cancel();
        },
      ),
      throwsA(isA<SolveCancelled>()),
    );
    expect(steps.length, greaterThanOrEqualTo(12));
    for (var i = 1; i < steps.length; i++) {
      expect(steps[i], greaterThanOrEqualTo(steps[i - 1]),
          reason: 'summed step counter never goes backwards');
      expect(costs[i], lessThanOrEqualTo(costs[i - 1]),
          reason: 'reported best cost never worsens');
    }
  });
}
