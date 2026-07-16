import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'solver/cpu_count.dart'
    if (dart.library.io) 'solver/cpu_count_io.dart';
import 'solver/solver_portfolio.dart';
import 'solver/timetable_model.dart';
import 'solver/timetable_solver.dart';

/// Main-isolate logger for the portfolio: every line is prefixed with the
/// worker's id (`[1]`…`[N]`, `[web]` for the cooperative fallback) so the
/// interleaved heartbeats of concurrent isolates stay readable, and each round
/// re-seed is announced ("Runde N — neuer Seed"). Worker logs can't escape a
/// spawned isolate, so the wire messages are logged *here* on arrival.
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
/// synthetic instance, 19/20 → 20/20).
///
///  * **Native** (desktop / mobile): spawn ~`numberOfProcessors / 2` isolates,
///    each a different seed running the *full* budget concurrently; the **first
///    feasible** result wins and the rest are killed. This is both the
///    reliability win and — because the workers run in parallel — a wall-clock
///    win (finish at the fastest seed, not the default one).
///  * **Web** (no `Isolate.spawn`; `compute` there runs on the *main* isolate):
///    a single **cooperative** task ([_webCooperative]) drives
///    [TimetableSolver.solveCooperatively] — the ordinary search, but it `await`s
///    back to the event loop every few thousand steps, so the browser repaints
///    continuously, the progress ticker advances, incumbents stream into the
///    live preview as found, and Abbrechen is honoured — instead of one long
///    block that freezes the tab and trips the browser's "slow script" warning
///    (THEMENSPEICHER "ui updates when the solver is running"). One thread, so
///    it's a little slower wall-clock, but responsive and it keeps improving the
///    plan. **When Flutter web gains real background isolates/web workers,
///    delete [_webCooperative] and the `kIsWeb` branch below — the native
///    portfolio then serves web unchanged.**
///
/// Progress/incumbent heartbeats are forwarded from the workers (native) or
/// straight from the sliced solver (web); a `logging` call inside a spawned
/// isolate never reaches the main isolate, so the log/progress UI is driven on
/// the main isolate.

/// Thrown out of [solveWithProgress] when the user aborts the run via
/// [SolveCancelToken.cancel] without taking the incumbent. Callers treat it as
/// "flow aborted", never as infeasibility.
class SolveCancelled implements Exception {
  const SolveCancelled();

  @override
  String toString() => 'SolveCancelled';
}

/// Cancel handle for one [solveWithProgress] run (plan.md Item 2). Works on
/// **both** platforms: the native portfolio kills its isolates, and the web
/// cooperative solve checks the token between slices (so Abbrechen is honoured
/// there too, just at the next slice boundary rather than instantly).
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
  /// [SolveCancelled]. Safe to call before the isolate is attached (the cancel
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

/// Native portfolio width: about half the logical cores (leave headroom for the
/// UI/main isolate + OS), clamped so a many-core box doesn't spawn dozens of
/// solvers. 1 on web (no real threads).
int nativePortfolioWidth() => (availableProcessors ~/ 2).clamp(1, 6);

/// Web cooperative-solve tuning ([_webCooperative] →
/// [TimetableSolver.solveCooperatively]). The solver hands control back to the
/// browser event loop every this-many *steps* — small enough to stay smooth on
/// slow dart2js (~100 ms/tick there), large enough that the per-yield macrotask
/// overhead stays negligible. Compile the web build to WasM (`flutter build web
/// --wasm`) for a big constant-factor speedup on top.
const int _webYieldEvery = 2500;

/// Web progress-heartbeat cadence — finer than the native default so the
/// "N Schritte" ticker updates several times a second on the single thread.
const int _webProgressEvery = 5000;

