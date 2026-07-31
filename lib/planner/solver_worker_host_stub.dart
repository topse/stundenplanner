/// Fallback [SolverWorkerHost] for a platform with neither `dart:io` nor
/// `dart:js_interop`. Unreachable in this app (every target has one or the
/// other) but required so the conditional import in `solver_worker_host.dart`
/// has a default. Reports unavailable, so the caller uses the single-threaded
/// cooperative solve.
library;

import 'solver_worker_host.dart';
import 'solver/timetable_model.dart';

class _UnavailableHost implements SolverWorkerHost {
  @override
  int get portfolioWidth => 1;

  @override
  bool get isAvailable => false;

  @override
  String get backendLabel => 'none';

  @override
  Future<void> prepare() async {}

  @override
  Future<SolverWorkerHandle> spawn({
    required SolverInput input,
    required int seed,
    required bool untilCancelled,
  }) =>
      throw UnsupportedError('no solver worker backend on this platform');
}

SolverWorkerHost createSolverWorkerHost() => _UnavailableHost();
