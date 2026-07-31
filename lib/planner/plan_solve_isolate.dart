import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'solver/solver_codec.dart';
import 'solver/solver_portfolio.dart';
import 'solver/solver_worker_protocol.dart';
import 'solver/timetable_model.dart';
import 'solver/timetable_solver.dart';
import 'solver_worker_host.dart';

/// Main-thread logger for the portfolio: every line is prefixed with the
/// worker's id (`[1]`…`[N]`, `[web]` for the no-worker cooperative fallback) so
/// the interleaved heartbeats of concurrent workers stay readable, and each
/// round re-seed is announced ("Runde N — neuer Seed"). A worker's own `logging`
/// calls can't escape its isolate/Worker, so the wire messages are logged
/// *here* on arrival.
final _log = Logger('Planner.Solve');

/// `bestCost` sentinel below which a heartbeat carries a real incumbent cost
/// (mirrors `TimetableSolver._infinity`, same threshold as the service/UI).
const int _noIncumbentCost = kNoIncumbentCost;

String _heartbeatText(int steps, int bestCost) => bestCost < _noIncumbentCost
    ? '$steps Schritte, beste Kosten $bestCost'
    : '$steps Schritte, noch keine Lösung';

/// Runs [TimetableSolver] off the UI thread *and* surfaces live progress, as a
/// **seed portfolio** (see [solver/solver_portfolio.dart]) for reliability.
///
/// Why the portfolio: a single seed already does randomized restarts, but a rare
/// heavy-tailed instance misses under one seed and lands quickly under another.
/// Racing several seeds fixes that (measured: it closed the last stubborn
/// synthetic instance, 19/20 → 20/20) — and because the workers run in
/// parallel it is also a wall-clock win (finish at the fastest seed).
///
/// **One portfolio, two backends.** The spawn/kill mechanics live behind
/// [SolverWorkerHost]; everything below — seeding, aggregation, cancellation —
/// is platform-agnostic:
///  * **native** — one spawned isolate per member;
///  * **web** — one Web Worker per member. Dart has no isolates on the web in
///    either dart2js or dart2wasm (blocked upstream on the WebAssembly
///    shared-everything-threads proposal), so Workers are the only route to
///    real parallelism in the browser — the platform this app deploys to.
///
/// **Fallback.** When no worker backend is available (web build shipped without
/// running `tool/build_solver_worker.sh`, or a browser that blocks the script)
/// the run degrades to [_cooperativeFallback]: the same search on the main
/// thread, paced so the tab keeps painting. Correct, just single-threaded — the
/// behaviour web had before workers existed.

/// Thrown out of [solveWithProgress] when the user aborts the run via
/// [SolveCancelToken.cancel] without taking the incumbent. Callers treat it as
/// "flow aborted", never as infeasibility.
class SolveCancelled implements Exception {
  const SolveCancelled();

  @override
  String toString() => 'SolveCancelled';
}

/// Cancel handle for one [solveWithProgress] run. Works on **both** backends:
/// the portfolio kills its workers (isolate `kill` / Worker `terminate`), and
/// the cooperative fallback checks the token between slices.
class SolveCancelToken {
  /// Latest feasible incumbent forwarded from the search (null until the
  /// branch-and-bound finds its first complete plan). Every incumbent satisfies
  /// all hard constraints, so it is always safe to use. Reactive so a UI can
  /// enable "Beste bisher verwenden" the moment one exists.
  final ValueNotifier<SolverResult?> incumbent = ValueNotifier(null);

  void Function(bool useBest)? _doCancel;
  bool? _pendingUseBest;

  /// Abort the running solve. With [useBest] and an incumbent available, the
  /// pending [solveWithProgress] future completes **with that incumbent** (the
  /// caller's normal result mapping then applies); otherwise it throws
  /// [SolveCancelled]. Safe to call before the workers are attached (the cancel
  /// is applied on attach) and after completion (no-op).
  void cancel({bool useBest = false}) {
    final run = _doCancel;
    if (run != null) {
      run(useBest);
    } else {
      _pendingUseBest = useBest;
    }
  }

  void _attach(void Function(bool useBest) doCancel) {
    _doCancel = doCancel;
    final pending = _pendingUseBest;
    if (pending != null) doCancel(pending);
  }
}

/// Process-wide host. Created once so the web backend's script probe (a real
/// Worker spawn + handshake) runs once per session rather than per solve.
SolverWorkerHost? _hostInstance;
SolverWorkerHost get _host => _hostInstance ??= createSolverWorkerHost();

