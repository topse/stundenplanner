import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/planner/plan_solve_isolate.dart';
import 'package:stundenplanner/planner/solver/soft_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';

/// Mirrors the interactive Berechnen flow (planner sidebar → wall preview bar):
/// the endless [untilCancelled] search streams solutions, the user clicks
/// Anwenden on the first one, which resolves the preview decision and fires
/// `token.cancel(useBest: true)` — the solve MUST settle with the best
/// incumbent, never throw [SolveCancelled].
///
/// Exists because the deployed **dart2js** build (and Firefox running the
/// wasm build's JS fallback) aborted this exact flow with "Berechnung
/// abgebrochen" while native and dart2wasm worked. Run it on both platforms:
///   flutter test test/planner/solve_cancel_until_cancelled_test.dart
///   flutter test --platform chrome test/planner/solve_cancel_until_cancelled_test.dart
void main() {
  test('cost sentinels are web-safe (dart2js shifts >= 32 truncate to 0)', () {
    // With the old `1 << 62` / `1 << 60` sentinels this failed on
    // `--platform chrome`: dart2js compiles both to 0, which disabled
    // incumbent tracking and made Anwenden abort. Plain literals are
    // compiler-independent.
    expect(kCostInfinity, greaterThan(kNoIncumbentCost));
    expect(kNoIncumbentCost, greaterThan(1000 * 1000 * 1000));
  });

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

  test(
      'untilCancelled: cancel(useBest) on the first incumbent settles with a '
      'feasible plan (the preview-bar Anwenden path)', () async {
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
      'untilCancelled: cancel(useBest) after the search has streamed several '
      'solutions still settles with a feasible plan', () async {
    final token = SolveCancelToken();
    var incumbents = 0;
    final result = await solveWithProgress(
      input(),
      onIncumbent: (cost, placements) {
        // Let a few distinct plans stream (multi-solution re-seeds) before the
        // "user" accepts — the deployed bug window was after the first shown
        // solution, while the endless search kept running.
        if (++incumbents >= 3) token.cancel(useBest: true);
      },
      cancelToken: token,
      untilCancelled: true,
    );
    expect(result.feasible, isTrue);
    expect(result.placements.keys,
        containsAll([for (var i = 0; i < 10; i++) 'u$i']));
  });

  test('untilCancelled: plain cancel() aborts with SolveCancelled', () async {
    final token = SolveCancelToken();
    token.incumbent.addListener(() => token.cancel());
    await expectLater(
      solveWithProgress(input(), cancelToken: token, untilCancelled: true),
      throwsA(isA<SolveCancelled>()),
    );
  });
}
