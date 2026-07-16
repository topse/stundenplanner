import 'dart:math';

import 'cooperative_search.dart';
import 'timetable_model.dart';

/// A purpose-built constraint solver for the hard timetabling constraints
/// (CLAUDE.md §"Automatic plan generation"). Native Dart by deliberate choice: the app
/// deploys to web and must stay offline-first (CLAUDE.md §⚑), which rules out a
/// Python/OR-Tools sidecar — see the plan doc's "Solver runtime" decision.
///
/// Algorithm: depth-first backtracking search with **forward checking** and the
/// **minimum-remaining-values (MRV)** variable-ordering heuristic. Each
/// [PlacementUnit] is a variable; its domain is the set of `(day, slot)`
/// coordinates it may occupy.
///
///  * Initial domains exclude any slot blocked by a [FixedAssignment]
///    (an unselected class's existing lesson).
///  * Placing a unit `u` at `coord` only newly occupies `u`'s resources *at
///    that coord*, so the single value other units lose is exactly `coord`, and
///    only for units that share a resource with `u`. Forward checking prunes
///    precisely that; when any unassigned unit's domain empties, we backtrack.
///  * MRV picks the most-constrained unit next, which collapses dead branches
///    early — the standard CSP speed-up.
///
/// Scope: hard constraints only (Phase 0). The prompt-derived constraint
/// vocabulary (§3.3) and the soft-constraint objective (§3.4) plug in later as
/// extra domain filters / a value-ordering cost; the search skeleton here does
/// not change.
class TimetableSolver with CooperativeSearch {
  /// Default [maxSteps] — the step budget the app runs with. Single source of
  /// truth so tests can pin to the real default (`TimetableSolver.defaultMaxSteps`)
  static const int defaultMaxSteps = 5000000;

  /// Default randomized-restart [seed] for the app's real solves. **Fixed** (not
  /// time-based) so a given instance always searches the same way — reproducible
  /// for support and for the regression test — while the restarts still diversify
  /// the search *within* one solve.
  static const int defaultSeed = 0x57A87;

  /// Default [optimizePlateauSteps] the app runs with: once a plan exists, stop
  /// polishing after this many steps with no improvement. On real data the
  /// feasibility seed is found in well under this, so the plan is returned
  /// promptly instead of the optimiser burning the whole budget for a marginally
  /// better `spreadEvenly`.
  static const int defaultOptimizePlateau = 500000;

  TimetableSolver({
    this.maxSteps = defaultMaxSteps,
    this.onProgress,
    this.progressEvery = 50000,
    this.onIncumbent,
    this.onRound,
    this.onProvenOptimal,
    this.seed,
    this.restartUnit = 40000,
    this.optimizePlateauSteps,
    this.multiSolution = false,
    this.barrenSeedLimit = defaultBarrenSeedLimit,
    this.maxDistinctSolutions = defaultMaxDistinctSolutions,
  }) : _rng = seed == null ? null : Random(seed);

  /// Within-seed plateau the app uses in [multiSolution] mode: shorter than
  /// [defaultOptimizePlateau] so each seed is abandoned sooner and the search
  /// moves on to a *different* plan for variety (still a valid plan — the seed
  /// is already feasible). ~a few seconds on dart2js, near-instant on WasM.
  static const int defaultMultiSolutionPlateau = 150000;

  /// Constructor defaults for the two multi-solution round limits — named so
  /// callers that thread an "unlimited" override can spell the bounded default
  /// explicitly (see `plan_solve_isolate.dart`).
  static const int defaultBarrenSeedLimit = 3;
  static const int defaultMaxDistinctSolutions = 20;

  /// Keep searching after the first optimised plan: each "round" re-seeds and
  /// finds **another distinct** plan (randomised optimise tie-break so a new
  /// seed doesn't just re-find the same optimum), streaming every distinct
  /// solution via [onIncumbent]. A round ends on its own step budget
  /// ([maxSteps] is **per round** in this mode) or the optimise plateau; the
  /// whole search ends only on [barrenSeedLimit] / [maxDistinctSolutions]
  /// (when set), a **proven** infeasibility (full-tree exhaustion — definitive,
  /// no seed can change it), or the caller stopping the pull (cancel / isolate
  /// kill). Default false = the single-solve behaviour the unit tests pin.
  /// Requires [seed] (the app always supplies one).
  final bool multiSolution;

  /// Multi-solution stop: give up after this many consecutive rounds that add
  /// no new distinct plan (a duplicate find *or* a budget-exhausted round both
  /// count) — the reachable space is effectively exhausted. **Null = no limit**:
  /// keep re-seeding until the caller cancels (the app's "search until the
  /// user decides" mode, CLAUDE.md §"Automatic plan generation").
  final int? barrenSeedLimit;

  /// Multi-solution safety cap: stop once this many distinct plans have been
  /// found even if rounds keep producing new ones (a rules-free instance has
  /// endless valid layouts). **Null = no cap** — the app's endless mode; the
  /// solution pool caps what is shown, and the user cancels/accepts.
  final int? maxDistinctSolutions;

