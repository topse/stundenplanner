/// The body of one solver worker — **the single place** a portfolio member's
/// [TimetableSolver] is configured (CLAUDE.md §"Automatic plan generation").
///
/// Both backends call this: the native `Isolate.spawn` entry and the web
/// `Worker` entrypoint. Keeping it in one pure function is what stops the two
/// platforms from silently drifting apart in solver configuration — a
/// difference in `optimizePlateauSteps` or the round limits would mean web and
/// desktop search *differently* while both looking correct.
///
/// Pure (no Flutter, no `dart:io`, no `dart:js_interop`) so the web worker
/// entrypoint compiles standalone with `dart compile js` / `dart compile wasm`.
library;

import 'solver_worker_protocol.dart';
import 'timetable_model.dart';
import 'timetable_solver.dart';

/// Run one portfolio member to completion, reporting through [emit].
///
/// The search runs **drained** (fully synchronous, full speed) — correct in
/// both backends because each already owns a thread of its own: a spawned
/// isolate natively, a Web Worker on the browser's own background thread.
/// Neither blocks the UI, so the cooperative step-yielding driver is not needed
/// here; it remains only for the no-worker web fallback.
///
/// With [untilCancelled] the round limits are lifted: the worker re-seeds
/// forever (each round gets a fresh [TimetableSolver.maxSteps] budget) and ends
/// only by *proving* infeasibility — or by being killed by the host on
/// cancel/accept. Bounded mode (tests, non-interactive callers) keeps the
/// solver's default barren-round / distinct-plan limits so the run terminates
/// on its own.
void runSolverJob({
  required SolverInput input,
  required int seed,
  required bool untilCancelled,
  required void Function(SolverWorkerMessage) emit,
}) {
  final solver = TimetableSolver(
    seed: seed,
    // Each worker keeps producing distinct plans (re-seeded rounds) and streams
    // them; the host aggregates and runs until the user cancels/accepts
    // (endless mode) or the round limits end it (bounded).
    multiSolution: true,
    optimizePlateauSteps: TimetableSolver.defaultMultiSolutionPlateau,
    barrenSeedLimit:
        untilCancelled ? null : TimetableSolver.defaultBarrenSeedLimit,
    maxDistinctSolutions:
        untilCancelled ? null : TimetableSolver.defaultMaxDistinctSolutions,
    onProgress: (steps, bestCost) => emit(SolverProgress(steps, bestCost)),
    onIncumbent: (cost, placements) => emit(SolverIncumbent(cost, placements)),
    onRound: (round) => emit(SolverRound(round)),
    onProvenOptimal: (cost) => emit(SolverProvenOptimal(cost)),
  );
  emit(SolverDone(solver.solve(input)));
}
