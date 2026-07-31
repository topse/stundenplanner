/// Platform abstraction over "run a solver off the UI thread" — the isolate /
/// Web Worker seam (CLAUDE.md §"Automatic plan generation").
///
/// The portfolio logic in `plan_solve_isolate.dart` is written **once** against
/// this interface: spawn N workers on different seeds, aggregate their
/// [SolverWorkerMessage] streams, kill them on cancel. What differs per platform
/// is only *how a worker is started*:
///
///  * **native** — `Isolate.spawn` ([solver_worker_host_native.dart]);
///  * **web** — a `Worker` running a separately compiled solver script
///    ([solver_worker_host_web.dart]). Dart has no isolates on the web at all,
///    in dart2js *or* dart2wasm — that is blocked upstream on the WebAssembly
///    shared-everything-threads proposal — so a Web Worker is the only route to
///    real parallelism in the browser, which is the platform this app actually
///    deploys to.
///
/// A host may be **unavailable** ([isAvailable]): on web the worker script can
/// be missing (not built), 404, or be blocked by the page's CSP. The caller then
/// falls back to the single-threaded cooperative solve, so a deployment that
/// never runs the worker build behaves exactly as it does today rather than
/// breaking.
library;

import 'solver/solver_worker_protocol.dart';
import 'solver/timetable_model.dart';
import 'solver_worker_host_stub.dart'
    if (dart.library.io) 'solver_worker_host_native.dart'
    if (dart.library.js_interop) 'solver_worker_host_web.dart'
    as impl;

/// A running solver worker. Messages arrive on [messages] until the worker
/// finishes ([SolverDone]) or is [kill]ed.
abstract class SolverWorkerHandle {
  /// Broadcast-safe single-subscription stream of this worker's messages.
  Stream<SolverWorkerMessage> get messages;

  /// Stop the worker immediately and release its resources. Idempotent — the
  /// portfolio's cleanup path kills every worker, including finished ones.
  void kill();
}

/// Spawns solver workers for the current platform.
abstract class SolverWorkerHost {
  /// How many workers to race. Native: about half the logical cores. Web: the
  /// browser's `hardwareConcurrency`, similarly halved.
  int get portfolioWidth;

  /// Whether real workers can be started at all. False on web when the solver
  /// worker script isn't loadable — the caller then uses the cooperative
  /// fallback. Resolved by [prepare].
  bool get isAvailable;

  /// Resolve [isAvailable]. On native this is trivially true; on web it probes
  /// the worker script (spawn + handshake with a timeout) once and caches the
  /// answer. Safe to call repeatedly.
  Future<void> prepare();

  /// Short description of the active backend for the log — `isolate`,
  /// `worker:solver_worker_wasm.js`, or `none`. Logged once per solve so a
  /// support question about a deployed web app ("is it actually running in
  /// parallel, or did it fall back?") is answerable from the log alone. Only
  /// meaningful after [prepare].
  String get backendLabel;

  /// Start one portfolio member. Only valid when [isAvailable].
  Future<SolverWorkerHandle> spawn({
    required SolverInput input,
    required int seed,
    required bool untilCancelled,
  });
}

/// The host for the current platform.
SolverWorkerHost createSolverWorkerHost() => impl.createSolverWorkerHost();