/// Spawned-isolate entry for one portfolio member. Wire protocol back over
/// [sendPort]:
/// * heartbeat — `List<int>` `[steps, bestCost]`;
/// * new incumbent — record `(cost, placements)` (plan.md Item 2);
/// * round start — record `('round', index)` (logged with the worker id);
/// * proven optimum — record `('optimal', cost)` (an optimise pass exhausted
///   its tree, see [TimetableSolver.onProvenOptimal]);
/// * final — the [SolverResult];
/// * uncaught error — `List<String>` `[error, stack]` (from `onError`).
///
/// With `untilCancelled` the round limits are lifted: the worker re-seeds
/// forever — every round gets a fresh [TimetableSolver.maxSteps] budget — and
/// only ends by *proving* infeasibility (or being killed on cancel/accept).
/// Bounded mode (tests / non-interactive callers) keeps the solver's default
/// barren-round / distinct-plan limits so the run terminates on its own.
void _portfolioEntry((SendPort, SolverInput, int, bool) message) {
  final (sendPort, input, seed, untilCancelled) = message;
  final solver = TimetableSolver(
    seed: seed,
    // Each isolate keeps producing distinct plans (re-seeded rounds) and
    // streams them; the portfolio aggregates and runs until the user
    // cancels/accepts (endless mode) or the round limits end it (bounded).
    multiSolution: true,
    optimizePlateauSteps: TimetableSolver.defaultMultiSolutionPlateau,
    barrenSeedLimit:
        untilCancelled ? null : TimetableSolver.defaultBarrenSeedLimit,
    maxDistinctSolutions:
        untilCancelled ? null : TimetableSolver.defaultMaxDistinctSolutions,
    onProgress: (steps, bestCost) => sendPort.send(<int>[steps, bestCost]),
    onIncumbent: (cost, placements) => sendPort.send((cost, placements)),
    onRound: (round) => sendPort.send(('round', round)),
    onProvenOptimal: (cost) => sendPort.send(('optimal', cost)),
  );
  sendPort.send(solver.solve(input));
}

/// Solve [input] as a seed portfolio, invoking [onProgress] with
/// `(steps, bestCost)` as the search runs — **aggregated across the whole
/// portfolio**: `steps` is the sum of every worker's counter and `bestCost`
/// the global best, so the sequence is monotone instead of flickering between
/// the interleaved per-isolate values (each worker's own counter additionally
/// accumulates over its re-seeded rounds; the per-round budget is internal).
/// The raw per-worker heartbeats go to the log instead, one `[id]`-prefixed
/// line each. Completes with the best feasible
/// [SolverResult] across the portfolio (or the infeasible verdict if none
/// solves); rethrows if *every* worker errored. A [cancelToken] can abort —
/// completing with the best incumbent found so far, or throwing [SolveCancelled].
///
/// [onIncumbent] receives every distinct complete plan from any worker; every
/// incumbent satisfies all hard constraints. On web the callbacks and the
/// cancel token are served by the cooperative single-thread fallback
/// ([_webCooperative]); on native by the spawned-isolate portfolio.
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
  if (kIsWeb) {
    return _webCooperative(
      input,
      onProgress: onProgress,
      onIncumbent: onIncumbent,
      onProvenOptimal: onProvenOptimal,
      cancelToken: cancelToken,
      untilCancelled: untilCancelled,
    );
  }
  final seeds = portfolioSeeds(nativePortfolioWidth());

  final completer = Completer<SolverResult>();
  final isolates = <Isolate>[];
  final ports = <ReceivePort>[];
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
    for (final p in ports) {
      p.close();
    }
    for (final iso in isolates) {
      iso.kill(priority: Isolate.immediate);
    }
  }

  // In multi-solution mode a worker's final SolverResult means *that worker*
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
    final port = ReceivePort();
    ports.add(port);
    port.listen((msg) {
      if (msg is SolverResult) {
        // This worker finished its whole multi-solution run.
        _log.info(
            '[$id] beendet: ${msg.feasible ? 'Lösung gefunden' : 'kein Plan'}');
        if (!msg.feasible) sawCleanInfeasible = true;
        // In endless mode a worker only ever finishes by *proving*
        // infeasibility (full-tree exhaustion) — definitive for every seed, so
        // settle the portfolio immediately instead of waiting for siblings
        // that may search forever. Bounded mode keeps waiting: there a final
        // infeasible can also mean "budget out", and another seed may still
        // find a plan.
        if (untilCancelled &&
            !msg.feasible &&
            bestResult == null &&
            !completer.isCompleted) {
          completer.complete(const SolverResult.infeasible());
          cleanup();
          return;
        }
        memberFinished();
      } else if (msg is List && msg.length == 2 && msg[0] is int) {
        final steps = msg[0] as int;
        final cost = msg[1] as int;
        _log.info('[$id] ${_heartbeatText(steps, cost)}');
        workerSteps[w] = steps;
        if (cost < bestCostSeen) bestCostSeen = cost;
        reportProgress();
      } else if (msg is (String, int) && msg.$1 == 'round') {
        _log.info('[$id] Runde ${msg.$2 + 1} — neuer Seed');
      } else if (msg is (String, int) && msg.$1 == 'optimal') {
        _log.info('[$id] Optimum bewiesen: Kosten ${msg.$2} — '
            'besser geht es nicht');
        onProvenOptimal?.call(msg.$2);
      } else if (msg is (int, Map<String, SlotCoord>)) {
        // Forward EVERY distinct plan to the caller's pool (it dedups + keeps
        // the best N); track the globally best only for cancel(useBest).
        _log.info('[$id] neue Lösung, Kosten ${msg.$1}');
        if (msg.$1 < bestCostSeen) bestCostSeen = msg.$1;
        if (msg.$1 < bestIncumbentCost) {
          bestIncumbentCost = msg.$1;
          bestResult = SolverResult.feasible(msg.$2);
          cancelToken?.incumbent.value = bestResult;
        }
        onIncumbent?.call(msg.$1, msg.$2);
      } else {
        // Uncaught error from a worker ([errorString, stackString]); one bad
        // worker shouldn't sink the portfolio, but if ALL fail we surface it.
        _log.warning('[$id] Fehler im Isolate: $msg');
        firstError ??= msg is List && msg.isNotEmpty ? msg.first : msg;
        memberFinished();
      }
    });
    _log.info('[$id] Isolate gestartet (Seed 0x${seed.toRadixString(16)})');
    final iso = await Isolate.spawn(
      _portfolioEntry,
      (port.sendPort, input, seed, untilCancelled),
      onError: port.sendPort,
    );
    isolates.add(iso);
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