/// Portfolio width for the current platform: about half the logical cores
/// (leaving headroom for the UI thread and the OS), clamped so a many-core box
/// doesn't spawn dozens of solvers. Native reads `Platform.numberOfProcessors`,
/// web the browser's `hardwareConcurrency`.
int solverPortfolioWidth() => _host.portfolioWidth;

/// Web cooperative-solve tuning ([_cooperativeFallback] →
/// [TimetableSolver.solveCooperatively]). The solver hands control back to the
/// browser event loop every this-many *steps* — small enough to stay smooth on
/// slow dart2js (~100 ms/tick there), large enough that the per-yield macrotask
/// overhead stays negligible.
const int _webYieldEvery = 2500;

/// Cooperative-fallback progress-heartbeat cadence — finer than the native
/// default so the "N Schritte" ticker updates several times a second on the
/// single thread.
const int _webProgressEvery = 5000;

/// Solve [input] as a seed portfolio, invoking [onProgress] with
/// `(steps, bestCost)` as the search runs — **aggregated across the whole
/// portfolio**: `steps` is the sum of every worker's counter and `bestCost`
/// the global best, so the sequence is monotone instead of flickering between
/// the interleaved per-worker values (each worker's own counter additionally
/// accumulates over its re-seeded rounds; the per-round budget is internal).
/// The raw per-worker heartbeats go to the log instead, one `[id]`-prefixed
/// line each. Completes with the best feasible [SolverResult] across the
/// portfolio (or the infeasible verdict if none solves); rethrows if *every*
/// worker errored. A [cancelToken] can abort — completing with the best
/// incumbent found so far, or throwing [SolveCancelled].
///
/// [onIncumbent] receives every distinct complete plan from any worker; every
/// incumbent satisfies all hard constraints.
///
/// **[untilCancelled] — the app's Berechnen mode** (THEMENSPEICHER "indefinite
/// calculation"): the search never self-terminates — each worker re-seeds
/// forever (fresh per-round budget, plateau abandons a stale seed) and the
/// future completes only via [cancelToken] (Abbrechen → [SolveCancelled],
/// Anwenden → best incumbent) or a **proven** infeasibility (full-tree
/// exhaustion — definitive, so it settles the whole portfolio immediately).
/// Callers using this mode MUST offer cancel/accept UI. Default false =
/// bounded self-terminating run (tests, non-interactive callers).
Future<SolverResult> solveWithProgress(
  SolverInput input, {
  void Function(int steps, int bestCost)? onProgress,
  void Function(int cost, Map<String, SlotCoord> placements)? onIncumbent,
  void Function(int cost)? onProvenOptimal,
  SolveCancelToken? cancelToken,
  bool untilCancelled = false,
}) async {
  // Debug guard for the Web Worker wire format. Native workers could exchange
  // live constraint objects, so nothing on that path *needs* the codec — which
  // is precisely the hazard: a constraint class added without an entry in
  // `solver_codec.dart` would pass the whole native suite and then silently
  // vanish on the deployed web build, yielding a plan that quietly breaks the
  // planner's own rule (CLAUDE.md §⚑2). Verifying here turns that into a loud
  // failure in ordinary development.
  assert(() {
    debugVerifySolverInputRoundTrip(input);
    return true;
  }());

  await _host.prepare();
  _log.info(
    _host.isAvailable
        ? 'Backend: ${_host.backendLabel}, ${_host.portfolioWidth} Worker'
        : 'Backend: kein Worker verfügbar — einzelner kooperativer Solve '
              '(tool/build_solver_worker.sh nicht ausgeführt?)',
  );
  if (!_host.isAvailable) {
    return _cooperativeFallback(
      input,
      onProgress: onProgress,
      onIncumbent: onIncumbent,
      onProvenOptimal: onProvenOptimal,
      cancelToken: cancelToken,
      untilCancelled: untilCancelled,
    );
  }
  return _runPortfolio(
    input,
    onProgress: onProgress,
    onIncumbent: onIncumbent,
    onProvenOptimal: onProvenOptimal,
    cancelToken: cancelToken,
    untilCancelled: untilCancelled,
  );
}

