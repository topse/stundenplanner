/// Entrypoint of the **solver Web Worker** (CLAUDE.md §"Automatic plan
/// generation") — a separately compiled program, not part of the Flutter bundle.
///
/// Build it with `tool/build_solver_worker.sh`, which emits
/// `web/solver_worker.js` (dart2js) and `web/solver_worker.wasm` + `.mjs`
/// (dart2wasm). `lib/planner/solver_worker_host_web.dart` probes for those at
/// runtime and falls back to the single-threaded cooperative solve when they're
/// absent, so forgetting the build degrades performance rather than breaking
/// the app.
///
/// This compiles standalone because the solver library is Flutter-free and
/// depends on nothing outside `dart:` — see `lib/planner/solver/`.
///
/// Protocol: receive one [encodeSolverJob] string, stream back
/// [encodeWorkerMessage] strings. The search runs synchronously at full speed —
/// correct here because a Worker *is* a background thread, so blocking it never
/// touches the UI. Cancellation is the host calling `terminate()`.
library;

import 'dart:js_interop';

import 'package:stundenplanner/planner/solver/solver_worker_protocol.dart';
import 'package:stundenplanner/planner/solver/solver_worker_runner.dart';

@JS('self')
external _WorkerScope get _self;

extension type _WorkerScope._(JSObject _) implements JSObject {
  external void postMessage(JSAny? message);
  external set onmessage(JSFunction? value);
}

extension type _MessageEvent._(JSObject _) implements JSObject {
  external JSAny? get data;
}

void _post(SolverWorkerMessage m) =>
    _self.postMessage(encodeWorkerMessage(m).toJS);

void main() {
  _self.onmessage = ((JSObject event) {
    final data = (event as _MessageEvent).data;
    if (!data.isA<JSString>()) return;
    try {
      final job = decodeSolverJob((data as JSString).toDart);
      runSolverJob(
        input: job.input,
        seed: job.seed,
        untilCancelled: job.untilCancelled,
        emit: _post,
      );
    } catch (e, st) {
      // Never die silently: the host counts a failed worker and can still
      // settle the portfolio on its siblings.
      _post(SolverFailed('$e', '$st'));
    }
  }).toJS;

  // Handshake — proves to the host probe that the script loaded and is
  // listening. Without it a missing/blocked script would look like a worker
  // that is merely slow.
  _post(const SolverWorkerReady());
}
