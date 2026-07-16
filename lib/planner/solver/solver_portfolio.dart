/// A **seed portfolio** for [TimetableSolver] (CLAUDE.md §"Automatic plan
/// generation"): run the search under several seeds and take the first that
/// finds a plan. Each single seed already does randomized Luby restarts within
/// one solve, but a rare instance is heavy-tailed enough that *one* seed's whole
/// restart sequence misses within budget while another seed lands quickly. The
/// portfolio escapes that — the reliability step that turns the last few
/// stubborn instances feasible (measured on the synthetic sweep).
///
/// The seeds are the reliability contract shared by both platforms:
///  * **native** runs them in *parallel* isolates (see `plan_solve_isolate`),
///    first feasible wins — same reachable plans, best wall-clock;
///  * **web / no-isolate** runs [solvePortfolio] *sequentially*.
/// Because the seed *set* is identical, both agree on which instances solve;
/// only the speed differs.
library;

import 'timetable_model.dart';
import 'timetable_solver.dart';

/// Deterministic seeds for a `count`-way portfolio, spread far apart (a
/// multiply by a large odd constant, then the golden-ratio hash mix) so the
/// per-seed `Random` streams — and thus the restart orderings they explore —
/// diverge instead of trivially shadowing each other. Seed 0 is always the
/// solver's [TimetableSolver.defaultSeed] so a 1-way portfolio reproduces the
/// single-seed behaviour exactly.
List<int> portfolioSeeds(int count) => [
      for (var i = 0; i < count; i++)
        TimetableSolver.defaultSeed + i * 0x9E3779B1,
    ];

/// Solve [input] under each of [seeds] **sequentially**, returning the first
/// feasible result (or the last infeasible verdict when none solves). This is
/// the single-threaded reliability path (web, tests, and the measurement
/// harness); the native isolate layer races the same seeds in parallel.
///
/// Each seed gets the full [maxStepsPerSeed] budget — matching the parallel
/// version where concurrent isolates each get a full budget at no extra
/// wall-clock. A caller that must bound *total* single-threaded time should pass
/// a divided budget (`defaultMaxSteps ~/ seeds.length`).
///
/// [onProgress] / [onIncumbent] are forwarded to whichever seed is currently
/// running, so a progress UI keeps ticking across the portfolio.
SolverResult solvePortfolio(
  SolverInput input, {
  required List<int> seeds,
  int maxStepsPerSeed = TimetableSolver.defaultMaxSteps,
  int? optimizePlateauSteps,
  void Function(int steps, int bestCost)? onProgress,
  void Function(int cost, Map<String, SlotCoord> placements)? onIncumbent,
}) {
  var result = const SolverResult.infeasible();
  for (final seed in seeds) {
    result = TimetableSolver(
      maxSteps: maxStepsPerSeed,
      seed: seed,
      optimizePlateauSteps: optimizePlateauSteps,
      onProgress: onProgress,
      onIncumbent: onIncumbent,
    ).solve(input);
    if (result.feasible) return result;
  }
  return result;
}