/// The platform-agnostic portfolio: race [SolverWorkerHost.portfolioWidth]
/// workers on distinct seeds and aggregate their message streams.
Future<SolverResult> _runPortfolio(
  SolverInput input, {
  void Function(int steps, int bestCost)? onProgress,
  void Function(int cost, Map<String, SlotCoord> placements)? onIncumbent,
  void Function(int cost)? onProvenOptimal,
  SolveCancelToken? cancelToken,
  bool untilCancelled = false,
}) async {
  final seeds = portfolioSeeds(_host.portfolioWidth);

  final completer = Completer<SolverResult>();
  final handles = <SolverWorkerHandle>[];
  var finished = 0;
  var sawCleanInfeasible = false;
  Object? firstError;
  var bestIncumbentCost = kCostInfinity;
  SolverResult? bestResult; // globally best incumbent across all workers

  // Aggregated progress: last-known step count per worker + the best cost any
  // worker ever reported (heartbeat or incumbent) — see the doc comment.
  final workerSteps = List<int>.filled(seeds.length, 0);
  var bestCostSeen = kCostInfinity;
  void reportProgress() {
    final report = onProgress;
    if (report == null) return;
    var total = 0;
    for (final s in workerSteps) {
      total += s;
    }
    report(total, bestCostSeen);
  }

  void cleanup() {
    for (final h in handles) {
      h.kill();
    }
  }

  // In multi-solution mode a worker's final result means *that worker*
  // exhausted its rounds — not a reason to stop the portfolio. We keep every
  // worker running (streaming distinct plans into the caller's pool) and only
  // settle when they've ALL finished, or the user cancels/accepts.
  void memberFinished() {
    finished++;
    if (finished < seeds.length || completer.isCompleted) return;
    if (bestResult != null) {
      completer.complete(bestResult); // best plan any worker found
    } else if (sawCleanInfeasible || firstError == null) {
      completer.complete(const SolverResult.infeasible());
    } else {
      completer.completeError(firstError!);
    }
    cleanup();
  }

  for (var w = 0; w < seeds.length; w++) {
    final seed = seeds[w];
    final id = w + 1; // 1-based worker id, the log-line prefix
    _log.info('[$id] Worker gestartet (Seed 0x${seed.toRadixString(16)})');
    final handle = await _host.spawn(
      input: input,
      seed: seed,
      untilCancelled: untilCancelled,
    );
    handles.add(handle);

    handle.messages.listen((msg) {
      switch (msg) {
        case SolverProgress(:final steps, :final bestCost):
          _log.info('[$id] ${_heartbeatText(steps, bestCost)}');
          workerSteps[w] = steps;
          if (bestCost < bestCostSeen) bestCostSeen = bestCost;
          reportProgress();

        case SolverIncumbent(:final cost, :final placements):
          // Forward EVERY distinct plan to the caller's pool (it dedups + keeps
          // the best N); track the globally best only for cancel(useBest).
          _log.info('[$id] neue Lösung, Kosten $cost');
          if (cost < bestCostSeen) bestCostSeen = cost;
          if (cost < bestIncumbentCost) {
            bestIncumbentCost = cost;
            bestResult = SolverResult.feasible(placements);
            cancelToken?.incumbent.value = bestResult;
          }
          onIncumbent?.call(cost, placements);

        case SolverRound(:final round):
          _log.info('[$id] Runde ${round + 1} — neuer Seed');

        case SolverProvenOptimal(:final cost):
          _log.info(
            '[$id] Optimum bewiesen: Kosten $cost — besser geht es nicht',
          );
          onProvenOptimal?.call(cost);

        case SolverDone(:final result):
          _log.info(
            '[$id] beendet: ${result.feasible ? 'Lösung gefunden' : 'kein Plan'}',
          );
          if (!result.feasible) sawCleanInfeasible = true;
          // In endless mode a worker only ever finishes by *proving*
          // infeasibility (full-tree exhaustion) — definitive for every seed,
          // so settle the portfolio immediately instead of waiting for siblings
          // that may search forever. Bounded mode keeps waiting: there a final
          // infeasible can also mean "budget out", and another seed may still
          // find a plan.
          if (untilCancelled &&
              !result.feasible &&
              bestResult == null &&
              !completer.isCompleted) {
            completer.complete(const SolverResult.infeasible());
            cleanup();
            return;
          }
          memberFinished();

        case SolverFailed(:final error, :final stack):
          // One bad worker shouldn't sink the portfolio, but if ALL fail we
          // surface it.
          _log.warning('[$id] Fehler im Worker: $error\n${stack ?? ''}');
          firstError ??= error;
          memberFinished();

        case SolverWorkerReady():
          break; // transport handshake, never reaches the portfolio
      }
    });
  }

  cancelToken?._attach((useBest) {
    if (completer.isCompleted) return;
    final best = cancelToken.incumbent.value;
    if (useBest && best != null) {
      completer.complete(best);
    } else {
      completer.completeError(const SolveCancelled());
    }
    cleanup();
  });

  try {
    return await completer.future;
  } finally {
    cleanup();
  }
}

