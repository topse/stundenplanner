// ignore_for_file: avoid_print
// Standalone repro of the web "Anwenden → Abgebrochen" bug (dart2js only).
//
// Mirrors `_webCooperative` (lib/planner/plan_solve_isolate.dart) in
// untilCancelled mode, minus Flutter: multi-solution cooperative solve, the
// "user" accepts the first solution (cancel with useBest after a short delay,
// like the preview bar's Anwenden), and the run must settle with the best
// incumbent — never abort.
//
//   VM   (works on native): dart run tool/web_cancel_repro.dart
//   JS   (the deployed bug): dart compile js -o build/repro.js tool/web_cancel_repro.dart
//                            node build/repro.js
import 'dart:async';

import 'package:stundenplanner/planner/solver/soft_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';
import 'package:stundenplanner/planner/solver/timetable_solver.dart';

class _Aborted implements Exception {}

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

Future<void> runScenario(String name, {required Duration acceptAfter}) async {
  var cancelled = false;
  var useBestOnCancel = false;
  var globalBest = kCostInfinity; // was `1 << 62` — 0 under dart2js, the bug
  SolverResult? bestIncumbent;
  var incumbents = 0;
  var accepted = false;

  final solver = TimetableSolver(
    seed: TimetableSolver.defaultSeed,
    multiSolution: true,
    optimizePlateauSteps: TimetableSolver.defaultMultiSolutionPlateau,
    barrenSeedLimit: null, // untilCancelled lifts the round limits
    maxDistinctSolutions: null,
    progressEvery: 5000,
    onIncumbent: (cost, placements) {
      incumbents++;
      if (cost < globalBest) {
        globalBest = cost;
        bestIncumbent = SolverResult.feasible(placements);
      }
      // The "user" clicks Anwenden shortly after the first solution shows.
      if (!accepted) {
        accepted = true;
        Timer(acceptAfter, () {
          cancelled = true;
          useBestOnCancel = true;
        });
      }
    },
  );

  final sw = Stopwatch()..start();
  try {
    final result = await solver
        .solveCooperatively(
          input(),
          yieldEvery: 2500,
          onYield: () {
            if (cancelled) throw _Aborted();
            return Future<void>.delayed(Duration.zero);
          },
        )
        .timeout(const Duration(seconds: 60));
    // untilCancelled never self-terminates on a feasible instance — reaching
    // here without the abort would itself be a finding.
    print('$name: UNEXPECTED self-termination '
        '(feasible=${result.feasible}, incumbents=$incumbents, '
        '${sw.elapsedMilliseconds}ms)');
  } on _Aborted {
    if (useBestOnCancel && bestIncumbent != null) {
      final ok = bestIncumbent!.feasible &&
          bestIncumbent!.placements.length == 10;
      print('$name: OK — settled with best incumbent '
          '(cost=$globalBest, incumbents=$incumbents, valid=$ok, '
          '${sw.elapsedMilliseconds}ms)');
    } else {
      print('$name: BUG REPRODUCED — abort without usable incumbent '
          '(useBest=$useBestOnCancel, bestIncumbent=${bestIncumbent != null}, '
          'incumbents=$incumbents, ${sw.elapsedMilliseconds}ms)');
    }
  } on TimeoutException {
    print('$name: HANG — no yield honoured the cancel within 60s '
        '(incumbents=$incumbents, cancelled=$cancelled)');
  }
}

Future<void> main() async {
  print('shift semantics: 1<<62 = ${1 << 62}, 1<<60 = ${1 << 60}, '
      '1<<30 = ${1 << 30}');
  await runScenario('accept-immediately', acceptAfter: Duration.zero);
  await runScenario('accept-after-100ms',
      acceptAfter: const Duration(milliseconds: 100));
  await runScenario('accept-after-1s',
      acceptAfter: const Duration(seconds: 1));
}
