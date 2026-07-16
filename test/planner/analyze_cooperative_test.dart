// Guards the **web** infeasibility analysis (THEMENSPEICHER web-freeze report):
// [analyzeInfeasibilityCooperatively] runs the same deletion search as the
// native isolate path but paced through [TimetableSolver.solveCooperatively],
// so the browser tab keeps painting and the cancel token aborts between steps.
// The old web fallback ran the whole search synchronously on the main isolate —
// a frozen tab the browser eventually killed ("Script terminated by timeout").
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/planner/plan_generation_service.dart';
import 'package:stundenplanner/planner/solver/plan_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';

void main() {
  // One lesson, two slots, both forbidden by separate rules → infeasible, and
  // removing *either* rule restores feasibility, so both form the minimal core.
  SolverInput input() => SolverInput(
        numDays: 1,
        numSlots: 2,
        units: [
          PlacementUnit(
            id: 'u1',
            members: const [UnitMember(klasseId: 'K1', teacherId: 'T1')],
          ),
        ],
        constraints: const [
          ForbidSlot(resourceId: 'K1', slots: {0}, label: 'Regel A'),
          ForbidSlot(resourceId: 'K1', slots: {1}, label: 'Regel B'),
        ],
      );

  test('finds the same minimal conflicting core as the native search',
      () async {
    final native = await analyzeInfeasibilityInIsolate(input());
    final web = await analyzeInfeasibilityCooperatively(input());
    expect(web, isNotNull);
    expect(web, unorderedEquals(native));
    expect(web, unorderedEquals(<String>['Regel A', 'Regel B']));
  });

  test('reports (done, total) progress like the native search', () async {
    final ticks = <(int, int)>[];
    await analyzeInfeasibilityCooperatively(
      input(),
      onProgress: (done, total) => ticks.add((done, total)),
    );
    expect(ticks, isNotEmpty);
    expect(ticks.last, equals((2, 2)));
  });

  test('the cancel token aborts between solver steps (completes with null)',
      () async {
    final token = AnalyzeCancelToken()..cancel();
    // yieldEvery: 1 = check the token on every step, so even this tiny
    // instance hits a pause point before finishing.
    final result = await analyzeInfeasibilityCooperatively(
      input(),
      cancelToken: token,
      yieldEvery: 1,
    );
    expect(result, isNull);
  });
}
