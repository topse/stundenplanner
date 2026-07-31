/// Native [SolverWorkerHost]: one spawned isolate per portfolio member.
///
/// The isolate could exchange live Dart objects (same compiled program), but it
/// speaks the same [SolverWorkerMessage] protocol as the web backend so the
/// aggregation in `plan_solve_isolate.dart` is written once. The cost is one
/// JSON encode/decode per message — negligible next to the search itself, and
/// it keeps the two platforms from drifting.
library;

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:isolate';

import 'solver/solver_worker_protocol.dart';
import 'solver/solver_worker_runner.dart';
import 'solver/timetable_model.dart';
import 'solver_worker_host.dart';

/// Spawned-isolate entry. Runs the shared [runSolverJob] and forwards every
/// message as an encoded string over [SendPort].
void _entry((SendPort, String) message) {
  final (sendPort, payload) = message;
  final job = decodeSolverJob(payload);
  runSolverJob(
    input: job.input,
    seed: job.seed,
    untilCancelled: job.untilCancelled,
    emit: (m) => sendPort.send(encodeWorkerMessage(m)),
  );
}

class _NativeHandle implements SolverWorkerHandle {
  _NativeHandle(this._isolate, this._port, this._controller);

  final Isolate _isolate;
  final ReceivePort _port;
  final StreamController<SolverWorkerMessage> _controller;
  var _dead = false;

  @override
  Stream<SolverWorkerMessage> get messages => _controller.stream;

  @override
  void kill() {
    if (_dead) return;
    _dead = true;
    _port.close();
    _isolate.kill(priority: Isolate.immediate);
    unawaited(_controller.close());
  }
}

class _NativeHost implements SolverWorkerHost {
  @override
  int get portfolioWidth => (Platform.numberOfProcessors ~/ 2).clamp(1, 6);

  @override
  bool get isAvailable => true;

  @override
  String get backendLabel => 'isolate';

  @override
  Future<void> prepare() async {}

  @override
  Future<SolverWorkerHandle> spawn({
    required SolverInput input,
    required int seed,
    required bool untilCancelled,
  }) async {
    final port = ReceivePort();
    final controller = StreamController<SolverWorkerMessage>();
    port.listen((raw) {
      if (controller.isClosed) return;
      if (raw is String) {
        controller.add(decodeWorkerMessage(raw));
        return;
      }
      // `onError` delivers [errorString, stackString]; anything else is a bug
      // in this transport. Either way the worker is done.
      final list = raw is List ? raw : const [];
      controller.add(
        SolverFailed(
          list.isNotEmpty ? '${list.first}' : 'isolate error: $raw',
          list.length > 1 ? '${list[1]}' : null,
        ),
      );
    });

    final isolate = await Isolate.spawn(
      _entry,
      (
        port.sendPort,
        encodeSolverJob(
          input: input,
          seed: seed,
          untilCancelled: untilCancelled,
        ),
      ),
      onError: port.sendPort,
    );
    return _NativeHandle(isolate, port, controller);
  }
}

SolverWorkerHost createSolverWorkerHost() => _NativeHost();