  /// Step budget. Single-solve mode: safety valve for the whole run — a "step"
  /// is one value assignment attempt; exceeding it yields
  /// [SolverResult.infeasible] ("couldn't prove feasible in budget").
  /// [multiSolution] mode: the budget **per re-seeded round** — an exhausted
  /// round abandons its seed and the next round starts fresh, so the search
  /// itself is not step-bounded (see [barrenSeedLimit]).
  final int maxSteps;

  /// Optional liveness heartbeat: invoked with `(steps, bestCost)` every
  /// [progressEvery] steps so a caller can show progress and prove the search
  /// isn't stuck. `bestCost` is the current incumbent objective (or a large
  /// sentinel on the feasibility-only path before any plan is found). Kept cheap
  /// — it fires on a step-count modulo, not every assignment.
  final void Function(int steps, int bestCost)? onProgress;
  final int progressEvery;

  /// Fired whenever the branch-and-bound pass records a **new best complete
  /// plan** (plan.md Item 2 — "Beste bisher verwenden"): the incumbent is
  /// always feasible w.r.t. every hard constraint, so a caller may abort the
  /// search and use the last one delivered. The map is the solver's own defensive
  /// copy. Not fired on the feasibility-only path (its first solution *is* the
  /// final result).
  final void Function(int cost, Map<String, SlotCoord> placements)? onIncumbent;

  /// Fired at the start of every [multiSolution] round with its 0-based index
  /// (round 0 = the initial seed) — lets the drivers log "Runde N — neuer
  /// Seed" per isolate so the re-seeding is visible in the app log. Never
  /// fired in single-solve mode.
  final void Function(int round)? onRound;

  /// Fired (at most once per solve) when an optimise pass **exhausts its whole
  /// search tree** without being cut off by the plateau or the step budget:
  /// branch-and-bound with a sound bound then *proves* the pass's best plan is
  /// the global optimum — `cost` is that proven-optimal objective value
  /// ("Besser-geht-nicht"). A plateau/budget cutoff never fires this; the
  /// bound-break pruning inside the pass is sound and doesn't spoil the proof.
  final void Function(int cost)? onProvenOptimal;

  /// When non-null, the **feasibility seed** is found with randomized restarts
  /// (Luby schedule, seeded here) instead of a single deterministic descent:
  /// each attempt reshuffles the MRV tie-break and value ordering, and an
  /// attempt that burns its per-restart step cap without finishing is abandoned
  /// and retried from scratch. This escapes the heavy-tailed trap where one
  /// unlucky ordering thrashes the whole budget on a perfectly solvable instance
  /// (CLAUDE.md §"Automatic plan generation"). Null = the legacy deterministic
  /// descent, kept so the many unit tests assert a stable exact search outcome.
  final int? seed;

  /// Luby base unit: restart attempt `i` is cut off after `restartUnit *
  /// luby(i)` steps (only when [seed] is set).
  final int restartUnit;

  /// After the branch-and-bound pass has **any** incumbent, abandon further
  /// optimisation once this many steps pass with no improvement (null =
  /// optimise to the full [maxSteps], the legacy behaviour). The seed / first
  /// incumbent is always kept, so this only trades a *possibly* cheaper plan for
  /// a much shorter wait — it can never turn a solvable instance into "kein
  /// Plan". The guard is gated on an incumbent existing, so while the solver
  /// still has *no* plan it always searches the full budget (reliability first).
  final int? optimizePlateauSteps;

  /// Re-seeded per round in [multiSolution] mode (see [_reseedForRound]), so a
  /// mutable field rather than final.
  Random? _rng;

  /// Signatures of the distinct plans already streamed this run — the
  /// multi-solution dedup + barren-round detector.
  final Set<String> _seenSignatures = <String>{};

  /// Best plan (lowest soft cost) across all rounds — the overall [_result] in
  /// [multiSolution] mode.
  Map<String, SlotCoord>? _globalBest;
  int _globalBestCost = _infinity;

  /// Step index of the most recent incumbent improvement — the anchor the
  /// [optimizePlateauSteps] cutoff measures "no progress" from.
  int _lastImprovementStep = 0;

  /// unit id → the constraints that forward-propagate when that unit is placed
  /// (built from `PlanConstraint.propagatesFor`). Lets the search prune coupled
  /// partners' domains the moment a member lands (see [PlanConstraint.propagate]).
  Map<String, List<PlanConstraint>> _propagators = const {};

  /// Per-attempt random variable ranking used to break MRV ties (null in the
  /// deterministic path → ties break by id). Reassigned on every restart.
  Map<String, int>? _priority;

  /// The [_steps] value at which the current restart attempt gives up. Equals
  /// [_budgetEnd] in the deterministic path (a single attempt spanning the
  /// whole budget), so the cutoff check below collapses to the budget check.
  int _attemptDeadline = kCostInfinity;

  /// The [_steps] value at which the current search/optimise pass runs out of
  /// budget. Single-solve mode: [maxSteps] for the whole run. [multiSolution]
  /// mode: re-armed to `_steps + maxSteps` at every round start, making
  /// [maxSteps] a **per-round** budget while [_steps] stays cumulative (so the
  /// progress ticker and the cooperative yield cadence keep advancing
  /// monotonically across rounds).
  int _budgetEnd = kCostInfinity;

