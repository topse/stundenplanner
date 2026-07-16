import 'timetable_model.dart';

/// Cooperative-execution layer for a **step-yielding search** (CLAUDE.md
/// §"Automatic plan generation").
///
/// A single-threaded search that must not freeze the UI can't be plain
/// synchronous recursion: synchronous code never returns to the event loop, so
/// on Flutter web (no background isolates) it would block the tab for the whole
/// solve. The search is therefore written **once** as an [Iterable] that
/// `yield`s a pause point every [yieldEvery] steps; this mixin owns only *when*
/// control is handed back, keeping that drive logic out of the search itself:
///
///  * [solveDrained] pulls the whole search in one synchronous go (native /
///    tests / in-isolate). With [yieldEvery] disabled the search yields nothing
///    and runs at full speed — behaviourally identical to a direct recursion.
///  * [solveCooperativelyPumped] pulls it a chunk at a time, `await`ing
///    [onYield] between chunks so the browser event loop gets a turn and repaints
///    (the single-threaded web path).
///
/// So the search body carries only the pause points; nothing here knows *how*
/// the search works, and the search doesn't know *how* it's driven.
mixin CooperativeSearch {
  /// A cadence so large the search never hits it — used to disable pausing for
  /// the synchronous [solveDrained]. Plain literal (no bit ops in web-compiled
  /// code — dart2js gives them 32-bit JS semantics, see CLAUDE.md §Solver).
  static const int neverYield = 1000000000;

  /// Cooperative pause cadence the search reads (`if (step % yieldEvery == 0)
  /// yield ...`). Disabled ([neverYield]) except while [solveCooperativelyPumped]
  /// is running.
  int yieldEvery = neverYield;

  /// The whole search as a step-yielding generator (subclass-provided). It must
  /// `yield` a pause point every [yieldEvery] steps and stash its outcome where
  /// [resultOfLastRun] can return it.
  Iterable<void> searchSteps(SolverInput input);

  /// Outcome of the most recently drained/pumped [searchSteps] run.
  SolverResult resultOfLastRun();

  /// Run the search to completion synchronously — one pull, full speed.
  SolverResult solveDrained(SolverInput input) {
    yieldEvery = neverYield;
    // ignore: no_leading_underscores_for_local_identifiers
    for (final _ in searchSteps(input)) {
      // Pause points carry no value; draining runs the search to completion.
    }
    return resultOfLastRun();
  }

  /// Run the search, `await`ing [onYield] every [yieldEvery] steps so the event
  /// loop turns. [onYield] may throw to abort (the web path throws on cancel);
  /// the abort propagates out of here with [yieldEvery] reset.
  Future<SolverResult> solveCooperativelyPumped(
    SolverInput input, {
    required Future<void> Function() onYield,
    int yieldEvery = 8000,
  }) async {
    this.yieldEvery = yieldEvery < 1 ? 1 : yieldEvery;
    final it = searchSteps(input).iterator;
    try {
      while (it.moveNext()) {
        await onYield();
      }
    } finally {
      this.yieldEvery = neverYield;
    }
    return resultOfLastRun();
  }
}
