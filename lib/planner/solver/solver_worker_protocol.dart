/// Wire protocol between the app and one solver worker (CLAUDE.md §"Automatic
/// plan generation").
///
/// One message vocabulary, two transports:
///  * **native** — `Isolate.spawn` + `SendPort`; messages could travel as live
///    objects, but they travel as this protocol anyway so both platforms share
///    the aggregation logic in `plan_solve_isolate.dart` verbatim;
///  * **web** — `Worker.postMessage`, where structured clone drops methods, so
///    everything crosses as JSON.
///
/// **Purity**: like `solver_codec.dart` this imports nothing outside the solver,
/// because the worker entrypoint compiles standalone (`dart compile js` /
/// `dart compile wasm`) with no Flutter in the picture.
///
/// Payloads travel as **JSON strings** rather than JS object graphs: a string
/// structured-clones cheaply and deterministically, and it sidesteps the
/// `jsify`/`dartify` type pitfalls of deep maps. Sizes here are small (a
/// placements map is one entry per lesson).
library;

import 'dart:convert';

import 'solver_codec.dart';
import 'timetable_model.dart';

/// A message from a solver worker back to the app. Sealed so the aggregation
/// switch in `plan_solve_isolate.dart` stays exhaustive as the protocol grows.
sealed class SolverWorkerMessage {
  const SolverWorkerMessage();
}

/// Periodic liveness + progress tick. [bestCost] at or above [kNoIncumbentCost]
/// means no feasible plan yet.
class SolverProgress extends SolverWorkerMessage {
  const SolverProgress(this.steps, this.bestCost);

  final int steps;
  final int bestCost;
}

/// A new **distinct** complete plan. Every incumbent satisfies all hard
/// constraints, so it is always safe to apply.
class SolverIncumbent extends SolverWorkerMessage {
  const SolverIncumbent(this.cost, this.placements);

  final int cost;
  final Map<String, SlotCoord> placements;
}

/// The worker abandoned its seed and started a fresh round.
class SolverRound extends SolverWorkerMessage {
  const SolverRound(this.round);

  final int round;
}

/// An optimise pass exhausted its tree un-cut: [cost] is provably the optimum
/// ("Besser-geht-nicht"). See `TimetableSolver.onProvenOptimal`.
class SolverProvenOptimal extends SolverWorkerMessage {
  const SolverProvenOptimal(this.cost);

  final int cost;
}

/// The worker finished its whole run (bounded mode, or a *proven* infeasibility
/// in endless mode).
class SolverDone extends SolverWorkerMessage {
  const SolverDone(this.result);

  final SolverResult result;
}

/// The worker threw. One bad worker must not sink the portfolio, but if every
/// worker fails the error is surfaced.
class SolverFailed extends SolverWorkerMessage {
  const SolverFailed(this.error, this.stack);

  final String error;
  final String? stack;
}

/// Handshake a web worker sends once its entrypoint is running, so the host can
/// tell "worker is alive" from "script 404'd / blocked" and fall back to the
/// cooperative path instead of hanging. Never sent natively.
class SolverWorkerReady extends SolverWorkerMessage {
  const SolverWorkerReady();
}

// ── encoding ─────────────────────────────────────────────────────────────────

/// The job payload sent *to* a worker.
String encodeSolverJob({
  required SolverInput input,
  required int seed,
  required bool untilCancelled,
}) => jsonEncode({
  'input': encodeSolverInput(input),
  'seed': seed,
  'untilCancelled': untilCancelled,
});

/// Worker side of [encodeSolverJob].
({SolverInput input, int seed, bool untilCancelled}) decodeSolverJob(
  String payload,
) {
  final m = jsonDecode(payload) as Map<String, Object?>;
  return (
    input: decodeSolverInput(m['input']),
    seed: m['seed'] as int,
    untilCancelled: m['untilCancelled'] as bool,
  );
}

/// Encode one worker→app message. Keys are short because the progress and
/// incumbent messages are the high-frequency ones.
String encodeWorkerMessage(SolverWorkerMessage m) => jsonEncode(switch (m) {
  SolverProgress v => {'t': 'hb', 'steps': v.steps, 'best': v.bestCost},
  SolverIncumbent v => {
    't': 'inc',
    'cost': v.cost,
    'p': encodePlacements(v.placements),
  },
  SolverRound v => {'t': 'round', 'i': v.round},
  SolverProvenOptimal v => {'t': 'opt', 'cost': v.cost},
  SolverDone v => {'t': 'done', 'result': encodeSolverResult(v.result)},
  SolverFailed v => {'t': 'err', 'error': v.error, 'stack': v.stack},
  SolverWorkerReady() => {'t': 'ready'},
});

/// Decode one worker→app message. A malformed payload becomes a [SolverFailed]
/// rather than throwing: a garbled message from one worker should degrade that
/// worker, not tear down the whole portfolio.
SolverWorkerMessage decodeWorkerMessage(String payload) {
  try {
    final m = jsonDecode(payload) as Map<String, Object?>;
    return switch (m['t']) {
      'hb' => SolverProgress(m['steps'] as int, m['best'] as int),
      'inc' => SolverIncumbent(m['cost'] as int, decodePlacements(m['p'])),
      'round' => SolverRound(m['i'] as int),
      'opt' => SolverProvenOptimal(m['cost'] as int),
      'done' => SolverDone(decodeSolverResult(m['result'])),
      'err' => SolverFailed(m['error'] as String, m['stack'] as String?),
      'ready' => const SolverWorkerReady(),
      _ => SolverFailed('unknown worker message type "${m['t']}"', null),
    };
  } catch (e, st) {
    return SolverFailed('malformed worker message: $e', st.toString());
  }
}