  /// Set true when [_search] returned false because it hit [_attemptDeadline]
  /// or [_budgetEnd] (→ restart / next round) rather than exhausting the whole
  /// tree (→ proven infeasible).
  bool _cutoff = false;

  /// Set by [_searchWithRestartsGen] when an attempt exhausted the **full**
  /// search tree without a solution — a sound infeasibility proof (traversal
  /// order can't change the leaf set), unlike a budget/cutoff abandonment.
  /// The multi-solution drivers stop re-seeding only on this (or their round
  /// limits); a budget-exhausted round just moves on to a fresh seed.
  bool _provenInfeasible = false;

  /// Set by [_optimizeGen] when it returns early on the plateau or the step
  /// budget — the pass was *abandoned*, not exhausted. Reset before each
  /// top-level optimise; still false afterwards = the tree was fully explored
  /// and [_best] is the proven global optimum (see [onProvenOptimal]).
  bool _optimizeCutoff = false;

  /// [onProvenOptimal] is fired at most once per solve (every later exhausted
  /// round would just re-prove the same optimum).
  bool _optimalReported = false;

  /// Fire [onProvenOptimal] after a clean (uncut) optimise pass that holds a
  /// plan — once per solve.
  void _reportProvenOptimal() {
    if (_optimizeCutoff || _best == null || _optimalReported) return;
    _optimalReported = true;
    onProvenOptimal?.call(_bestCost);
  }

  int _steps = 0;

  /// Set true by [_searchGen] when it reaches a complete assignment — replaces
  /// the old `bool` return now that the feasibility search is a generator. (The
  /// cooperative-yield cadence `yieldEvery` and the [solve]/[solveCooperatively]
  /// drivers live in the [CooperativeSearch] mixin — this class only writes the
  /// pause points and the result.)
  bool _found = false;

  /// The feasible assignment [_searchWithRestartsGen] produced (null = none);
  /// replaces that method's old return value.
  Map<String, SlotCoord>? _foundAssignment;

  /// Outcome of the current [_solveGen] run, read back by [solve] /
  /// [solveCooperatively] once the generator drains.
  SolverResult? _result;

  /// Diagnostic: the most units ever simultaneously placed across the whole
  /// solve (peak search depth). `_deepest == units.length` would mean a complete
  /// plan was reached. Lets a probe tell "almost solved, restart will help"
  /// (heavy-tailed) from "stuck early" (structurally hard).
  int _deepest = 0;
  int get deepestPlaced => _deepest;

  /// Fire [onProgress] when the step counter crosses a [progressEvery] boundary.
  /// Reports the best cost across **all** rounds — [_bestCost] is round-local
  /// in multi-solution mode and would flicker back to "no solution" while a
  /// fresh seed is still searching.
  void _tickProgress() {
    final cb = onProgress;
    if (cb != null && _steps % progressEvery == 0) {
      cb(_steps, _bestCost < _globalBestCost ? _bestCost : _globalBestCost);
    }
  }

  /// Incumbent for the optimisation pass (§3.4): best complete assignment found
  /// so far and its objective cost. Unused on the feasibility-only path.
  Map<String, SlotCoord>? _best;
  int _bestCost = _infinity;
  // Web-safe literal via [kCostInfinity] — `1 << 62` is 0 under dart2js.
  static const _infinity = kCostInfinity;

  /// Solve synchronously (native / tests / in-isolate) — full speed, no pausing.
  SolverResult solve(SolverInput input) => solveDrained(input);

  /// Cooperative variant for the single-threaded web path (CLAUDE.md
  /// §"Automatic plan generation" — no `Isolate.spawn` there): runs the **same**
  /// search as [solve] but `await`s [onYield] roughly every [yieldEvery] steps,
  /// so the browser event loop gets a turn — it repaints and the progress ticker
  /// + streamed incumbents surface live instead of after a multi-second freeze.
  /// The result and every callback are identical to [solve]; only the pacing
  /// differs. [onYield] may throw to abort. Not used on native. See the
  /// [CooperativeSearch] mixin for the drain/pump machinery.
  Future<SolverResult> solveCooperatively(
    SolverInput input, {
    required Future<void> Function() onYield,
    int yieldEvery = 8000,
  }) =>
      solveCooperativelyPumped(input, onYield: onYield, yieldEvery: yieldEvery);

  /// [CooperativeSearch] hook: the whole search as a step-yielding generator.
  @override
  Iterable<void> searchSteps(SolverInput input) => _solveGen(input);

  /// [CooperativeSearch] hook: the outcome of the last drained/pumped run.
  @override
  SolverResult resultOfLastRun() => _result ?? const SolverResult.infeasible();