/// Thrown out of [_webCooperative]'s yield hook when the user cancels, so the
/// cooperative generator stops between steps. Caught locally and mapped to the
/// best incumbent (Anwenden) or [SolveCancelled] (Abbrechen).
class _WebSolveAborted implements Exception {
  const _WebSolveAborted();
}

/// Web **cooperative** solve — the single-thread stand-in for the native isolate
/// portfolio until Flutter web ships real background isolates/web workers (then
/// this and the `kIsWeb` branch in [solveWithProgress] delete cleanly).
///
/// Flutter web has no `Isolate.spawn`, and `compute` there runs on the *main*
/// isolate, so a plain synchronous solve blocks the event loop for its whole
/// duration: no repaint, no progress, and the browser's "slow script"/"page
/// slows down" warning fires. Instead we drive
/// [TimetableSolver.solveCooperatively], which runs the ordinary search but
/// `await`s back to the event loop every [_webYieldEvery] steps — so the browser
/// repaints continuously, the progress ticker advances, and improving incumbents
/// stream into the live preview as they're found (not in multi-second chunks).
///
/// It runs the **multi-solution** search (feasibility seed → branch-and-bound
/// optimise, then re-seed for a *different* plan, repeat) — the same reachable
/// plans as one native worker, just single-threaded. With `untilCancelled` the
/// round limits are lifted (like the native workers): the search re-seeds
/// forever — a round that exhausts its budget without a plan just starts a
/// fresh seed — and ends only via the cancel token or a proven infeasibility.
/// Every distinct plan is forwarded to the caller's pool (which dedups + keeps
/// the best N); the globally best is tracked only for `cancel(useBest)`.
/// Cancel is honoured between steps: [onYield] throws, and `useBest` returns
/// the best plan seen so far (else [SolveCancelled]).
Future<SolverResult> _webCooperative(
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
