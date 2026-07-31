/// Web [SolverWorkerHost]: one `Worker` per portfolio member, so the browser
/// runs the solver portfolio on real background threads.
///
/// **Why a Worker and not an isolate.** Dart has no isolates on the web —
/// neither dart2js *nor* dart2wasm, and the wasm gap is blocked upstream on the
/// WebAssembly shared-everything-threads proposal, which is still being
/// designed. A Web Worker is therefore the only route to parallelism in the
/// browser, which is the platform this app actually deploys to (CLAUDE.md ⚑3):
/// until now every planner ran the single-threaded cooperative solve while the
/// isolate portfolio benefited only desktop testing.
///
/// **Loading strategy.** The worker is a *separately compiled* program (the
/// solver library is Flutter-free, so `dart compile js` / `dart compile wasm`
/// build it standalone — see `tool/build_solver_worker.sh`). Candidates are
/// probed in order, best first:
///
///  1. `solver_worker_wasm.js` — a module worker bootstrapping the dart2wasm
///     build. Preferred: with all solving moved off the main thread, JS-speed
///     workers would give back most of what WasM won, so a wasm app wants wasm
///     workers.
///  2. `solver_worker.js` — the dart2js build, a classic worker.
///
/// Each candidate must answer a [SolverWorkerReady] handshake within
/// [_probeTimeout]; a missing script 404s or a CSP block fires `onerror`, and
/// either way we move on. If none answers, [isAvailable] stays false and the
/// caller keeps using today's single-threaded cooperative solve — so shipping
/// without running the worker build changes nothing.
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'solver/solver_worker_protocol.dart';
import 'solver/timetable_model.dart';
import 'solver_worker_host.dart';

/// How long a candidate worker script gets to answer the ready handshake.
/// Generous: a cold wasm module fetch + compile on a slow school network is the
/// worst case, and this is paid once per session.
const _probeTimeout = Duration(seconds: 8);

@JS('Worker')
extension type _JsWorker._(JSObject _) implements JSObject {
  external factory _JsWorker(String scriptURL, [JSObject options]);

  external void postMessage(JSAny? message);
  external void terminate();
  external set onmessage(JSFunction? value);
  external set onerror(JSFunction? value);
}

extension type _MessageEvent._(JSObject _) implements JSObject {
  external JSAny? get data;
}

/// A worker script to try, and whether it must be loaded as an ES module
/// (required for the dart2wasm bootstrap, which `import`s the generated `.mjs`).
typedef _Candidate = ({String url, bool module});

const _candidates = <_Candidate>[
  (url: 'solver_worker_wasm.js', module: true),
  (url: 'solver_worker.js', module: false),
];

_JsWorker _newWorker(_Candidate c) => c.module
    ? _JsWorker(c.url, {'type': 'module'}.jsify() as JSObject)
    : _JsWorker(c.url);

/// Logical cores as reported by the browser, halved like the native host so the
/// UI thread and the browser keep headroom. Falls back to 2 when
/// `hardwareConcurrency` is unavailable (older Safari) — enough to be worth
/// parallelising without oversubscribing an unknown machine.
int _browserConcurrency() {
  final nav = globalContext.getProperty<JSObject?>('navigator'.toJS);
  final raw = nav?.getProperty<JSAny?>('hardwareConcurrency'.toJS);
  final cores = (raw.isA<JSNumber>() ? (raw as JSNumber).toDartInt : 0);
  if (cores <= 0) return 2;
  return (cores ~/ 2).clamp(1, 6);
}

class _WebHandle implements SolverWorkerHandle {
  _WebHandle(this._worker, this._controller);

  final _JsWorker _worker;
  final StreamController<SolverWorkerMessage> _controller;
  var _dead = false;

  @override
  Stream<SolverWorkerMessage> get messages => _controller.stream;

  @override
  void kill() {
    if (_dead) return;
    _dead = true;
    _worker.onmessage = null;
    _worker.onerror = null;
    // Terminating is how a web solve is cancelled: the search inside a worker
    // is a synchronous loop, so there is no cooperative check to reach it.
    _worker.terminate();
    unawaited(_controller.close());
  }
}

class _WebHost implements SolverWorkerHost {
  _Candidate? _chosen;
  var _prepared = false;

  @override
  int get portfolioWidth => _browserConcurrency();

  @override
  bool get isAvailable => _chosen != null;

  @override
  String get backendLabel {
    final c = _chosen;
    return c == null ? 'none' : 'worker:${c.url}';
  }

  @override
  Future<void> prepare() async {
    if (_prepared) return;
    _prepared = true;
    for (final c in _candidates) {
      if (await _probe(c)) {
        _chosen = c;
        return;
      }
    }
  }

  /// Start [c], wait for its ready handshake, then throw the probe worker away.
  /// A worker that never answers (missing script, CSP block, broken build) fails
  /// the probe instead of hanging the portfolio.
  Future<bool> _probe(_Candidate c) async {
    _JsWorker worker;
    try {
      worker = _newWorker(c);
    } catch (_) {
      return false; // constructor throws on a malformed URL
    }
    final ready = Completer<bool>();
    void finish(bool ok) {
      if (!ready.isCompleted) ready.complete(ok);
    }

    worker.onmessage = ((JSObject event) {
      final data = (event as _MessageEvent).data;
      finish(
        data.isA<JSString>() &&
            decodeWorkerMessage((data as JSString).toDart)
                is SolverWorkerReady,
      );
    }).toJS;
    worker.onerror = ((JSObject _) => finish(false)).toJS;

    try {
      return await ready.future.timeout(_probeTimeout, onTimeout: () => false);
    } finally {
      worker.onmessage = null;
      worker.onerror = null;
      worker.terminate();
    }
  }

  @override
  Future<SolverWorkerHandle> spawn({
    required SolverInput input,
    required int seed,
    required bool untilCancelled,
  }) async {
    final chosen = _chosen;
    if (chosen == null) {
      throw StateError('spawn() before a successful prepare()');
    }
    final worker = _newWorker(chosen);
    final controller = StreamController<SolverWorkerMessage>();
    final handle = _WebHandle(worker, controller);
    final job = encodeSolverJob(
      input: input,
      seed: seed,
      untilCancelled: untilCancelled,
    );
    var jobSent = false;

    worker.onmessage = ((JSObject event) {
      if (controller.isClosed) return;
      final data = (event as _MessageEvent).data;
      if (!data.isA<JSString>()) return;
      final message = decodeWorkerMessage((data as JSString).toDart);
      if (message is SolverWorkerReady) {
        // The handshake is the **go signal**, not just a liveness ping — do
        // not post the job before it. The wasm bootstrap
        // (web/solver_worker_wasm.js) compiles the module behind a top-level
        // `await`, so the browser enables the worker's message queue and
        // dispatches anything already posted *during that gap*, before
        // `main()` has installed its handler — and a dispatched message with
        // no listener is dropped, not re-queued. The worker then sat idle
        // forever holding a job it never saw (observed in Chromium; a classic
        // dart2js worker evaluates synchronously and hides the race).
        if (!jobSent) {
          jobSent = true;
          worker.postMessage(job.toJS);
        }
        return; // transport-level; the portfolio never sees it
      }
      controller.add(message);
    }).toJS;
    worker.onerror = ((JSObject _) {
      if (controller.isClosed) return;
      controller.add(const SolverFailed('worker error', null));
    }).toJS;

    return handle;
  }
}

SolverWorkerHost createSolverWorkerHost() => _WebHost();