  /// The whole solve as a step-yielding generator (the [searchSteps] body). It
  /// writes the outcome into [_result]; the `yield`s carry no value — they are
  /// cooperative pause points fired every `yieldEvery` steps (see
  /// [CooperativeSearch]), so with yielding disabled the generator produces
  /// nothing and runs like a plain recursive solve.
  Iterable<void> _solveGen(SolverInput input) sync* {
    _result = null;
    _steps = 0;
    _budgetEnd = maxSteps; // single-solve default; re-armed per round in multi
    _provenInfeasible = false;
    _optimalReported = false;
    _seenSignatures.clear();
    _globalBest = null;
    _globalBestCost = _infinity;
    _deepest = 0;
    _lastImprovementStep = 0;

    // Resources blocked per slot by fixed obstacles. Klassen block their slot
    // unconditionally (one unit per class-slot); teacher/room blocks carry the
    // obstacle's attribute footprint so a time-disjoint unit may still use the
    // slot (see [footprintsTimeDisjoint]).
    final blockedKlassen = <SlotCoord, Set<String>>{};
    final teacherObstacles = <SlotCoord, Map<String, List<AttributeFootprint>>>{};
    final roomObstacles = <SlotCoord, Map<String, List<AttributeFootprint>>>{};
    for (final o in input.obstacles) {
      (blockedKlassen[o.coord] ??= {}).add(o.klasseId);
      ((teacherObstacles[o.coord] ??= {})[o.teacherId] ??= []).add(o.footprint);
      if (o.roomId != null) {
        ((roomObstacles[o.coord] ??= {})[o.roomId!] ??= []).add(o.footprint);
      }
    }

    final allSlots = input.allSlots();

    // Initial domain of each unit: every grid slot not blocked by an obstacle,
    // then narrowed by each prompt-derived constraint's unary filter (§3.3).
    final domains = <String, List<SlotCoord>>{};
    final unitsById = <String, PlacementUnit>{};
    for (final u in input.units) {
      unitsById[u.id] = u;
      Iterable<SlotCoord> domain = [
        for (final c in allSlots)
          if (!_obstacleConflict(
            u,
            c,
            blockedKlassen,
            teacherObstacles,
            roomObstacles,
          ))
            c,
      ];
      for (final constraint in input.constraints) {
        domain = constraint.allowedFor(u, domain);
      }
      final domainList = domain.toList();
      if (domainList.isEmpty) {
        _result = const SolverResult.infeasible(); // dead on arrival
        return;
      }
      domains[u.id] = domainList;
    }

    // Index the propagating constraints by the unit ids that trigger them.
    _propagators = <String, List<PlanConstraint>>{};
    for (final con in input.constraints) {
      for (final uid in con.propagatesFor) {
        (_propagators[uid] ??= <PlanConstraint>[]).add(con);
      }
    }

    // No objective → the first feasible plan is the answer; in multi-solution
    // mode keep finding *distinct* feasible plans (all equally valid).
    if (input.softConstraints.isEmpty) {
      yield* _feasibilityDriverGen(unitsById, domains, input.constraints);
      return;
    }

    // Objective present → branch-and-bound for the lowest-cost feasible plan,
    // anytime (best-so-far is returned if the step budget runs out, §3.4). In
    // multi-solution mode this repeats per re-seeded round for variety.
    yield* _objectiveDriverGen(
      unitsById,
      domains,
      input.constraints,
      input.softConstraints,
    );
  }

  /// Re-seed [_rng] for round `r` (multi-solution) so each round's randomized
  /// restarts + optimise tie-break explore a different part of the space.
  void _reseedForRound(int r) {
    _rng = Random((seed ?? defaultSeed) + r * 0x9E3779B1);
  }

  /// Arm the next multi-solution round: a fresh per-round step budget, a clean
  /// proof flag, and the [onRound] announcement. [_steps] stays cumulative
  /// (progress/yield cadence).
  void _beginRound(int round) {
    final end = _steps + maxSteps;
    _budgetEnd = end < _steps ? kCostInfinity : end; // overflow guard
    _provenInfeasible = false;
    onRound?.call(round);
  }

  /// Whether the multi-solution drivers should start another round. Null
  /// limits mean "no limit" — the endless mode ends only via a proven
  /// infeasibility or the caller stopping the pull (cancel / isolate kill).
  bool _keepSearching(int barren) {
    final barrenLimit = barrenSeedLimit;
    final distinctCap = maxDistinctSolutions;
    return (barrenLimit == null || barren < barrenLimit) &&
        (distinctCap == null || _seenSignatures.length < distinctCap);
  }

  /// A fresh per-round unit ranking (from the round's [_rng]) used to randomise
  /// both the MRV tie-break in the optimise and — via [_priority] — the search,
  /// so re-seeded rounds land on *different* good plans instead of re-deriving
  /// the same optimum.
  Map<String, int> _shufflePriority(Map<String, PlacementUnit> unitsById) {
    final ids = unitsById.keys.toList()..shuffle(_rng);
    return {for (var i = 0; i < ids.length; i++) ids[i]: i};
  }

  /// A stable signature of a complete assignment, for multi-solution dedup.
  String _signatureOf(Map<String, SlotCoord> a) {
    final keys = a.keys.toList()..sort();
    return [for (final k in keys) '$k:${a[k]!.day},${a[k]!.slot}'].join(';');
  }

