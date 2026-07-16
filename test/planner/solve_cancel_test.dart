import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/planner/plan_solve_isolate.dart';
import 'package:stundenplanner/planner/solver/soft_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';

/// plan.md Item 2: the [SolveCancelToken] protocol on the real isolate path
/// (these tests run on the VM, so `Isolate.spawn` is used, not the web
/// `compute` fallback).
void main() {
  SolverInput input() => SolverInput(
        numDays: 5,
        numSlots: 8,
        units: [
          for (var i = 0; i < 10; i++)
            PlacementUnit(id: 'u$i', members: [
              UnitMember(klasseId: 'K1', teacherId: 'T$i', roomId: null),
            ]),
        ],
        softConstraints: [
          const PreferEarlySlots(label: 'früh', weight: 1),
          const SpreadAcrossDays(label: 'verteilt', weight: 1),
        ],
      );

  test('cancel before the isolate attaches throws SolveCancelled', () async {
    final token = SolveCancelToken()..cancel();
    await expectLater(
      solveWithProgress(input(), cancelToken: token),
      throwsA(isA<SolveCancelled>()),
    );
  });

  test(
      'incumbents cross the isolate port; cancel(useBest) yields a feasible '
      'plan covering every unit', () async {
    final token = SolveCancelToken();
    // Abort with the incumbent as soon as the first one arrives. If the solve
    // finishes before that, the final (also feasible) result wins — either way
    // the future must complete with a full feasible plan.
    token.incumbent.addListener(() => token.cancel(useBest: true));
    final result = await solveWithProgress(input(), cancelToken: token);
    expect(result.feasible, isTrue);
    expect(result.placements.keys,
        containsAll([for (var i = 0; i < 10; i++) 'u$i']));
  });

  test('multi-solution: several distinct plans stream; result is the best',
      () async {
    // Objective instance with room for variety: the portfolio streams multiple
    // *distinct* plans (re-seeded rounds explore different layouts — no longer
    // a strictly-improving single trajectory), and the final result is the
    // lowest-cost one streamed.
    final roomy = SolverInput(
      numDays: 5,
      numSlots: 8,
      units: [
        for (var i = 0; i < 5; i++)
          PlacementUnit(id: 'u$i', members: [
            UnitMember(klasseId: 'K1', teacherId: 'T$i', roomId: null),
          ]),
      ],
      softConstraints: [const SpreadAcrossDays(label: 'verteilt', weight: 1)],
    );
    String sig(Map<String, SlotCoord> p) {
      final keys = p.keys.toList()..sort();
      return [for (final k in keys) '$k:${p[k]!.day},${p[k]!.slot}'].join(';');
    }

    final sigs = <String>{};
    final byCost = <int, Map<String, SlotCoord>>{};
    final result = await solveWithProgress(
      roomy,
      onIncumbent: (cost, p) {
        sigs.add(sig(p));
        byCost.putIfAbsent(cost, () => p);
      },
    );
    expect(result.feasible, isTrue);
    expect(result.placements, hasLength(5));
    expect(sigs.length, greaterThanOrEqualTo(2),
        reason: 'more than one distinct plan was offered to choose from');
    final minCost = byCost.keys.reduce((a, b) => a < b ? a : b);
    expect(result.placements, equals(byCost[minCost]),
        reason: 'the result is the lowest-cost plan streamed');
  });

  test(
      'untilCancelled: the endless portfolio streams plans and settles on '
      'cancel(useBest)', () async {
    // In endless mode the workers re-seed forever, so the future can only
    // complete via the token — accept the best incumbent as soon as one lands
    // (the preview bar's Anwenden).
    final token = SolveCancelToken();
    token.incumbent.addListener(() => token.cancel(useBest: true));
    final result = await solveWithProgress(
      input(),
      cancelToken: token,
      untilCancelled: true,
    );
    expect(result.feasible, isTrue);
    expect(result.placements.keys,
        containsAll([for (var i = 0; i < 10; i++) 'u$i']));
  });

  test(
      'untilCancelled: a proven infeasibility settles the portfolio without '
      'a cancel', () async {
    // Two lessons of one class, one slot — the tree exhausts immediately, a
    // sound proof no re-seeded round can overturn. The first worker's proof
    // must settle the whole endless portfolio (its siblings would otherwise
    // search forever).
    final impossible = SolverInput(
      numDays: 1,
      numSlots: 1,
      units: [
        for (var i = 0; i < 2; i++)
          PlacementUnit(id: 'u$i', members: [
            UnitMember(klasseId: 'K1', teacherId: 'T$i', roomId: null),
          ]),
      ],
    );
    final result = await solveWithProgress(impossible, untilCancelled: true);
    expect(result.feasible, isFalse);
  });

  test('a run without a token still completes normally', () async {
    // Small instance — the 10-unit input above is deliberately hard (the
    // cancel tests need a long-running search); a full solve here would take
    // minutes proving optimality.
    final small = SolverInput(
      numDays: 5,
      numSlots: 8,
      units: [
        for (var i = 0; i < 4; i++)
          PlacementUnit(id: 'u$i', members: [
            UnitMember(klasseId: 'K1', teacherId: 'T$i', roomId: null),
          ]),
      ],
    );
    final result = await solveWithProgress(small);
    expect(result.feasible, isTrue);
    expect(result.placements, hasLength(4));
  });
}
