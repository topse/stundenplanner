import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:uuid/uuid.dart';

import '../models/preplan_blueprint.dart';
import '../models/stunde.dart';
import '../wall/preplan_model.dart';
import '../wall/timetable_data_model.dart';
import 'blueprint_solver_adapter.dart';
import 'llm/constraint_compiler.dart';
import 'llm/constraint_spec.dart';
import 'llm/constraint_translator.dart';
import 'llm/llm_config_service.dart';
import 'llm/llm_provider.dart';
import 'llm/edit_spec.dart';
import 'plan_request.dart';
import 'plan_solve_isolate.dart';
import 'solver/plan_constraints.dart';
import 'solver/soft_constraints.dart';
import 'solver/solver_portfolio.dart';
import 'solver/timetable_model.dart';
import 'solver/timetable_solver.dart';

final _log = Logger('Planner.PlanGenerationService');

/// `bestCost` sentinel the solver reports before any feasible plan is found
/// (mirrors `TimetableSolver._infinity`); above it there is no incumbent yet.
const _noIncumbentCost = kNoIncumbentCost;

/// Per-trial step budget for [analyzeInfeasibilityInIsolate]. Far below the full
/// solve budget: a *feasible* trial (one that removed the culprit rule) can be
/// heavy-tail-hard — unsolvable within any practical budget — so it times out
/// and looks infeasible. Bounding each trial keeps progress advancing (one
/// tick per constraint) instead of one trial swallowing the whole search; the
/// user drives how long the search may run via the cancellable progress dialog.
const _analysisMaxSteps = 80000;

/// Top-level so it can run in a background isolate via [compute] (the chat-edit
/// re-solve path). On desktop this keeps the search off the UI thread; on
/// Flutter web `compute` runs in the same isolate (no web-worker offload yet),
/// which is acceptable for the small single-school instances we target.
///
/// Uses a **sequential** seed portfolio (a few seeds, shared budget) for the
/// same reliability as the generate path — the whole compute already runs in one
/// isolate, so we can't parallelise here, but a chat edit re-solves a mostly
/// already-placed plan and lands fast, so a couple of extra seeds are cheap
/// insurance against an unlucky one.
SolverResult solvePlanInIsolate(SolverInput input) => solvePortfolio(
  input,
  seeds: portfolioSeeds(3),
  maxStepsPerSeed: TimetableSolver.defaultMaxSteps ~/ 3,
  optimizePlateauSteps: TimetableSolver.defaultOptimizePlateau,
);

/// Top-level isolate entry for infeasibility analysis (§3.5). Given an
/// **infeasible** [input], returns the German labels of a **minimal subset of
/// its prompt-derived constraints** whose removal restores feasibility — i.e.
/// the rules that conflict. Returns an empty list when the infeasibility is
/// *structural* (still infeasible with no prompt constraints, or there were
/// none) — that's an over-subscription the planner can't fix by relaxing a
/// rule, so the caller falls back to the generic message.
///
/// Deletion-based minimal-conflict search: drop each constraint that isn't
/// needed to keep the problem infeasible; every constraint left is necessary.
/// O(constraints) solves.
///
/// **Bounded, seeded deletion search.** Each trial is a seeded solve (randomized
/// restarts, not the legacy deterministic descent), and the whole search is
/// hard-capped at [_analysisTimeCap]. The bounds matter because a trial that
/// removed the *culprit* rule is a genuinely feasible problem that can be
/// heavy-tail-hard: the solver can't find its plan within budget, so the trial
/// times out and reads as infeasible. Un-bounded, O(constraints) such timeouts
/// froze "Konflikt wird analysiert…" for minutes (real report,
/// `etechnik_solver_bug_test.dart` — a room over-subscribed by a
/// `roomAvailability` rule). On cap-hit we return an **empty** core (→ the
/// caller's generic "kein gültiger Plan" message) rather than the partially
/// deleted `core`, which may already have dropped the true culprit and would
/// name the wrong rules. The common over-subscription case is caught *before*
/// this search by the cheap [capacityInfeasibility] necessary-condition check,
/// which names the culprit precisely without any solve.
///
/// [onProgress] reports `(done, total)` after every constraint tested, so the
/// caller can show a determinate bar. There is no wall-clock cap: a heavy-tail
/// instance is handled by the user — [analyzeInfeasibilityWithProgress] runs
/// this off-thread behind a cancellable dialog (wait or abort) rather than
/// silently giving up.
Future<List<String>> analyzeInfeasibilityInIsolate(
  SolverInput input, {
  void Function(int done, int total)? onProgress,
}) => _deletionSearch(
  input,
  (cs) => TimetableSolver(
    maxSteps: _analysisMaxSteps,
    seed: TimetableSolver.defaultSeed,
  ).solve(_withConstraints(input, cs)).feasible,
  onProgress: onProgress,
);

/// The deletion-based minimal-conflict loop shared by the synchronous
/// (spawned-isolate / `compute`) path and the cooperative web path — the trial
/// runner is injected so the loop itself is written once (sync trials complete
/// their `FutureOr` immediately; the web runner awaits a yielding solve).
Future<List<String>> _deletionSearch(
  SolverInput input,
  FutureOr<bool> Function(List<PlanConstraint> cs) feasibleWith, {
  void Function(int done, int total)? onProgress,
}) async {
  if (input.constraints.isEmpty) return const [];
  // If even the hard-only problem can't be solved, the rules aren't the cause.
  if (!await feasibleWith(const [])) return const [];
  final all = [...input.constraints];
  final total = all.length;
  var core = all;
  var done = 0;
  for (final c in all) {
    onProgress?.call(done, total);
    final trial = [
      for (final x in core)
        if (!identical(x, c)) x,
    ];
    if (!await feasibleWith(trial)) {
      core = trial; // c not needed for infeasibility
    }
    done++;
  }
  onProgress?.call(done, total);
  // Dedupe: one rule can compile to many constraints sharing a label (the
  // "Fixierte Stunden" rule emits one PinSlot per locked lesson) — the relax
  // dialog should name it once.
  final seen = <String>{};
  return [
    for (final c in core)
      if (seen.add(c.label)) c.label,
  ];
}

/// Thrown out of the cooperative trial solves when [AnalyzeCancelToken] fires,
/// so the web deletion search stops between solver steps.
class _AnalysisCancelled implements Exception {
  const _AnalysisCancelled();
}

/// Web variant of the deletion search: each trial solve runs **cooperatively**
/// (yields to the browser event loop every few thousand steps), so the tab
/// keeps painting, [onProgress] surfaces live, and [cancelToken] aborts
/// between steps (→ completes with null). The old `compute` fallback ran the
/// whole search synchronously on the web main isolate — a minutes-long frozen
/// tab that the browser killed with its "slow script" timeout (THEMENSPEICHER
/// web-freeze report).
Future<List<String>?> analyzeInfeasibilityCooperatively(
  SolverInput input, {
  void Function(int done, int total)? onProgress,
  AnalyzeCancelToken? cancelToken,
  int yieldEvery = 2500,
}) async {
  var cancelled = false;
  cancelToken?._attach(() => cancelled = true);
  try {
    return await _deletionSearch(
      input,
      (cs) async =>
          (await TimetableSolver(
                maxSteps: _analysisMaxSteps,
                seed: TimetableSolver.defaultSeed,
              ).solveCooperatively(
                _withConstraints(input, cs),
                yieldEvery: yieldEvery,
                onYield: () {
                  if (cancelled) throw const _AnalysisCancelled();
                  // A macrotask (not a microtask) is what lets the browser paint.
                  return Future<void>.delayed(Duration.zero);
                },
              ))
              .feasible,
      onProgress: onProgress,
    );
  } on _AnalysisCancelled {
    return null; // aborted by the user
  }
}

/// Cancel handle for a running [analyzeInfeasibilityWithProgress] — on native
/// it kills the analysis isolate, on web the cooperative deletion search
/// checks it between solver steps.
class AnalyzeCancelToken {
  void Function()? _doCancel;
  var _cancelled = false;

  /// Abort the analysis: the pending future completes with `null`.
  void cancel() {
    _cancelled = true;
    _doCancel?.call();
  }

  void _attach(void Function() doCancel) {
    _doCancel = doCancel;
    if (_cancelled) doCancel();
  }
}

/// Spawned-isolate entry: run the deletion search, streaming `[done, total]`
/// heartbeats and finally the `List<String>` labels (empty on any failure).
Future<void> _analyzeEntry((SendPort, SolverInput) message) async {
  final (sendPort, input) = message;
  try {
    final labels = await analyzeInfeasibilityInIsolate(
      input,
      onProgress: (done, total) => sendPort.send(<int>[done, total]),
    );
    sendPort.send(<String>[...labels]);
  } catch (_) {
    sendPort.send(<String>[]);
  }
}