  /// Feasibility-only driver: single first-feasible (legacy) or, in
  /// [multiSolution] mode, a stream of distinct feasible plans (cost 0 — nothing
  /// to optimise) until the budget or [barrenSeedLimit] barren rounds.
  Iterable<void> _feasibilityDriverGen(
    Map<String, PlacementUnit> unitsById,
    Map<String, List<SlotCoord>> domains,
    List<PlanConstraint> constraints,
  ) sync* {
    if (!multiSolution) {
      yield* _searchWithRestartsGen(unitsById, domains, constraints);
      _result = _foundAssignment != null
          ? SolverResult.feasible(Map.unmodifiable(_foundAssignment!))
          : const SolverResult.infeasible();
      return;
    }
    var barren = 0;
    for (var round = 0; _keepSearching(barren); round++) {
      _reseedForRound(round);
      _beginRound(round);
      yield* _searchWithRestartsGen(unitsById, domains, constraints);
      final found = _foundAssignment;
      if (found == null) {
        if (_provenInfeasible) break; // definitive — no seed can change it
        barren++; // round budget out with nothing new → fresh seed
        continue;
      }
      if (_seenSignatures.add(_signatureOf(found))) {
        barren = 0;
        _globalBest ??= Map.of(found);
        onIncumbent?.call(0, Map.of(found));
      } else {
        barren++;
      }
    }
    _result = _globalBest != null
        ? SolverResult.feasible(Map.unmodifiable(_globalBest!))
        : const SolverResult.infeasible();
  }

  /// Objective driver. Single optimise (legacy) or, in [multiSolution] mode, a
  /// stream of distinct optimised plans: each round re-seeds, gets a fresh
  /// [maxSteps] budget, finds a feasibility seed, then optimises it (with a
  /// randomised tie-break, [optimizePlateauSteps] cutting the round off) —
  /// every strictly-improving plan within a round and every distinct plan
  /// across rounds is streamed via [onIncumbent]. Stops only on a **proven**
  /// infeasibility or the round limits (when set — see [_keepSearching]); a
  /// budget-exhausted round re-seeds and keeps searching.
  ///
  /// **Feasibility-first seed** (both modes): find *some* valid plan with the
  /// plain search before optimising. The cost-ordered branch-and-bound can burn
  /// the whole budget without completing one plan — its cheapest-first ordering
  /// fights completion-checked constraints (NoGaps, MaxGapsPerDay judge only
  /// fully-placed resources), and "budget exhausted with no incumbent" reads as
  /// infeasible. The seed becomes the round's first incumbent, so optimisation
  /// only improves on it.
  Iterable<void> _objectiveDriverGen(
    Map<String, PlacementUnit> unitsById,
    Map<String, List<SlotCoord>> domains,
    List<PlanConstraint> constraints,
    List<SoftConstraint> soft,
  ) sync* {
    if (!multiSolution) {
      _best = null;
      _bestCost = _infinity;
      yield* _searchWithRestartsGen(unitsById, domains, constraints);
      final seed = _foundAssignment;
      if (seed != null) {
        _bestCost = _completeCost(seed, soft, unitsById);
        _best = Map.of(seed);
        _lastImprovementStep = _steps;
        onIncumbent?.call(_bestCost, Map.of(seed));
      }
      // Optimise deterministically from the seed over the whole remaining
      // budget; clear the per-attempt restart state so a stale deadline can't
      // cut it off.
      _priority = null;
      _attemptDeadline = _budgetEnd;
      _optimizeCutoff = false;
      yield* _optimizeGen(unitsById, domains, <String, SlotCoord>{},
          constraints, soft, 0);
      _reportProvenOptimal();
      _result = _best != null
          ? SolverResult.feasible(Map.unmodifiable(_best!))
          : const SolverResult.infeasible();
      return;
    }

    var barren = 0;
    for (var round = 0; _keepSearching(barren); round++) {
      _reseedForRound(round);
      _beginRound(round);
      _best = null;
      _bestCost = _infinity;
      yield* _searchWithRestartsGen(unitsById, domains, constraints);
      final seed = _foundAssignment;
      if (seed == null) {
        if (_provenInfeasible) break; // definitive — no seed can change it
        barren++; // round budget out with no seed → try a fresh one
        continue;
      }
      _bestCost = _completeCost(seed, soft, unitsById);
      _best = Map.of(seed);
      _lastImprovementStep = _steps;
      onIncumbent?.call(_bestCost, Map.of(seed)); // rough seed → preview opens
      // Randomise the optimise tie-break for this round so it converges to a
      // *different* good plan; the plateau cuts it off so we don't grind to the
      // single global optimum every round.
      _priority = _shufflePriority(unitsById);
      _attemptDeadline = _budgetEnd;
      _optimizeCutoff = false;
      yield* _optimizeGen(unitsById, domains, <String, SlotCoord>{},
          constraints, soft, 0);
      _reportProvenOptimal();
      final roundBest = _best!;
      if (_seenSignatures.add(_signatureOf(roundBest))) {
        barren = 0;
      } else {
        barren++;
      }
      if (_bestCost < _globalBestCost) {
        _globalBestCost = _bestCost;
        _globalBest = Map.of(roundBest);
      }
    }
    _result = _globalBest != null
        ? SolverResult.feasible(Map.unmodifiable(_globalBest!))
        : const SolverResult.infeasible();
  }