/// Thrown out of [_cooperativeFallback]'s yield hook when the user cancels, so
/// the cooperative generator stops between steps. Caught locally and mapped to
/// the best incumbent (Anwenden) or [SolveCancelled] (Abbrechen).
class _WebSolveAborted implements Exception {
  const _WebSolveAborted();
}

/// Single-threaded **cooperative** solve — the fallback when no worker backend
/// is available (a web build shipped without `tool/build_solver_worker.sh`
/// having run, or a browser that blocks the worker script).
///
/// Flutter web has no `Isolate.spawn`, and `compute` there runs on the *main*
/// isolate, so a plain synchronous solve would block the event loop for its
/// whole duration: no repaint, no progress, and the browser's "slow script"
/// warning. Instead this drives [TimetableSolver.solveCooperatively], which runs
/// the ordinary search but `await`s back to the event loop every
/// [_webYieldEvery] steps — so the browser repaints continuously, the progress
/// ticker advances, and improving incumbents stream into the live preview as
/// they're found.
///
/// It runs the **multi-solution** search (feasibility seed → branch-and-bound
/// optimise, then re-seed for a *different* plan, repeat) — the same reachable
/// plans as one worker, just single-threaded. With `untilCancelled` the round
/// limits are lifted: the search re-seeds forever and ends only via the cancel
/// token or a proven infeasibility. Every distinct plan is forwarded to the
/// caller's pool; the globally best is tracked only for `cancel(useBest)`.
Future<SolverResult> _cooperativeFallback(
  SolverInput input, {
  void Function(int steps, int bestCost)? onProgress,
  void Function(int cost, Map<String, SlotCoord> placements)? onIncumbent,
  void Function(int cost)? onProvenOptimal,
  SolveCancelToken? cancelToken,
  bool untilCancelled = false,
}) async {
  var cancelled = false;
  var useBestOnCancel = false;
  cancelToken?._attach((useBest) {
    cancelled = true;
    useBestOnCancel = useBest;
  });

  // Web-safe literal — `1 << 62` compiles to 0 under dart2js, which silently
  // disabled incumbent tracking here (cancel(useBest) then had nothing to use
  // and Anwenden aborted as "abgebrochen" on the deployed JS build).
  var globalBest = kCostInfinity;
  SolverResult? bestIncumbent;

  final solver = TimetableSolver(
    seed: TimetableSolver.defaultSeed,
    multiSolution: true,
    optimizePlateauSteps: TimetableSolver.defaultMultiSolutionPlateau,
    barrenSeedLimit:
        untilCancelled ? null : TimetableSolver.defaultBarrenSeedLimit,
    maxDistinctSolutions:
        untilCancelled ? null : TimetableSolver.defaultMaxDistinctSolutions,
    progressEvery: _webProgressEvery,
    onProgress: (steps, bestCost) {
      _log.info('[web] ${_heartbeatText(steps, bestCost)}');
      onProgress?.call(steps, bestCost);
    },
    onRound: (round) => _log.info('[web] Runde ${round + 1} — neuer Seed'),
    onProvenOptimal: (cost) {
      _log.info('[web] Optimum bewiesen: Kosten $cost — besser geht es nicht');
      onProvenOptimal?.call(cost);
    },
    onIncumbent: (cost, placements) {
      _log.info('[web] neue Lösung, Kosten $cost');
      if (cost < globalBest) {
        globalBest = cost;
        bestIncumbent = SolverResult.feasible(placements);
        cancelToken?.incumbent.value = bestIncumbent;
      }
      onIncumbent?.call(cost, placements); // forward EVERY distinct plan
    },
  );

  try {
    return await solver.solveCooperatively(
      input,
      yieldEvery: _webYieldEvery,
      onYield: () {
        if (cancelled) throw const _WebSolveAborted();
        // A macrotask (not a microtask) is what actually lets the browser paint.
        return Future<void>.delayed(Duration.zero);
      },
    );
  } on _WebSolveAborted {
    if (useBestOnCancel && bestIncumbent != null) return bestIncumbent!;
    throw const SolveCancelled();
  }
}