/// Run [analyzeInfeasibilityInIsolate] off the UI thread with live
/// `(done, total)` progress and cancellation. Completes with the conflicting
/// rule labels, or **null** when the user aborts via [cancelToken]. Web has no
/// `Isolate.spawn`, so it runs the **cooperative** deletion search on the main
/// isolate instead ([analyzeInfeasibilityCooperatively]) — same progress and
/// cancel contract, paced so the tab never freezes.
Future<List<String>?> analyzeInfeasibilityWithProgress(
  SolverInput input, {
  void Function(int done, int total)? onProgress,
  AnalyzeCancelToken? cancelToken,
}) async {
  if (kIsWeb) {
    return analyzeInfeasibilityCooperatively(
      input,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  final completer = Completer<List<String>?>();
  final port = ReceivePort();
  Isolate? iso;
  void cleanup() {
    port.close();
    iso?.kill(priority: Isolate.immediate);
  }

  port.listen((msg) {
    if (msg is List<int> && msg.length == 2) {
      onProgress?.call(msg[0], msg[1]);
    } else if (!completer.isCompleted) {
      // Result labels (List<String>) or an onError payload — either way the run
      // is over; a bad payload degrades to "no core" (→ generic message).
      completer.complete(msg is List<String> ? msg : const <String>[]);
      cleanup();
    }
  });
  iso = await Isolate.spawn(_analyzeEntry, (
    port.sendPort,
    input,
  ), onError: port.sendPort);
  cancelToken?._attach(() {
    if (completer.isCompleted) return;
    completer.complete(null); // aborted by the user
    cleanup();
  });

  try {
    return await completer.future;
  } finally {
    cleanup();
  }
}

SolverInput _withConstraints(SolverInput input, List<PlanConstraint> cs) =>
    SolverInput(
      numDays: input.numDays,
      numSlots: input.numSlots,
      units: input.units,
      obstacles: input.obstacles,
      constraints: cs,
    );

/// A fast **necessary-condition** infeasibility diagnosis (no solve): a resource
/// (room / teacher / class) needed by more lessons than the active rules leave
/// slots for it can never be scheduled — two lessons sharing a resource can't
/// share a slot (pigeonhole). This is *sound* (it never false-flags a solvable
/// instance) but not complete — it only catches over-subscription, the common
/// and otherwise hard-to-pin-down cause (`etechnik_solver_bug_test.dart`: a
/// Sporthalle restricted to 4 slots but needed by 6 lessons, which the deletion
/// search can't diagnose because the minus-that-rule problem is heavy-tail-hard
/// to *prove* feasible).
///
/// Returns null when no over-subscription is found (the caller falls back to
/// [analyzeInfeasibilityInIsolate]). Otherwise [reason] is a German sentence and
/// [ruleLabels] are the domain-filter rules that shrank the resource's slots —
/// the ones worth disabling (empty when the shortfall is structural, i.e. raw
/// demand exceeds the grid regardless of rules). Slot availability is read from
/// each constraint's `allowedFor` unary filter, so it needs no per-type
/// knowledge and stays correct as new domain-filter rules are added.
({String reason, List<String> ruleLabels})? capacityInfeasibility(
  SolverInput input,
  EntityCatalog catalog,
) {
  final allSlots = input.allSlots();

  Set<SlotCoord> domainOf(PlacementUnit u, {PlanConstraint? without}) {
    Iterable<SlotCoord> d = allSlots;
    for (final c in input.constraints) {
      if (identical(c, without)) continue;
      d = c.allowedFor(u, d);
    }
    return d.toSet();
  }

  ({String reason, List<String> ruleLabels})? checkKind(
    String kindLabel,
    Set<String> Function(PlacementUnit) resourcesOf,
    bool Function(FixedAssignment, String) obstacleUses,
    String Function(String) nameOf, {
    // Footprints of a unit's members that use resource `r` — null for the
    // Klasse kind, where slot-sharing is never possible (one unit per
    // class-slot) so the pigeonhole always holds.
    List<AttributeFootprint> Function(PlacementUnit, String)? memberFootprints,
  }) {
    final byResource = <String, List<PlacementUnit>>{};
    for (final u in input.units) {
      for (final r in resourcesOf(u)) {
        (byResource[r] ??= []).add(u);
      }
    }
    for (final r in byResource.keys.toList()..sort()) {
      final demandUnits = byResource[r]!;
      final obstacleSlots = <SlotCoord>{
        for (final o in input.obstacles)
          if (obstacleUses(o, r)) o.coord,
      };

      // Soundness gate for attribute time-disjointness: the pigeonhole
      // (demand lessons > available slots) presumes no two of the resource's
      // lessons can share a slot and every obstacle slot is unusable. When a
      // unit/unit or unit/obstacle pair is time-disjoint by attributes that
      // presumption fails, so skip the resource — no diagnosis rather than a
      // false "unlösbar" (the deletion search still covers the real cases).
      if (memberFootprints != null) {
        final unitFps = [
          for (final u in demandUnits) ...memberFootprints(u, r),
        ];
        final obstacleFps = [
          for (final o in input.obstacles)
            if (obstacleUses(o, r)) o.footprint,
        ];
        var sharable = false;
        for (var i = 0; i < unitFps.length && !sharable; i++) {
          for (var j = i + 1; j < unitFps.length; j++) {
            if (footprintsTimeDisjoint(unitFps[i], unitFps[j])) {
              sharable = true;
              break;
            }
          }
          for (final ofp in obstacleFps) {
            if (footprintsTimeDisjoint(unitFps[i], ofp)) {
              sharable = true;
              break;
            }
          }
        }
        if (sharable) continue;
      }

      final avail = <SlotCoord>{};
      for (final u in demandUnits) {
        avail.addAll(domainOf(u));
      }
      avail.removeAll(obstacleSlots);
      final demand = demandUnits.length;
      if (demand <= avail.length) continue;

      // Rules whose removal actually frees more slots for this resource.
      // Deduped by label — one rule can compile to many constraints (the
      // "Fixierte Stunden" rule = one PinSlot per locked lesson).
      final responsible = <String>[];
      for (final c in input.constraints) {
        if (responsible.contains(c.label)) continue;
        final freed = <SlotCoord>{};
        for (final u in demandUnits) {
          freed.addAll(domainOf(u, without: c));
        }
        freed.removeAll(obstacleSlots);
        if (freed.length > avail.length) responsible.add(c.label);
      }
      return (
        reason:
            'Kein gültiger Plan möglich: $kindLabel „${nameOf(r)}" wird für '
            '$demand Stunden gebraucht, aber die aktiven Vorgaben lassen dafür '
            'nur ${avail.length} Zeitfenster zu.',
        ruleLabels: responsible,
      );
    }
    return null;
  }

  return checkKind(
        'Raum',
        (u) => u.roomIds,
        (o, r) => o.roomId == r,
        catalog.roomName,
        memberFootprints: (u, r) => [
          for (final m in u.members)
            if (m.roomId == r) m.footprint,
        ],
      ) ??
      checkKind(
        'Lehrkraft',
        (u) => u.teacherIds,
        (o, r) => o.teacherId == r,
        catalog.resourceName,
        memberFootprints: (u, r) => [
          for (final m in u.members)
            if (m.teacherId == r) m.footprint,
        ],
      ) ??
      checkKind(
        'Klasse',
        (u) => u.klasseIds,
        (o, r) => o.klasseId == r,
        catalog.className,
      ) ??
      teacherMinPerDayInfeasibility(input, catalog) ??
      consecutiveInfeasibility(input);
}

/// Preflight for **consecutive-run** rules (`block` / Doppelstunden /
/// `consecutive`, THEMENSPEICHER "Stunden als Block — Preflight, ob der
/// Constraint eingehalten werden kann"): a run of N lessons must occupy N
/// contiguous slots on a single day, so a run longer than [SolverInput.numSlots]
/// can never fit and the solve is provably infeasible *before* any search. A
/// pure length check — sound and instant. Names the offending rule's label so
/// the relax dialog can disable it. Runs inside [capacityInfeasibility].
({String reason, List<String> ruleLabels})? consecutiveInfeasibility(
  SolverInput input,
) {
  for (final c in input.constraints.whereType<Consecutive>()) {
    if (c.unitIds.length > input.numSlots) {
      return (
        reason:
            'Kein gültiger Plan möglich: Die Regel „${c.label}" verlangt '
            '${c.unitIds.length} Stunden direkt am Stück, aber ein Tag hat nur '
            '${input.numSlots} Stunden — ein so langer Block passt in keinen Tag.',
        ruleLabels: [c.label],
      );
    }
  }
  return null;
}

/// Preflight for the **hard** `teacherMinPerDay` rule (THEMENSPEICHER "check
/// if this is reachable"): a teacher whose plannable Stunden are too few — or
/// too diffused over days their other classes already pin — can never give
/// every used day the required minimum, so the whole solve is provably
/// infeasible before any search starts. Runs inside [capacityInfeasibility],
/// so the untilCancelled pre-check refuses to start the calculation and the
/// relax dialog can name + disable the rule.
///
/// **Sound** (never rejects a solvable instance): for every teacher it asks
/// whether *any* number `k` of unit-carrying days could work, comparing the
/// teacher's unit count `T` against
/// * the smallest possible requirement of `k` days — each used day needs
///   `max(1, min − baseLessons_d)` units (base = the teacher's obstacle
///   lessons, which count toward the day total), summed over the `k`
///   cheapest days; and
/// * the largest possible capacity of `k` days — `numSlots` minus the
///   *distinct slots* the teacher's obstacles occupy, summed over the `k`
///   roomiest days (a teacher can't teach two units in one slot).
/// Mixing the two best-case subsets is deliberately over-permissive, and a
/// teacher whose units or obstacles carry attribute footprints skips the
/// capacity side entirely (time-disjoint lessons may share a slot) — both
/// keep the check sound at the cost of missing some exotic cases (the
/// deletion search still covers those).
({String reason, List<String> ruleLabels})? teacherMinPerDayInfeasibility(
  SolverInput input,
  EntityCatalog catalog,
) {
  final rules = input.constraints.whereType<TeacherMinPerDay>().toList();
  if (rules.isEmpty) return null;

  // Distinct obstacle slots per teacher-day (capacity side) + footprint gate.
  final occupiedSlots = <String, Map<int, Set<int>>>{};
  final footprintTeachers = <String>{};
  for (final o in input.obstacles) {
    ((occupiedSlots[o.teacherId] ??= {})[o.coord.day] ??= {}).add(o.coord.slot);
    if (o.footprint.isNotEmpty) footprintTeachers.add(o.teacherId);
  }

  for (final rule in rules) {
    final totals = <String, int>{};
    for (final u in input.units) {
      for (final t in u.teacherIds) {
        if (rule.teacherId != null && t != rule.teacherId) continue;
        totals[t] = (totals[t] ?? 0) + 1;
        if (u.hasAttributeFootprints) footprintTeachers.add(t);
      }
    }
    for (final t in totals.keys.toList()..sort()) {
      final total = totals[t]!;
      if (total <= 0) continue;
      final needLow = <int>[];
      final cap = <int>[];
      for (var d = 0; d < input.numDays; d++) {
        final base = rule.baseCounts[t]?[d] ?? 0;
        final low = rule.min - base;
        needLow.add(low < 1 ? 1 : low);
        final capacity =
            input.numSlots - (occupiedSlots[t]?[d]?.length ?? 0);
        cap.add(capacity < 0 ? 0 : capacity);
      }
      needLow.sort();
      cap.sort((a, b) => b.compareTo(a));
      final skipCapacity = footprintTeachers.contains(t);
      var reachable = false;
      var minNeed = 0;
      var maxCap = 0;
      for (var k = 1; k <= input.numDays; k++) {
        minNeed += needLow[k - 1];
        maxCap += cap[k - 1];
        if (total >= minNeed && (skipCapacity || total <= maxCap)) {
          reachable = true;
          break;
        }
      }
      if (!reachable) {
        return (
          reason:
              'Kein gültiger Plan möglich: Lehrkraft „${catalog.resourceName(t)}" '
              'hat $total zu planende Stunden — die Regel „${rule.label}" ist '
              'damit auf keinem Verteilmuster erfüllbar (zu wenige Stunden '
              'insgesamt, oder die Stunden in anderen Klassen sind ungünstig '
              'über die Tage verteilt).',
          ruleLabels: [rule.label],
        );
      }
    }
  }
  return null;
}

/// Maps every **hard** solver-constraint label the active-preset rules can
/// produce back to the [ConstraintSpec](s) producing it, so the infeasibility
/// relax dialog can offer disabling exactly the rule the core names (plan.md
/// Item 1). With presets replacing the always-on model, the join is against the
/// working-set specs directly rather than persisted docs.
///
/// Labels are the join key because [analyzeInfeasibilityInIsolate] reports
/// labels. Two shapes need care:
/// * `roomAvailability` specs for the same room are **unioned** into a single
///   constraint by the compiler, whose merged label matches no single spec's —
///   they are compiled per-room *as a group* here (the same compiler path), and
///   the merged label maps to every contributing spec.
/// * Blueprint-bound specs (`consecutive` / `doppelstunden`) only emit
///   constraints when unit ids exist, so synthetic ids are supplied — the label
///   doesn't depend on the ids, and all constraints of one spec share its
///   label, so a many-constraints-per-spec rule still joins on one key.
///
/// Soft specs emit no hard constraints and never appear — correctly, since a
/// soft rule can't make a problem infeasible. [catalog] must be the same one
/// the failing solve compiled with, or the labels won't match. Spec identity is
/// by reference (no `==` override), so the returned lists hold the very
/// instances passed in — the caller relaxes by removing those instances.
Map<String, List<ConstraintSpec>> constraintSpecsByLabel(
  Iterable<ConstraintSpec> specs,
  EntityCatalog catalog,
) {
  final out = <String, List<ConstraintSpec>>{};
  void add(Iterable<PlanConstraint> hard, List<ConstraintSpec> owners) {
    for (final c in hard) {
      final list = out.putIfAbsent(c.label, () => []);
      for (final s in owners) {
        if (!list.contains(s)) list.add(s);
      }
    }
  }

  final roomGroups = <String, List<ConstraintSpec>>{};
  for (final spec in specs) {
    if (spec is RoomAvailabilitySpec && !spec.soft) {
      roomGroups.putIfAbsent(spec.roomId, () => []).add(spec);
      continue;
    }
    if (spec is FixedStundenSpec) {
      // Compiled by the request builders, not the compiler — its hard form
      // emits one PinSlot per locked lesson, all carrying the spec's constant
      // label, so mapping the label directly joins them back to this spec.
      if (!spec.soft) {
        final list = out.putIfAbsent(spec.label(catalog), () => []);
        if (!list.contains(spec)) list.add(spec);
      }
      continue;
    }
    if (spec is BlockSpec) {
      // Hard block only: it needs blueprint scopes (unavailable here) to
      // compile, but every Consecutive it emits carries the spec's catalog-only
      // label, so map it directly. A soft block emits a penalty, never a hard
      // constraint, so it can't be an infeasibility culprit and is skipped.
      if (!spec.soft) {
        final list = out.putIfAbsent(spec.label(catalog), () => []);
        if (!list.contains(spec)) list.add(spec);
      }
      continue;
    }
    final compiled = compileConstraintSpecs(
      [spec],
      unitIdsByBlueprint: _syntheticUnitIdsFor(spec),
      catalog: catalog,
    );
    add(compiled.hard, [spec]);
  }
  for (final group in roomGroups.values) {
    final compiled = compileConstraintSpecs(
      group,
      unitIdsByBlueprint: const {},
      catalog: catalog,
    );
    add(compiled.hard, group);
  }
  return out;
}

/// Placeholder unit ids so a blueprint-bound spec emits its constraint(s) in
/// [constraintSpecsByLabel]; the emitted labels don't depend on the ids.
Map<String, List<String>> _syntheticUnitIdsFor(ConstraintSpec spec) =>
    switch (spec) {
      ConsecutiveSpec s => {
        s.blueprintId: [
          for (var i = 0; i < s.count; i++) '${s.blueprintId}#$i',
        ],
      },
      DoppelstundenSpec s => {
        s.blueprintId ?? '_bp': [
          '${s.blueprintId ?? '_bp'}#0',
          '${s.blueprintId ?? '_bp'}#1',
        ],
      },
      _ => const {},
    };

/// One complete solution of a solve run, ready to apply. The branch-and-bound
/// search records every incumbent it finds; the [SolutionPool] surfaces them
/// in arrival order so the planner can pick one manually instead of being
/// forced onto the lowest-cost plan.
class PlanVariant {
  PlanVariant({
    required this.planned,
    this.cost,
    this.score,
    this.costByConstraint,
    this.floorByConstraint,
    this.ceilingByConstraint,
    this.provenOptimal = false,
  });

  /// The stunden this solution writes (same shape as [PlanProposal.planned]).
  final List<Stunde> planned;

  /// Solver objective (lower = better); null when unknown (feasibility-only
  /// path / web fallback, where no incumbent stream exists).
  final int? cost;

  /// Normalised 0–10 quality ([solutionScore] over the summed floors/ceilings;
  /// 10 = at the provable floor). **Static** — depends only on this plan and
  /// the instance, never on other found plans, so it can't change as more
  /// solutions stream in. Null when there was no objective.
  final double? score;

  /// This plan's [cost] split per soft goal (constraint label → penalty), for
  /// the preview quality badge's expandable detail. Null when there was no
  /// objective (feasibility-only) or no breakdown was computed. The values sum
  /// to [cost].
  final Map<String, int>? costByConstraint;

  /// Per-soft-goal **sound floor** (label → minimum any plan must pay there,
  /// from [SoftConstraint.lowerBound]) — the badge detail renders a goal whose
  /// penalty *equals* its floor as „Minimum erreicht" instead of a deviation,
  /// and shows the excess over the floor otherwise. Same map instance for
  /// every variant of a run; null when no floors were computed.
  final Map<String, int>? floorByConstraint;

  /// Per-soft-goal ceiling (label → summed [SoftConstraint.upperBound]) — the
  /// 0 end of each goal's [solutionScore]. Same map instance for every variant
  /// of a run; null when not computed.
  final Map<String, int>? ceilingByConstraint;

  /// True when this plan is **provably optimal** ("Besser-geht-nicht-Lösung"):
  /// its cost reaches the summed soft floor, or an optimise pass exhausted its
  /// tree at this cost. False only means "no proof" — never "not optimal".
  final bool provenOptimal;
}

/// Keep at most this many plans **per cost level** — at (or near, see
/// [SolutionPool.keepScoreBand]) the optimum the endless search keeps finding
/// tied layouts; this caps how many of each exact cost append before further
/// ones are dropped (the list must stay bounded, see [SolutionPool]).
const _maxEqualCostVariants = 8;

/// The earliest-arrived lowest-cost variant — what [PlanProposal.planned]
/// defaults to now that [PlanProposal.variants] is arrival-ordered.
PlanVariant _bestVariant(List<PlanVariant> variants) {
  var best = variants.first;
  for (final v in variants.skip(1)) {
    if ((v.cost ?? 0) < (best.cost ?? 0)) best = v;
  }
  return best;
}

/// The outcome of a generation run, ready to preview and apply.
class PlanProposal {
  PlanProposal({
    required this.feasible,
    required this.planned,
    required this.replacing,
    required this.nothingToPlan,
    List<PlanVariant>? variants,
  }) : variants = variants ?? [if (feasible) PlanVariant(planned: planned)];

  /// Whether the solver found a valid plan. When false, the other fields are
  /// empty and the UI shows the infeasibility message.
  final bool feasible;

  /// True when there was nothing to place (no in-scope blueprint / fill-only
  /// already satisfied) — distinct from infeasible.
  final bool nothingToPlan;

  /// New stunden to write (with ids + shared coupling groups already assigned).
  /// The **best** variant's docs for a feasible proposal (variants are
  /// arrival-ordered, so this is not necessarily `variants.first`).
  final List<Stunde> planned;

  /// Existing stunden that applying will delete (replace mode only). Shared by
  /// every variant — the delete set depends on the mode, not the solution.
  final List<Stunde> replacing;

  /// The selectable solutions in **arrival order** (append-only, see
  /// [SolutionPool] — costs read near-monotone non-increasing top to bottom;
  /// a near-best alternative may arrive after the best). Length 1 when the
  /// search yielded only one plan. Empty for infeasible/nothing-to-plan.
  final List<PlanVariant> variants;

  /// The proposal with [planned] as the docs to apply. The preview bar
  /// resolves its decision to a *specific variant's* docs at click time (so a
  /// late-arriving better incumbent can never shift the pick), and the apply
  /// step swaps them in here; `replacing` (mode-dependent, not
  /// solution-dependent) stays shared.
  PlanProposal withPlanned(List<Stunde> planned) => PlanProposal(
    feasible: feasible,
    nothingToPlan: nothingToPlan,
    planned: planned,
    replacing: replacing,
    variants: variants,
  );
}

/// An **append-only pool** of the solutions a run streams (multi-solution
/// search, CLAUDE.md §"Automatic plan generation"). The visible list is in
/// **arrival order and never reorders or evicts** (THEMENSPEICHER solution
/// list view: the numbering and the planner's focus must stay stable while
/// solutions stream in). Acceptance:
///  * **dedup by placement signature** — the same exact plan is never added
///    twice (and is mapped to docs at most once, so its ids stay stable across
///    the live emissions to the wall preview),
///  * a plan **strictly better** than the best kept always appends,
///  * a plan **within the near-best band** ([keepScoreBand] of the best kept
///    plan's score — exact ties included) appends while fewer than
///    [_maxEqualCostVariants] plans of its exact cost are kept. Near-equal
///    layouts are genuine alternatives to a planner choosing by feel, so the
///    search keeps surfacing them without growing without bound,
///  * a plan **below the band** is dropped — once a clearly better plan
///    exists a weaker newcomer is noise (early rounds of a re-seeded search
///    would otherwise append behind better plans).
/// Costs therefore read *near*-monotone non-increasing top to bottom (an
/// in-band near-tie may arrive after the best), and the list stays bounded
/// (a strictly decreasing improvement chain + capped in-band levels).
///  * only reports back when the visible list actually changed, so a dropped
///    plan causes no preview churn.
///
/// When nothing streamed (a degenerate no-incumbent run), [finish] maps the
/// final result alone as the single variant.
@visibleForTesting
class SolutionPool {
  SolutionPool(
    this._map, {
    this.breakdown,
    this.floors,
    this.ceilings,
    int? provenOptimalAt,
  }) : _provenOptimalAt = provenOptimalAt,
       _floorTotal = _sumValues(floors),
       _ceilingTotal = _sumValues(ceilings);

  final List<Stunde> Function(SolverResult) _map;

  /// Optional per-soft-goal cost split for each kept plan (from the placements),
  /// for the preview quality badge. Null on the feasibility-only path.
  final Map<String, int> Function(Map<String, SlotCoord>)? breakdown;

  /// Per-soft-goal floors stamped onto every kept variant
  /// ([PlanVariant.floorByConstraint]); null when not computed.
  final Map<String, int>? floors;

  /// Per-soft-goal ceilings ([PlanVariant.ceilingByConstraint]); null when not
  /// computed. Together with [floors] they anchor each variant's [PlanVariant.score].
  final Map<String, int>? ceilings;

  final int? _floorTotal;
  final int? _ceilingTotal;

  static int? _sumValues(Map<String, int>? m) {
    if (m == null) return null;
    var sum = 0;
    for (final v in m.values) {
      sum += v;
    }
    return sum;
  }

  double? _scoreFor(int cost) {
    final floor = _floorTotal;
    final ceiling = _ceilingTotal;
    if (floor == null || ceiling == null) return null;
    return solutionScore(cost: cost, floor: floor, ceiling: ceiling);
  }

  /// Cost at (or below) which a plan is **provably optimal**. Seeded with the
  /// summed soft floor ([softObjectiveLowerBound]) and tightened by a solver
  /// exhaustion proof via [noteProvenOptimal]; null = no certificate possible.
  int? _provenOptimalAt;

  bool _isProven(int cost) =>
      _provenOptimalAt != null && cost <= _provenOptimalAt!;

  /// Record a solver exhaustion proof ("this cost is the optimum"): kept
  /// variants at that cost get their [PlanVariant.provenOptimal] flag
  /// (re-wrapped in place — order and the `planned` list identity the preview
  /// controller tracks picks by are preserved). This is the one sanctioned
  /// way a variant's *name* changes after arrival: a knowledge upgrade
  /// („Luft nach oben" → „Besser-geht-nicht-Lösung"), never a relative
  /// re-ranking. Returns the updated list when anything changed, else null.
  List<PlanVariant>? noteProvenOptimal(int cost) {
    final known = _provenOptimalAt;
    if (known == null || cost < known) _provenOptimalAt = cost;
    var changed = false;
    for (var i = 0; i < _variants.length; i++) {
      final v = _variants[i];
      final cost0 = v.cost;
      if (v.provenOptimal || cost0 == null || !_isProven(cost0)) continue;
      _variants[i] = PlanVariant(
        planned: v.planned,
        cost: v.cost,
        score: v.score,
        costByConstraint: v.costByConstraint,
        floorByConstraint: v.floorByConstraint,
        ceilingByConstraint: v.ceilingByConstraint,
        provenOptimal: true,
      );
      changed = true;
    }
    return changed ? variants : null;
  }

  final List<PlanVariant> _variants = []; // arrival order, append-only
  final Set<String> _seen = <String>{}; // placement signatures already offered

  static String _signatureOf(Map<String, SlotCoord> p) {
    final keys = p.keys.toList()..sort();
    return [for (final k in keys) '$k:${p[k]!.day},${p[k]!.slot}'].join(';');
  }

  /// Score distance from the best kept plan within which a *worse* plan is
  /// still kept (THEMENSPEICHER "more best-cost solutions"): a Stundenplan is
  /// picked by feel among near-equal layouts, so a 9.8 next to a 9.9 is a
  /// genuine alternative, not noise. Translated to a cost band via the
  /// [solutionScore] anchors; without floors/ceilings (no objective /
  /// feasibility-only) the band is 0 and only exact ties append.
  ///
  /// The value is on the 0–10 score scale and **relative to the best kept
  /// plan**, not an absolute cutoff: `kept ⇔ score ≥ bestScore − band`.
  /// So 0.2 keeps down to 9.7 when the best is 9.9 (or down to 8.1 when the
  /// best is only 8.3). To keep everything down to e.g. 9.5 *next to a
  /// perfect 10*, set `10.0 − 9.5 = 0.5`. The band tracks the best as it
  /// improves — already-kept entries are never evicted, only future offers
  /// are measured against the new best.
  static const double keepScoreBand = 0.2;

  /// [keepScoreBand] in cost units: Δscore = 10·Δcost/(ceiling−floor).
  int get _bandCost {
    final floor = _floorTotal;
    final ceiling = _ceilingTotal;
    if (floor == null || ceiling == null || ceiling <= floor) return 0;
    return (ceiling - floor) * keepScoreBand ~/ 10;
  }

  /// Offer a streamed solution. Returns the current arrival-ordered list when
  /// it was appended (so the caller updates the preview), or **null** for a
  /// duplicate, a plan below the near-best band, or one beyond its cost
  /// level's cap (no visible change → no update). Docs are mapped only when
  /// the plan is actually kept.
  List<PlanVariant>? offer(int cost, Map<String, SlotCoord> placements) {
    if (!_seen.add(_signatureOf(placements))) return null; // already have it
    int? best;
    var sameCost = 0;
    for (final v in _variants) {
      final c = v.cost;
      if (c == null) continue;
      if (best == null || c < best) best = c;
      if (c == cost) sameCost++;
    }
    if (best != null) {
      // Outside the near-best band → noise once a better plan exists.
      if (cost > best + _bandCost) return null;
      // Ties and in-band near-ties: bounded per exact cost level.
      if (cost >= best && sameCost >= _maxEqualCostVariants) return null;
    }
    _variants.add(
      PlanVariant(
        planned: _map(SolverResult.feasible(placements)),
        cost: cost,
        score: _scoreFor(cost),
        costByConstraint: breakdown?.call(placements),
        floorByConstraint: floors,
        ceilingByConstraint: ceilings,
        provenOptimal: _isProven(cost),
      ),
    );
    return variants;
  }

  List<PlanVariant> get variants => List.unmodifiable(_variants);

  /// Fallback for a run that streamed no incumbent (degenerate feasibility-only
  /// finish): map [result] as the single variant.
  List<PlanVariant> finish(SolverResult result) =>
      _variants.isEmpty ? [PlanVariant(planned: _map(result))] : variants;
}

/// Orchestrates an automatic-plan generation run: reads the live wall +
/// pre-plan state, builds the solver problem ([buildPlanRequest]), solves it off
/// the UI thread, and maps the result back to placeable `Stunde` docs. Applying
/// goes through the wall's normal optimistic write path as one undo entry.
///
/// Stateless beyond its model references, so it can be constructed on demand by
/// the wall flow. The constraints applied to a run are the **active preset's**
/// (THEMENSPEICHER "automatic plan calculation") — passed in by the caller as
/// `constraintSpecs`, no longer read from a repository here.
class PlanGenerationService {
  PlanGenerationService({required this.wall, required this.preplan});

  final TimetableDataModel wall;
  final PreplanModel preplan;

  static const _uuid = Uuid();
  static const _adapter = BlueprintSolverAdapter();

  /// `attributeId → categoryId` for the adapter's footprint resolution — the
  /// solver-side mirror of the wall's `attributesTimeDisjoint` rule.
  Map<String, String> _attributeCategories() => {
    for (final a in wall.allAttributes)
      if (a.id != null) a.id!: a.categoryId,
  };

  /// Build the solver problem from current state for the given selection/mode.
  /// [constraintSpecs] (the LLM-translated, validated NL rules — empty for a
  /// hard-constraints-only solve) are compiled and threaded into the solver;
  /// [catalog] supplies the German labels for their infeasibility/confirmation
  /// text.
  PlanRequest buildRequest({
    required Set<String> selectedKlasseIds,
    required GenerateMode mode,
    Iterable<ConstraintSpec> constraintSpecs = const [],
    EntityCatalog catalog = const EntityCatalog(),
  }) {
    final settings = wall.projectSettings.value;
    final numDays = (settings?.includeSaturday ?? false) ? 6 : 5;
    final numSlots = settings?.slotsPerDay ?? 8;

    final klassenRaum = <String, String?>{
      for (final k in wall.allKlassen)
        if (k.id != null) k.id!: k.klassenRaumId,
    };
    final realRaw = <String, int>{
      for (final b in preplan.allBlueprints)
        if (b.id != null) b.id!: preplan.realForBlueprint(b).raw,
    };

    return buildPlanRequest(
      allBlueprints: preplan.allBlueprints,
      realRaw: realRaw,
      fixedRealRaw: preplan.fixedRealRawByBlueprint(),
      klassenRaum: klassenRaum,
      allStunden: wall.allStunden,
      selectedKlasseIds: selectedKlasseIds,
      mode: mode,
      numDays: numDays,
      numSlots: numSlots,
      constraintSpecs: constraintSpecs,
      catalog: catalog,
      adapter: _adapter,
      attributeCategories: _attributeCategories(),
    );
  }

  /// The grid dims stated in every LLM catalog (and used by the parsers' range
  /// checks) — same derivation as [buildRequest], so prompt and solver can't
  /// disagree about the grid.
  ({int numDays, int slotsPerDay}) get _grid {
    final settings = wall.projectSettings.value;
    return (
      numDays: (settings?.includeSaturday ?? false) ? 6 : 5,
      slotsPerDay: settings?.slotsPerDay ?? 8,
    );
  }

  /// The entity catalog the LLM needs to resolve names → ids when translating
  /// the planner's NL rules (§4.3 point 3). Includes every teacher (a rule can
  /// name any of them — a teacher is one person across all classes), the
  /// **selected** classes, and the in-scope blueprints (every member class
  /// selected) so a `consecutive` rule can reference one.
  EntityCatalog buildCatalog(Set<String> selectedKlasseIds) {
    final classNames = <String, String>{
      for (final k in wall.allKlassen)
        if (k.id != null && selectedKlasseIds.contains(k.id)) k.id!: k.name,
    };
    final teacherNames = <String, String>{
      for (final l in wall.lehrerList())
        if (l.id != null) l.id!: l.shortName,
    };
    final blueprintLabels = <String, String>{
      for (final b in preplan.allBlueprints)
        if (b.id != null &&
            b.members.every((m) => selectedKlasseIds.contains(m.klasseId)))
          b.id!: _blueprintLabel(b, classNames),
    };
    final grid = _grid;
    return EntityCatalog(
      classNames: classNames,
      teacherNames: teacherNames,
      teacherKeys: _teacherKeys(),
      blueprintLabels: blueprintLabels,
      roomNames: _roomNames(),
      fachNames: _fachNames(),
      fachKeys: _fachKeys(),
      numDays: grid.numDays,
      slotsPerDay: grid.slotsPerDay,
    );
  }

  /// Every room id → name, for the `roomAvailability` rule (a rule can name any
  /// room regardless of which classes are selected).
  Map<String, String> _roomNames() => {
    for (final r in wall.allRaeume)
      if (r.id != null) r.id!: r.name,
  };

  /// Every fach id → name, for the `block` rule's optional `fach` scope ("die
  /// Englisch-Stunden", "Fachtheorie").
  Map<String, String> _fachNames() => {
    for (final f in wall.fachListListenable.value)
      if (f.id != null) f.id!: f.name,
  };

  /// Fach id → the short name as an extra resolution alias (when it differs from
  /// the display name), mirroring [_teacherKeys].
  Map<String, List<String>> _fachKeys() => {
    for (final f in wall.fachListListenable.value)
      if (f.id != null &&
          f.shortName.trim().isNotEmpty &&
          f.shortName != f.name)
        f.id!: [f.shortName],
  };

  /// Teacher id → the **extra** name keys a rule might use besides the shortName
  /// (which is already `teacherNames`): last name, first name, "first last".
  /// Feeds `EntityCatalog.matchingTeacherIds` so "Herr Müller" / "Anna Müller"
  /// resolve, not just the Kürzel. Empty fields are dropped.
  Map<String, List<String>> _teacherKeys() => {
    for (final l in wall.lehrerList())
      if (l.id != null)
        l.id!: [
          l.name,
          l.vorname,
          if (l.vorname.trim().isNotEmpty && l.name.trim().isNotEmpty)
            '${l.vorname} ${l.name}',
        ].where((s) => s.trim().isNotEmpty).toList(),
  };

  String _blueprintLabel(PreplanBlueprint b, Map<String, String> classNames) {
    final klassen = {
      for (final m in b.members) classNames[m.klasseId] ?? m.klasseId,
    };
    final teachers = {
      for (final m in b.members)
        wall.lehrerById(m.teacherId)?.shortName ?? m.teacherId,
    };
    return '${klassen.join('/')} · ${teachers.join('+')}';
  }

  /// Per-soft-goal cost split for the [SolutionPool] (the preview quality
  /// badge's expandable detail), built from the same [input] that was optimised
  /// so the labels + weights match. Null when there is no objective
  /// (feasibility-only), where every valid plan is equally good.
  Map<String, int> Function(Map<String, SlotCoord>)? _breakdownFor(
    SolverInput input,
  ) {
    if (input.softConstraints.isEmpty) return null;
    final soft = input.softConstraints;
    final unitsById = {for (final u in input.units) u.id: u};
    return (p) => TimetableSolver.perConstraintCost(p, soft, unitsById);
  }

  /// Per-soft-goal sound floors (label → summed [SoftConstraint.lowerBound])
  /// for the badge's „Minimum erreicht" detail — a goal whose penalty equals
  /// its floor is at its provable minimum, not a deviation (THEMENSPEICHER
  /// "876 shown as deviation is strange"). Null when there is no objective.
  Map<String, int>? _floorsFor(SolverInput input) {
    if (input.softConstraints.isEmpty) return null;
    final unitsById = {for (final u in input.units) u.id: u};
    final out = <String, int>{};
    for (final s in input.softConstraints) {
      out[s.label] =
          (out[s.label] ?? 0) +
          s.lowerBound(input.numDays, input.numSlots, unitsById);
    }
    return out;
  }

  /// Per-soft-goal ceilings (label → summed [SoftConstraint.upperBound]) —
  /// with [_floorsFor] they anchor the 0–10 [solutionScore] per goal and
  /// overall. Null when there is no objective.
  Map<String, int>? _ceilingsFor(SolverInput input) {
    if (input.softConstraints.isEmpty) return null;
    final unitsById = {for (final u in input.units) u.id: u};
    final out = <String, int>{};
    for (final s in input.softConstraints) {
      out[s.label] =
          (out[s.label] ?? 0) +
          s.upperBound(input.numDays, input.numSlots, unitsById);
    }
    return out;
  }

  /// Solve [request] off the UI thread and map the result back to docs.
  ///
  /// [onProgress] receives `(steps, bestCost)` heartbeats while the search runs,
  /// so the caller can show a live ticker; every heartbeat is also
  /// logged here on the main isolate (the solver's own logs can't escape its
  /// background isolate). `bestCost >= _noIncumbentCost` means no feasible plan
  /// has been found yet. [onVariants] streams the improving solutions as
  /// ready-to-apply [PlanVariant] lists (best first, mapped once per incumbent
  /// so doc ids stay stable) — the wall's live ghost preview. [cancelToken]
  /// aborts the run — with the incumbent (mapped like a normal
  /// result) or by throwing `SolveCancelled`.
  ///
  /// [untilCancelled] = the interactive Berechnen mode: the search re-seeds
  /// forever and settles only via [cancelToken] (Abbrechen/Anwenden) or a
  /// proven infeasibility — the caller MUST offer cancel/accept UI. To keep
  /// that search from being pointless, a provably impossible instance is
  /// rejected up front by the cheap [capacityInfeasibility] pigeonhole check
  /// (sound — it never rejects a solvable instance); the flow's infeasibility
  /// dialog then names the culprit rule exactly as it would after a bounded
  /// search.
  Future<PlanProposal> solve(
    PlanRequest request, {
    void Function(int steps, int bestCost)? onProgress,
    void Function(List<PlanVariant> variants)? onVariants,
    SolveCancelToken? cancelToken,
    bool untilCancelled = false,
  }) async {
    if (request.isEmpty) {
      return PlanProposal(
        feasible: false,
        nothingToPlan: true,
        planned: const [],
        replacing: const [],
      );
    }
    if (untilCancelled &&
        capacityInfeasibility(request.input, const EntityCatalog()) != null) {
      _log.info(
        'solve: capacity pre-check → provably infeasible, '
        'endless search skipped',
      );
      return PlanProposal(
        feasible: false,
        nothingToPlan: false,
        planned: const [],
        replacing: const [],
      );
    }
    _log.info(
      'solve: ${request.input.units.length} units, '
      '${request.input.constraints.length} hard, '
      '${request.input.softConstraints.length} soft',
    );
    // Weich-fixed placement units may move — map those back onto their
    // existing docs (ids/revs preserved → applied as moves). Hard-pinned fixed
    // units never move, so `movedStundenFromResult` emits nothing for them.
    List<Stunde> toStunden(SolverResult r) => [
      ..._adapter.movedStundenFromResult(
        result: r,
        placedById: request.fixedPlacedById,
      ),
      ..._adapter.resultToStunden(
        result: r,
        blueprintsById: request.blueprintsById,
        newStundeId: _uuid.v4,
        newCouplingGroupId: _uuid.v4,
      ),
    ];
    final pool = SolutionPool(
      toStunden,
      breakdown: _breakdownFor(request.input),
      floors: _floorsFor(request.input),
      ceilings: _ceilingsFor(request.input),
      provenOptimalAt: softObjectiveLowerBound(request.input),
    );
    final result = await solveWithProgress(
      request.input,
      onProgress: (steps, bestCost) {
        // Aggregated portfolio totals (steps summed over all isolates, best
        // cost global) — the readable per-isolate lines come from
        // `Planner.Solve` with `[id]` prefixes, so this stays at fine.
        _log.fine(
          bestCost < _noIncumbentCost
              ? 'solve: insgesamt $steps Schritte, beste Lösung Kosten $bestCost'
              : 'solve: insgesamt $steps Schritte, noch keine Lösung',
        );
        onProgress?.call(steps, bestCost);
      },
      onIncumbent: (cost, placements) {
        final variants = pool.offer(cost, placements);
        if (variants != null) onVariants?.call(variants);
      },
      onProvenOptimal: (cost) {
        final variants = pool.noteProvenOptimal(cost);
        if (variants != null) onVariants?.call(variants);
      },
      cancelToken: cancelToken,
      untilCancelled: untilCancelled,
    );
    if (!result.feasible) {
      return PlanProposal(
        feasible: false,
        nothingToPlan: false,
        planned: const [],
        replacing: const [],
      );
    }
    final variants = pool.finish(result);
    return PlanProposal(
      feasible: true,
      nothingToPlan: false,
      planned: _bestVariant(variants).planned,
      replacing: request.replacing,
      variants: variants,
    );
  }

  /// **Warm** recalculation ([GenerateMode.adjust]): keep the current placement
  /// of [selectedKlasseIds] but let it move under [constraintSpecs] with minimal
  /// disturbance (every kept lesson carries a `KeepAtSlot` soft cost), and fill
  /// any still-unmet blueprint occurrences. Unselected classes stay fixed. The
  /// `planned` mix the **moved** existing docs (ids/revs preserved → applied as
  /// moves) and the **new** gap docs; `replacing` is empty (warm never deletes).
  ///
  /// Returns the [SolverInput] alongside the proposal so the caller can run
  /// [infeasibleCoreInput] on the very same problem.
  Future<({PlanProposal proposal, SolverInput input})> solveAdjust({
    required Set<String> selectedKlasseIds,
    Iterable<ConstraintSpec> constraintSpecs = const [],
    EntityCatalog catalog = const EntityCatalog(),
    void Function(int steps, int bestCost)? onProgress,
    void Function(List<PlanVariant> variants)? onVariants,
    SolveCancelToken? cancelToken,
    bool untilCancelled = false,
  }) async {
    final settings = wall.projectSettings.value;
    final numDays = (settings?.includeSaturday ?? false) ? 6 : 5;
    final numSlots = settings?.slotsPerDay ?? 8;
    final klassenRaum = <String, String?>{
      for (final k in wall.allKlassen)
        if (k.id != null) k.id!: k.klassenRaumId,
    };

    // Current selected lessons → movable, kept units.
    final placed = currentPlacedUnits(scopeKlasseIds: selectedKlasseIds);
    final placedById = {for (final p in placed) p.unit.id: p};

    // Still-unmet blueprint occurrences for the selected classes → new units.
    final realRaw = <String, int>{
      for (final b in preplan.allBlueprints)
        if (b.id != null) b.id!: preplan.realForBlueprint(b).raw,
    };
    final toPlace = <PreplanBlueprint>[];
    final blueprintsById = <String, PreplanBlueprint>{};
    for (final b in preplan.allBlueprints) {
      final id = b.id;
      if (id == null) continue;
      if (!b.members.every((m) => selectedKlasseIds.contains(m.klasseId))) {
        continue;
      }
      final occ = b.count - (realRaw[id] ?? 0);
      if (occ <= 0) continue;
      blueprintsById[id] = b;
      toPlace.add(occ == b.count ? b : b.copyWith(count: occ));
    }
    final attributeCategories = _attributeCategories();
    final gapUnits = _adapter
        .buildInput(
          blueprints: toPlace,
          klassenRaum: klassenRaum,
          numDays: numDays,
          numSlots: numSlots,
          attributeCategories: attributeCategories,
        )
        .units;

    // Compile the active constraints; `consecutive` binds to the gap units.
    final unitIdsByBlueprint = <String, List<String>>{
      for (final b in toPlace)
        b.id!: [for (var i = 0; i < b.count; i++) '${b.id}#$i'],
    };
    final compiled = compileConstraintSpecs(
      constraintSpecs,
      unitIdsByBlueprint: unitIdsByBlueprint,
      catalog: catalog,
      // Same obstacle set as below — the `teacherMinPerDay` rule counts a
      // teacher's lessons in unselected classes toward their day totals.
      teacherObstacleDayCounts: teacherObstacleDayCounts(
        wall.allStunden.where((s) => !selectedKlasseIds.contains(s.klasseId)),
      ),
    );

    final obstacles = <FixedAssignment>[
      for (final s in wall.allStunden)
        if (!selectedKlasseIds.contains(s.klasseId))
          FixedAssignment(
            klasseId: s.klasseId,
            teacherId: s.teacherId,
            roomId: s.raumId ?? klassenRaum[s.klasseId],
            coord: SlotCoord(s.day - 1, s.slot - 1),
            footprint: attributeFootprintOf(
              s.attributeIds,
              attributeCategories,
            ),
          ),
    ];

    // "Fixierte Stunden" rule: a placed unit holding a fixed stunde is pinned
    // to its coord (hard) or kept with heavy weight (weich) instead of the
    // ordinary weight-1 "bleibt". Any-fixed counts as all-fixed — a coupling
    // group / cell locks as one unit.
    final fixedSpec = constraintSpecs.whereType<FixedStundenSpec>().firstOrNull;
    bool unitIsFixed(PlacedUnit p) => p.stunden.any((s) => s.fixed);
    final fixedLabel = fixedSpec?.label(catalog);

    final input = SolverInput(
      numDays: numDays,
      numSlots: numSlots,
      units: [...gapUnits, for (final p in placed) p.unit],
      obstacles: obstacles,
      constraints: [
        ...compiled.hard,
        if (fixedSpec != null && !fixedSpec.soft)
          for (final p in placed)
            if (unitIsFixed(p))
              PinSlot(unitId: p.unit.id, coord: p.coord, label: fixedLabel!),
      ],
      softConstraints: [
        ...compiled.soft,
        for (final p in placed)
          if (fixedSpec != null && unitIsFixed(p))
            (fixedSpec.soft
                ? KeepAtSlot(
                    unitId: p.unit.id,
                    coord: p.coord,
                    weight: fixedSpec.weight * kFixedSoftKeepWeight,
                    label: fixedLabel!,
                  )
                // Hard-pinned units need no keep cost — their domain is the pin.
                : KeepAtSlot(
                    unitId: p.unit.id,
                    coord: p.coord,
                    label: 'bleibt',
                  ))
          else
            KeepAtSlot(unitId: p.unit.id, coord: p.coord, label: 'bleibt'),
      ],
    );

    if (input.units.isEmpty) {
      return (
        proposal: PlanProposal(
          feasible: false,
          nothingToPlan: true,
          planned: const [],
          replacing: const [],
        ),
        input: input,
      );
    }

    // Same pigeonhole pre-check as [solve]: never start an endless search on a
    // provably impossible instance.
    if (untilCancelled && capacityInfeasibility(input, catalog) != null) {
      _log.info(
        'solveAdjust: capacity pre-check → provably infeasible, '
        'endless search skipped',
      );
      return (
        proposal: PlanProposal(
          feasible: false,
          nothingToPlan: false,
          planned: const [],
          replacing: const [],
        ),
        input: input,
      );
    }

    _log.info(
      'solveAdjust: ${placed.length} kept, ${gapUnits.length} gaps, '
      '${compiled.hard.length} hard, ${compiled.soft.length} soft',
    );
    List<Stunde> toStunden(SolverResult r) => [
      ..._adapter.movedStundenFromResult(result: r, placedById: placedById),
      ..._adapter.resultToStunden(
        result: r,
        blueprintsById: blueprintsById,
        newStundeId: _uuid.v4,
        newCouplingGroupId: _uuid.v4,
      ),
    ];
    final pool = SolutionPool(
      toStunden,
      breakdown: _breakdownFor(input),
      floors: _floorsFor(input),
      ceilings: _ceilingsFor(input),
      provenOptimalAt: softObjectiveLowerBound(input),
    );
    final result = await solveWithProgress(
      input,
      onProgress: (steps, bestCost) {
        // Aggregated portfolio totals — see [solve]'s onProgress note.
        _log.fine(
          bestCost < _noIncumbentCost
              ? 'solveAdjust: insgesamt $steps Schritte, beste Lösung Kosten $bestCost'
              : 'solveAdjust: insgesamt $steps Schritte, noch keine Lösung',
        );
        onProgress?.call(steps, bestCost);
      },
      onIncumbent: (cost, placements) {
        final variants = pool.offer(cost, placements);
        if (variants != null) onVariants?.call(variants);
      },
      onProvenOptimal: (cost) {
        final variants = pool.noteProvenOptimal(cost);
        if (variants != null) onVariants?.call(variants);
      },
      cancelToken: cancelToken,
      untilCancelled: untilCancelled,
    );
    if (!result.feasible) {
      return (
        proposal: PlanProposal(
          feasible: false,
          nothingToPlan: false,
          planned: const [],
          replacing: const [],
        ),
        input: input,
      );
    }
    final variants = pool.finish(result);
    final planned = _bestVariant(variants).planned;
    return (
      proposal: PlanProposal(
        feasible: true,
        nothingToPlan: planned.isEmpty,
        planned: planned,
        replacing: const [],
        variants: variants,
      ),
      input: input,
    );
  }

  /// For an infeasible [request] that carried prompt-derived constraints,
  /// compute (off the UI thread) the minimal conflicting-rule labels (§3.5).
  /// Empty when the infeasibility is structural rather than rule-induced — the
  /// caller then keeps the generic "kein gültiger Plan" message.
  Future<List<String>> infeasibleCore(PlanRequest request) =>
      compute(analyzeInfeasibilityInIsolate, request.input);

  /// Same minimal-conflict analysis as [infeasibleCore] but over a raw
  /// [SolverInput] (the warm path's problem from [solveAdjust]). Off-thread with
  /// live [onProgress] and cancellation; returns null when the user aborts.
  Future<List<String>?> infeasibleCoreInput(
    SolverInput input, {
    void Function(int done, int total)? onProgress,
    AnalyzeCancelToken? cancelToken,
  }) => analyzeInfeasibilityWithProgress(
    input,
    onProgress: onProgress,
    cancelToken: cancelToken,
  );

  /// Cheap over-subscription diagnosis ([capacityInfeasibility]) — runs on the
  /// caller's thread (no solve), so the infeasibility flow can name the culprit
  /// resource instantly before falling back to the deletion search. [catalog]
  /// supplies the German resource names.
  ({String reason, List<String> ruleLabels})? capacityDiagnosis(
    SolverInput input,
    EntityCatalog catalog,
  ) => capacityInfeasibility(input, catalog);

  /// Narrate a conflicting-rule [core] in plain German via the LLM when one is
  /// configured (§4 call-site 2); otherwise fall back to a plain bulleted list.
  /// A failed LLM call also falls back, so the planner always gets *something*.
  Future<String> explainInfeasibility(
    List<String> core,
    LlmConfig? llmConfig,
  ) async {
    if (llmConfig != null) {
      final provider = LlmConfigService.buildProvider(llmConfig);
      try {
        final prose = await ConstraintTranslator(
          provider,
        ).explainInfeasibility(core);
        if (prose.trim().isNotEmpty) return prose.trim();
      } on LlmException catch (_) {
        // fall through to the plain list
      } finally {
        provider.close();
      }
    }
    return 'Diese Regeln widersprechen sich:\n'
        '${core.map((l) => '• $l').join('\n')}';
  }

  /// Write an accepted proposal as one undo entry. For an edit proposal the
  /// `planned` docs reuse their existing ids/revs, so the upsert path applies
  /// them as **moves** (same as `moveStundeToCell`), not creates.
  Future<void> apply(PlanProposal proposal) => wall.applyGeneratedPlan(
    planned: proposal.planned,
    replacing: proposal.replacing,
  );

  /// The current wall placement as solver units (chat-to-edit, §7), scoped to
  /// [scopeKlasseIds] when given (else the whole wall). A caller resolves a
  /// user's "verschiebe diese Stunde" to a unit id by matching a tapped cell's
  /// klasse/coord against [PlacedUnit.coord] + members.
  List<PlacedUnit> currentPlacedUnits({Set<String>? scopeKlasseIds}) {
    final klassenRaum = <String, String?>{
      for (final k in wall.allKlassen)
        if (k.id != null) k.id!: k.klassenRaumId,
    };
    final stunden = scopeKlasseIds == null
        ? wall.allStunden
        : wall.allStunden.where((s) => scopeKlasseIds.contains(s.klasseId));
    return _adapter.unitsFromStunden(
      stunden,
      klassenRaum,
      attributeCategories: _attributeCategories(),
    );
  }

  /// Catalog covering **every** class + teacher + room. Used by the chat-to-edit
  /// call site (a move can reference any class, not just a selected subset) and
  /// — with [includeBlueprints] — by the sidebar's rule chat, where a
  /// `consecutive` / blueprint-scoped `doppelstunden` rule can name any
  /// Vorplanung. Edits never reference blueprints, so they skip the labels to
  /// keep the prompt catalog lean.
  EntityCatalog buildFullCatalog({bool includeBlueprints = false}) {
    final classNames = <String, String>{
      for (final k in wall.allKlassen)
        if (k.id != null) k.id!: k.name,
    };
    final grid = _grid;
    return EntityCatalog(
      classNames: classNames,
      teacherNames: {
        for (final l in wall.lehrerList())
          if (l.id != null) l.id!: l.shortName,
      },
      teacherKeys: _teacherKeys(),
      blueprintLabels: includeBlueprints
          ? {
              for (final b in preplan.allBlueprints)
                if (b.id != null) b.id!: _blueprintLabel(b, classNames),
            }
          : const {},
      roomNames: _roomNames(),
      fachNames: _fachNames(),
      fachKeys: _fachKeys(),
      numDays: grid.numDays,
      slotsPerDay: grid.slotsPerDay,
    );
  }

  /// The result of a chat-to-edit resolve: the [proposal] to preview/apply, the
  /// edits that actually resolved ([applied], for the diff), and any that
  /// couldn't be located on the wall ([unresolved]).
  ({PlanProposal proposal, List<EditSpec> applied, List<String> unresolved})
  _editResult(
    PlanProposal p,
    List<EditSpec> applied,
    List<String> unresolved,
  ) => (proposal: p, applied: applied, unresolved: unresolved);

  /// Resolve LLM-translated [edits] (move / swap / delete / add) into a
  /// minimal-disturbance re-solve (chat-to-edit, §7). Moves/swaps/adds become
  /// `PinSlot`s, deletes drop their unit + mark its docs for deletion, and every
  /// other lesson is kept (`KeepAtSlot`). The returned proposal's `planned` are
  /// the moved/added docs and `replacing` the deleted ones — applied as one undo
  /// entry. An edit naming a cell with no lesson goes to `unresolved`.
  ///
  /// The **active preset's rules apply here too**: every enabled
  /// [constraintSpecs] entry is compiled into the re-solve, so an edit can't
  /// silently land a lesson in a forbidden slot. Blueprint-bound rules
  /// (`consecutive` / `doppelstunden`) can't bind to wall cells and are dropped
  /// by the compiler — the domain rules (forbidSlot, dayOff, onlyDays,
  /// latestSlot, maxPerDay, roomAvailability, noGaps, startsAtFirstSlot,
  /// maxGapsPerDay) all take effect.
  Future<
    ({PlanProposal proposal, List<EditSpec> applied, List<String> unresolved})
  >
  resolveEditOps(
    List<EditSpec> edits, {
    Iterable<ConstraintSpec> constraintSpecs = const [],
  }) async {
    final placed = currentPlacedUnits();
    // [EditSpec] coords are 0-based (the LLM vocabulary, like the solver);
    // [PlacedUnit.coord] is also 0-based (the adapter converted it from the
    // 1-based `Stunde` docs). Match in that shared 0-based space — comparing an
    // EditSpec coord against a raw 1-based `s.day`/`s.slot` would be off by one
    // and silently mark every edit "unresolved".
    PlacedUnit? cellAt(String klasse, int day, int slot) {
      for (final p in placed) {
        if (p.coord.day == day &&
            p.coord.slot == slot &&
            p.unit.klasseIds.contains(klasse)) {
          return p;
        }
      }
      return null;
    }

    final klassenRaum = <String, String?>{
      for (final k in wall.allKlassen)
        if (k.id != null) k.id!: k.klassenRaumId,
    };

    final pins = <({String unitId, SlotCoord to})>[];
    final deletedUnitIds = <String>{};
    final replacing = <Stunde>[];
    final addedUnits = <PlacedUnit>[];
    final unresolved = <String>[];
    final applied = <EditSpec>[];

    String klasseName(String klasse) =>
        wall.allKlassen
            .where((k) => k.id == klasse)
            .map((k) => k.name)
            .firstOrNull ??
        klasse;

    String coordMsg(String klasse, int day, int slot) =>
        'Keine Stunde der Klasse ${klasseName(klasse)} an Tag ${day + 1}, ${slot + 1}. Stunde';

    // "Fixierte Stunden" (hard): the solver may not change a locked lesson —
    // an explicit chat edit naming one is refused with a hint instead of
    // silently overriding the lock (unlock on the wall, or edit manually).
    // Weich only prefers keeping them, so explicit edits stay allowed.
    final fixedSpec = constraintSpecs.whereType<FixedStundenSpec>().firstOrNull;
    final hardFixed = fixedSpec != null && !fixedSpec.soft;
    bool unitIsFixed(PlacedUnit p) => p.stunden.any((s) => s.fixed);

    String fixedMsg(String klasse, int day, int slot) =>
        'Die Stunde der Klasse ${klasseName(klasse)} an Tag ${day + 1}, '
        '${slot + 1}. Stunde ist fixiert und wird vom Planer nicht geändert '
        '(Fixierung auf der Wand aufheben oder manuell verschieben)';

    for (final e in edits) {
      switch (e) {
        case MoveSpec():
          final u = cellAt(e.classId, e.fromDay, e.fromSlot);
          if (u == null) {
            unresolved.add(coordMsg(e.classId, e.fromDay, e.fromSlot));
            break;
          }
          if (hardFixed && unitIsFixed(u)) {
            unresolved.add(fixedMsg(e.classId, e.fromDay, e.fromSlot));
            break;
          }
          pins.add((unitId: u.unit.id, to: SlotCoord(e.toDay, e.toSlot)));
          applied.add(e);
        case SwapSpec():
          final a = cellAt(e.classId, e.fromDay, e.fromSlot);
          final b = cellAt(e.classId, e.toDay, e.toSlot);
          if (a == null) {
            unresolved.add(coordMsg(e.classId, e.fromDay, e.fromSlot));
            break;
          }
          if (b == null) {
            unresolved.add(coordMsg(e.classId, e.toDay, e.toSlot));
            break;
          }
          if (hardFixed && unitIsFixed(a)) {
            unresolved.add(fixedMsg(e.classId, e.fromDay, e.fromSlot));
            break;
          }
          if (hardFixed && unitIsFixed(b)) {
            unresolved.add(fixedMsg(e.classId, e.toDay, e.toSlot));
            break;
          }
          pins.add((unitId: a.unit.id, to: SlotCoord(e.toDay, e.toSlot)));
          pins.add((unitId: b.unit.id, to: SlotCoord(e.fromDay, e.fromSlot)));
          applied.add(e);
        case DeleteSpec():
          final u = cellAt(e.classId, e.day, e.slot);
          if (u == null) {
            unresolved.add(coordMsg(e.classId, e.day, e.slot));
            break;
          }
          if (hardFixed && unitIsFixed(u)) {
            unresolved.add(fixedMsg(e.classId, e.day, e.slot));
            break;
          }
          deletedUnitIds.add(u.unit.id);
          replacing.addAll(u.stunden);
          applied.add(e);
        case AddSpec():
          final id = _uuid.v4();
          final stunde = Stunde(
            id: id,
            klasseId: e.classId,
            day: e.day,
            slot: e.slot,
            teacherId: e.teacherId,
            fachId: e.fachId,
          );
          final unit = PlacementUnit(
            id: 'add:$id',
            members: [
              UnitMember(
                klasseId: e.classId,
                teacherId: e.teacherId,
                roomId: klassenRaum[e.classId],
              ),
            ],
          );
          // Sentinel coord so movedStundenFromResult always emits the new doc.
          addedUnits.add(
            PlacedUnit(
              unit: unit,
              coord: const SlotCoord(-1, -1),
              stunden: [stunde],
            ),
          );
          pins.add((unitId: unit.id, to: SlotCoord(e.day, e.slot)));
          applied.add(e);
      }
    }

    if (applied.isEmpty) {
      return _editResult(
        PlanProposal(
          feasible: false,
          nothingToPlan: true,
          planned: const [],
          replacing: const [],
        ),
        applied,
        unresolved,
      );
    }

    final kept = [
      for (final p in placed)
        if (!deletedUnitIds.contains(p.unit.id)) p,
    ];
    final allUnits = [...kept, ...addedUnits];
    final byId = {for (final p in allUnits) p.unit.id: p};
    final pinnedIds = {for (final pin in pins) pin.unitId};

    final settings = wall.projectSettings.value;
    final numDays = (settings?.includeSaturday ?? false) ? 6 : 5;
    final numSlots = settings?.slotsPerDay ?? 8;

    // The active preset's rules constrain the edit re-solve (see doc comment).
    // No blueprint units exist here, so blueprint-bound specs drop out in the
    // compiler.
    final compiledStored = compileConstraintSpecs(
      constraintSpecs,
      unitIdsByBlueprint: const {},
      catalog: buildFullCatalog(),
    );

    final fixedLabel = fixedSpec?.label(buildFullCatalog());
    final input = SolverInput(
      numDays: numDays,
      numSlots: numSlots,
      units: [for (final p in allUnits) p.unit],
      constraints: [
        ...compiledStored.hard,
        for (final pin in pins)
          PinSlot(unitId: pin.unitId, coord: pin.to, label: 'fix'),
        // Hard "Fixierte Stunden": locked lessons stay exactly where they are
        // while the rest of the plan flows around the edit. (Explicit edits on
        // them were refused above, so no pin can contradict these.)
        if (hardFixed)
          for (final p in kept)
            if (unitIsFixed(p))
              PinSlot(unitId: p.unit.id, coord: p.coord, label: fixedLabel!),
      ],
      softConstraints: [
        ...compiledStored.soft,
        for (final p in kept)
          if (!pinnedIds.contains(p.unit.id))
            (fixedSpec != null && fixedSpec.soft && unitIsFixed(p)
                ? KeepAtSlot(
                    unitId: p.unit.id,
                    coord: p.coord,
                    weight: fixedSpec.weight * kFixedSoftKeepWeight,
                    label: fixedLabel!,
                  )
                : KeepAtSlot(
                    unitId: p.unit.id,
                    coord: p.coord,
                    label: 'bleibt',
                  )),
      ],
    );

    final result = await compute(solvePlanInIsolate, input);
    if (!result.feasible) {
      return _editResult(
        PlanProposal(
          feasible: false,
          nothingToPlan: false,
          planned: const [],
          replacing: const [],
        ),
        applied,
        unresolved,
      );
    }
    final moved = _adapter.movedStundenFromResult(
      result: result,
      placedById: byId,
    );
    return _editResult(
      PlanProposal(
        feasible: true,
        nothingToPlan: moved.isEmpty && replacing.isEmpty,
        planned: moved,
        replacing: replacing,
      ),
      applied,
      unresolved,
    );
  }

  /// Chat-to-edit re-solve (§7): re-place the current plan honouring [pins]
  /// (`unitId → target coord`, from [currentPlacedUnits]) while disturbing as
  /// few other lessons as possible (the `KeepAtSlot` objective). The returned
  /// proposal's `planned` are the **moved** docs (existing ids/revs); `replacing`
  /// is empty. `nothingToPlan` when the pins changed nothing; `feasible: false`
  /// when no valid arrangement honours the pins.
  Future<PlanProposal> resolveEdit({
    required List<({String unitId, SlotCoord to})> pins,
    Set<String>? scopeKlasseIds,
  }) async {
    final placed = currentPlacedUnits(scopeKlasseIds: scopeKlasseIds);
    final byId = {for (final p in placed) p.unit.id: p};
    final validPins = [
      for (final pin in pins)
        if (byId.containsKey(pin.unitId)) pin,
    ];
    if (placed.isEmpty || validPins.isEmpty) {
      return PlanProposal(
        feasible: false,
        nothingToPlan: true,
        planned: const [],
        replacing: const [],
      );
    }
    final pinnedIds = {for (final pin in validPins) pin.unitId};

    final settings = wall.projectSettings.value;
    final numDays = (settings?.includeSaturday ?? false) ? 6 : 5;
    final numSlots = settings?.slotsPerDay ?? 8;

    final input = SolverInput(
      numDays: numDays,
      numSlots: numSlots,
      units: [for (final p in placed) p.unit],
      constraints: [
        for (final pin in validPins)
          PinSlot(unitId: pin.unitId, coord: pin.to, label: 'verschoben'),
      ],
      softConstraints: [
        for (final p in placed)
          if (!pinnedIds.contains(p.unit.id))
            KeepAtSlot(unitId: p.unit.id, coord: p.coord, label: 'bleibt'),
      ],
    );

    final result = await compute(solvePlanInIsolate, input);
    if (!result.feasible) {
      return PlanProposal(
        feasible: false,
        nothingToPlan: false,
        planned: const [],
        replacing: const [],
      );
    }
    final moved = _adapter.movedStundenFromResult(
      result: result,
      placedById: byId,
    );
    return PlanProposal(
      feasible: true,
      nothingToPlan: moved.isEmpty,
      planned: moved,
      replacing: const [],
    );
  }

  /// Load the user's remembered Planer state, or `null` when nothing was saved
  /// yet. The mode is **not** returned — it lives on the active preset
  /// ([PlanPresetDoc.mode]); [activePresetId] and the [autosave] preference are
  /// what the sidebar consumes.
  Future<
    ({
      Set<String> klasseIds,
      String nlConstraints,
      String? activePresetId,
      bool autosave,
    })?
  >
  loadSettings() async {
    final doc = await wall.loadPlanSettings();
    if (doc == null) return null;
    return (
      klasseIds: doc.selectedKlasseIds.toSet(),
      nlConstraints: doc.nlConstraints,
      activePresetId: doc.activePresetId,
      autosave: doc.autosave,
    );
  }

  /// Remember the per-user Planer state for next time: the active preset and the
  /// [autosave] preference. The generation mode is not persisted here — it
  /// belongs to the preset ([PlanPresetDoc.mode]).
  Future<void> saveSettings({
    required Set<String> klasseIds,
    String nlConstraints = '',
    String? activePresetId,
    required bool autosave,
  }) => wall.savePlanSettings(
    selectedKlasseIds: klasseIds.toList(),
    nlConstraints: nlConstraints,
    activePresetId: activePresetId,
    autosave: autosave,
  );
}