  bool _obstacleConflict(
    PlacementUnit u,
    SlotCoord c,
    Map<SlotCoord, Set<String>> blockedKlassen,
    Map<SlotCoord, Map<String, List<AttributeFootprint>>> teacherObstacles,
    Map<SlotCoord, Map<String, List<AttributeFootprint>>> roomObstacles,
  ) {
    final k = blockedKlassen[c];
    if (k != null && u.klasseIds.any(k.contains)) return true;
    final t = teacherObstacles[c];
    final r = roomObstacles[c];
    if (t == null && r == null) return false;
    for (final m in u.members) {
      final tFps = t?[m.teacherId];
      if (tFps != null &&
          tFps.any((fp) => !footprintsTimeDisjoint(m.footprint, fp))) {
        return true;
      }
      final roomId = m.roomId;
      if (roomId != null) {
        final rFps = r?[roomId];
        if (rFps != null &&
            rFps.any((fp) => !footprintsTimeDisjoint(m.footprint, fp))) {
          return true;
        }
      }
    }
    return false;
  }

  /// Recursive backtracking, as a step-yielding generator. [domains] holds the
  /// live (forward-checked) domain of every *unassigned* unit; assigned units
  /// are removed from it. Signals success by setting [_found] (instead of the
  /// old `bool` return) so the `yield*` chain can unwind cleanly; every caller
  /// checks `_found` right after delegating.
  Iterable<void> _searchGen(
    Map<String, PlacementUnit> unitsById,
    Map<String, List<SlotCoord>> domains,
    Map<String, SlotCoord> assignment,
    List<PlanConstraint> constraints,
  ) sync* {
    if (domains.isEmpty) {
      _found = true; // all units placed
      return;
    }

    // MRV: choose the unassigned unit with the smallest domain. Ties break by a
    // per-attempt random ranking when seeded (so restarts explore different
    // orderings), else by id for a deterministic descent.
    String? chosen;
    var best = 1000000000; // any real domain size is far smaller
    final pri = _priority;
    for (final entry in domains.entries) {
      final n = entry.value.length;
      final tieBetter =
          chosen == null ||
          (pri != null
              ? pri[entry.key]! < pri[chosen]!
              : entry.key.compareTo(chosen) < 0);
      if (n < best || (n == best && tieBetter)) {
        best = n;
        chosen = entry.key;
      }
    }
    final unit = unitsById[chosen]!;
    // Value ordering stays the deterministic domain order (day-major = low slots
    // first), which is what satisfies startsAtFirstSlot / noGaps cheaply.
    // Restart diversification comes from the *variable* tie-break, not the value
    // order — shuffling slots randomly fights the structural constraints.
    final candidates = domains[chosen]!;

    if (assignment.length > _deepest) _deepest = assignment.length;
    for (final coord in candidates) {
      if (++_steps > _budgetEnd) {
        _cutoff = true; // budget out — an abandonment, never a proof
        return;
      }
      if (_steps > _attemptDeadline) {
        _cutoff = true; // hit this restart's cap → abandon and retry
        return;
      }
      _tickProgress();
      if (_steps % yieldEvery == 0) yield null; // cooperative pause point

      // Tentatively assign.
      assignment[chosen!] = coord;

      // Prompt-derived constraints (§3.3): reject the placement if the partial
      // assignment now violates any of them.
      if (!_constraintsPermit(constraints, assignment, unitsById)) {
        assignment.remove(chosen);
        continue;
      }

      // Forward check: every *other* unassigned unit that shares a resource with
      // `unit` loses exactly `coord` from its domain.
      final pruned = <String, List<SlotCoord>>{};
      var dead = false;
      for (final entry in domains.entries) {
        if (entry.key == chosen) continue;
        final other = unitsById[entry.key]!;
        if (unit.conflictsWith(other) && entry.value.contains(coord)) {
          final reduced = [
            for (final c in entry.value)
              if (c != coord) c,
          ];
          if (reduced.isEmpty) {
            dead = true;
            break;
          }
          pruned[entry.key] = reduced;
        }
      }

      if (!dead) {
        // Build the child domain map: chosen removed, conflicting units pruned.
        final child = <String, List<SlotCoord>>{};
        for (final entry in domains.entries) {
          if (entry.key == chosen) continue;
          child[entry.key] = pruned[entry.key] ?? entry.value;
        }
        if (_propagate(child, chosen, coord)) {
          yield* _searchGen(unitsById, child, assignment, constraints);
          if (_found) return; // solution found deeper → unwind, keep assignment
        }
      }

      assignment.remove(chosen);
    }
  }

  /// Apply every propagating constraint triggered by placing [placed] at
  /// [coord], tightening its coupled partners' domains in [child] *in place*.
  /// Returns false when a partner's domain empties (dead branch). Cheap: only
  /// constraints that opt in via `propagatesFor` are consulted, and each touches
  /// only its few co-members (e.g. a Doppelstunde pair).
  bool _propagate(
    Map<String, List<SlotCoord>> child,
    String placed,
    SlotCoord coord,
  ) {
    final cons = _propagators[placed];
    if (cons == null) return true;
    for (final con in cons) {
      for (final targetId in con.propagatesFor) {
        if (targetId == placed) continue;
        final dom = child[targetId];
        if (dom == null) continue; // already assigned or not in play
        final restricted = con.propagate(placed, coord, targetId, dom).toList();
        if (restricted.length == dom.length) continue; // nothing pruned
        if (restricted.isEmpty) return false; // dead branch
        child[targetId] = restricted;
      }
    }
    return true;
  }

  /// Find one feasible complete assignment — the seed used by both the
  /// feasibility path and the branch-and-bound pass. With [seed] set, runs
  /// randomized Luby restarts that share the global [maxSteps] budget; each
  /// attempt reshuffles the ordering and is cut off after `restartUnit *
  /// luby(attempt)` steps, so an unlucky descent is abandoned instead of eating
  /// the whole budget. Without [seed], a single deterministic descent (legacy).
  ///
  /// Writes the result into [_foundAssignment] (null on proven infeasibility
  /// *or* budget exhaustion). The two null cases are told apart by
  /// [_provenInfeasible] — a full-tree exhaustion sets it (a sound proof), a
  /// budget/cutoff abandonment doesn't, so the multi-solution drivers know
  /// whether to stop or to re-seed. A generator so it can forward the search's
  /// cooperative `yield`s via `yield*`.
  Iterable<void> _searchWithRestartsGen(
    Map<String, PlacementUnit> unitsById,
    Map<String, List<SlotCoord>> domains,
    List<PlanConstraint> constraints,
  ) sync* {
    final rng = _rng;
    if (rng == null) {
      _priority = null;
      _cutoff = false;
      _attemptDeadline = _budgetEnd;
      final assignment = <String, SlotCoord>{};
      _found = false;
      yield* _searchGen(unitsById, domains, assignment, constraints);
      _foundAssignment = _found ? assignment : null;
      if (!_found && !_cutoff) _provenInfeasible = true;
      return;
    }
    final ids = unitsById.keys.toList();
    for (var attempt = 1; _steps < _budgetEnd; attempt++) {
      ids.shuffle(rng);
      _priority = {for (var i = 0; i < ids.length; i++) ids[i]: i};
      _cutoff = false;
      final deadline = _steps + restartUnit * _luby(attempt);
      _attemptDeadline = (deadline < 0 || deadline > _budgetEnd)
          ? _budgetEnd
          : deadline;
      final assignment = <String, SlotCoord>{};
      _found = false;
      yield* _searchGen(unitsById, domains, assignment, constraints);
      if (_found) {
        _foundAssignment = assignment;
        return;
      }
      // A full-tree exhaustion within the cap proves infeasibility (traversal
      // order can't change the leaf set); only a cap cutoff warrants a retry.
      if (!_cutoff) {
        _provenInfeasible = true;
        _foundAssignment = null;
        return;
      }
    }
    _foundAssignment = null; // budget out — not a proof
  }

  /// i-th term (i ≥ 1) of the Luby sequence 1,1,2,1,1,2,4,1,1,2,1,1,2,4,8,… —
  /// the provably good universal restart schedule (Luby, Sinclair, Zuckerman
  /// 1993). Small terms dominate, so most restarts are cheap and only
  /// occasionally does an attempt get a long budget to finish a hard descent.
  static int _luby(int i) {
    // Plain arithmetic on purpose (no bit ops in web-compiled code —
    // CLAUDE.md §Solver): p = 2^k, halfP = 2^(k-1).
    var p = 2;
    while (p - 1 < i) {
      p *= 2;
    }
    final halfP = p ~/ 2;
    if (i == p - 1) return halfP;
    return _luby(i - halfP + 1);
  }

  bool _constraintsPermit(
    List<PlanConstraint> constraints,
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
  ) {
    for (final constraint in constraints) {
      if (!constraint.permits(assignment, unitsById)) return false;
    }
    return true;
  }

  /// Branch-and-bound optimisation (§3.4), as a step-yielding generator. Same
  /// backtracking skeleton as [_searchGen] (MRV, hard-constraint permits,
  /// forward checking) but instead of returning the first feasible plan it
  /// explores for the **lowest total objective** ([_best]/[_bestCost]), pruning
  /// by the sound lower bound that additive soft costs give: a partial
  /// assignment's cost can only grow, so once `costSoFar + thisPlacement >=
  /// _bestCost` no completion can beat the incumbent. Candidates are tried
  /// cheapest-first, so the first feasible plan already tightens the bound and
  /// later cheaper-than-incumbent branches are rare. [costSoFar] is the summed
  /// objective of the units in [assignment].
  Iterable<void> _optimizeGen(
    Map<String, PlacementUnit> unitsById,
    Map<String, List<SlotCoord>> domains,
    Map<String, SlotCoord> assignment,
    List<PlanConstraint> constraints,
    List<SoftConstraint> soft,
    int costSoFar,
  ) sync* {
    if (domains.isEmpty) {
      // Complete assignment. Cheapest-first ordering can't guarantee the *first*
      // complete plan is optimal, so record and keep searching for better.
      if (costSoFar < _bestCost) {
        _bestCost = costSoFar;
        _best = Map.of(assignment);
        _lastImprovementStep = _steps;
        onIncumbent?.call(costSoFar, _best!);
      }
      return;
    }

    // MRV: smallest live domain. Ties break by [_priority] when set (a per-round
    // shuffle in multi-solution mode, so re-seeded rounds converge to different
    // plans), else by id for a deterministic single solve.
    String? chosen;
    var best = 1000000000; // any real domain size is far smaller
    final pri = _priority;
    for (final entry in domains.entries) {
      final n = entry.value.length;
      final tieBetter = chosen == null ||
          (pri != null
              ? pri[entry.key]! < pri[chosen]!
              : entry.key.compareTo(chosen) < 0);
      if (n < best || (n == best && tieBetter)) {
        best = n;
        chosen = entry.key;
      }
    }
    final unit = unitsById[chosen]!;

    // Value ordering: cheapest slot first (tie-break by coord), so the bound
    // tightens fast and the bound-break below is valid (costs are ascending).
    // `assignment` here holds exactly the units placed *before* `chosen` (it is
    // added at the tentative-assign below), so a marginal soft cost sees the
    // right partial state.
    final candidates = [...domains[chosen]!]
      ..sort((a, b) {
        final ca = _objectiveCost(unit, a, soft, assignment, unitsById);
        final cb = _objectiveCost(unit, b, soft, assignment, unitsById);
        return ca != cb ? ca - cb : a.compareTo(b);
      });

    for (final coord in candidates) {
      if (++_steps > _budgetEnd) {
        // Anytime: keep whatever _best we have. An abandonment, not an
        // exhaustion — no optimality proof (see [_optimizeCutoff]).
        _optimizeCutoff = true;
        return;
      }
      // Plateau cutoff: once we already hold a plan, stop polishing after a
      // stretch with no improvement — the seed is a valid plan, so this only
      // trims wasted optimisation time, never feasibility.
      final plateau = optimizePlateauSteps;
      if (plateau != null &&
          _best != null &&
          _steps - _lastImprovementStep > plateau) {
        _optimizeCutoff = true;
        return;
      }
      _tickProgress();
      if (_steps % yieldEvery == 0) yield null; // cooperative pause point

      final addCost = _objectiveCost(unit, coord, soft, assignment, unitsById);
      // Candidates are sorted ascending by addCost, so once one can't beat the
      // incumbent neither can any later one — stop scanning this unit.
      if (costSoFar + addCost >= _bestCost) break;

      assignment[chosen!] = coord;
      if (!_constraintsPermit(constraints, assignment, unitsById)) {
        assignment.remove(chosen);
        continue;
      }

      final pruned = <String, List<SlotCoord>>{};
      var dead = false;
      for (final entry in domains.entries) {
        if (entry.key == chosen) continue;
        final other = unitsById[entry.key]!;
        if (unit.conflictsWith(other) && entry.value.contains(coord)) {
          final reduced = [
            for (final c in entry.value)
              if (c != coord) c,
          ];
          if (reduced.isEmpty) {
            dead = true;
            break;
          }
          pruned[entry.key] = reduced;
        }
      }

      if (!dead) {
        final child = <String, List<SlotCoord>>{};
        for (final entry in domains.entries) {
          if (entry.key == chosen) continue;
          child[entry.key] = pruned[entry.key] ?? entry.value;
        }
        if (_propagate(child, chosen, coord)) {
          yield* _optimizeGen(
            unitsById,
            child,
            assignment,
            constraints,
            soft,
            costSoFar + addCost,
          );
        }
      }

      assignment.remove(chosen);
    }
  }

  /// Total objective of a [complete] assignment, replaying the placements in
  /// sorted-id order so marginal costs see a consistent "already placed" set.
  /// Every shipped soft constraint's marginal counts per-day set sizes, so the
  /// replay order doesn't change the sum — any deterministic order is exact.
  int _completeCost(
    Map<String, SlotCoord> complete,
    List<SoftConstraint> soft,
    Map<String, PlacementUnit> unitsById,
  ) {
    final placed = <String, SlotCoord>{};
    var total = 0;
    for (final id in complete.keys.toList()..sort()) {
      final coord = complete[id]!;
      total += _objectiveCost(unitsById[id]!, coord, soft, placed, unitsById);
      placed[id] = coord;
    }
    return total;
  }

  /// Summed soft-constraint penalty for placing [unit] at [coord], given the
  /// units already placed ([assignment]/[unitsById]) for marginal costs.
  int _objectiveCost(
    PlacementUnit unit,
    SlotCoord coord,
    List<SoftConstraint> soft,
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
  ) {
    var c = 0;
    for (final s in soft) {
      c += s.costFor(unit, coord, assignment, unitsById);
    }
    return c;
  }

  /// Per-soft-constraint cost of a [complete] assignment — the breakdown behind
  /// the preview's quality detail (which soft goals a plan reaches well vs
  /// softly). Replays placements in sorted-id order like [_completeCost] so the
  /// marginal costs see a consistent already-placed set, and keys by each
  /// constraint's `label` (constraints sharing a label sum together). The sum of
  /// the returned values equals the plan's total cost.
  static Map<String, int> perConstraintCost(
    Map<String, SlotCoord> complete,
    List<SoftConstraint> soft,
    Map<String, PlacementUnit> unitsById,
  ) {
    final placed = <String, SlotCoord>{};
    final out = <String, int>{for (final s in soft) s.label: 0};
    for (final id in complete.keys.toList()..sort()) {
      final coord = complete[id]!;
      final unit = unitsById[id]!;
      for (final s in soft) {
        out[s.label] = out[s.label]! + s.costFor(unit, coord, placed, unitsById);
      }
      placed[id] = coord;
    }
    return out;
  }
}
