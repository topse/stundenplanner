// Diagnoses the reported failure: with `schuljahr_testdaten.json` (BG blocks
// teacher slots; EBT / EIT / EEG are to be planned), a full replan
// (GenerateMode.replace) of the three classes with the app's real **Standard
// preset** (the software defaults in `defaultPlanConstraintSpecMaps`, NOT the
// JSON's planConstraint docs) finds no plan.
//
// The suite walks the exact app pipeline (backup docs → buildPlanRequest →
// TimetableSolver) layer by layer, so a red test names the layer at fault:
//
//  1. data + scoping sanity (counts, every default rule parses)
//  2. capacity necessary-conditions (per class / teacher / room demand vs
//     slots left free by BG) — pure arithmetic, no solver
//  3. wall invariants only (no rules)            → must be feasible
//  4. each default rule alone (hard part only)   → must be feasible
//  5. all default rules together, hard only      → must be feasible; if not,
//     a rule-level deletion core names the minimal conflicting rule set
//  6. the app's actual configuration (hard + soft, branch-and-bound, default
//     step budget) — the direct reproduction of "Berechnen" failing
//
// Solver runs distinguish "proven infeasible" from "step budget exhausted"
// (the solver reports both as infeasible; the app shows both as "kein Plan").
@Timeout(Duration(minutes: 30))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/planner/default_plan_constraints.dart';
import 'package:stundenplanner/planner/llm/constraint_spec.dart';
import 'package:stundenplanner/planner/plan_request.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';
import 'package:stundenplanner/planner/solver/timetable_solver.dart';

final _log = Logger('testdata_replan_test');

/// The solver budget the app runs with — pinned to the solver's real default
/// so this suite can't silently drift from the app config.
const _appMaxSteps = TimetableSolver.defaultMaxSteps;

/// Smaller budget for the many exploratory solves (per-rule / deletion core),
/// so the suite stays bounded even when several runs exhaust their budget.
const _probeMaxSteps = 2000000;

class _TestData {
  _TestData({
    required this.stunden,
    required this.klassen,
    required this.lehrer,
    required this.raeume,
    required this.blueprints,
    required this.constraintDocs,
    required this.numDays,
    required this.numSlots,
  });

  final List<Stunde> stunden;
  final List<Klasse> klassen;
  final List<Lehrer> lehrer;
  final List<Raum> raeume;
  final List<PreplanBlueprint> blueprints;
  final List<PlanConstraintDoc> constraintDocs;
  final int numDays;
  final int numSlots;

  late final Map<String, String?> klassenRaum = {
    for (final k in klassen)
      if (k.id != null) k.id!: k.klassenRaumId,
  };

  /// The user's scenario: BG stays fixed, the other three get replanned.
  late final Set<String> selectedIds = {
    for (final k in klassen)
      if (k.id != null && k.name != 'BG') k.id!,
  };

  late final EntityCatalog catalog = EntityCatalog(
    classNames: {
      for (final k in klassen)
        if (k.id != null) k.id!: k.name,
    },
    teacherNames: {
      for (final l in lehrer)
        if (l.id != null) l.id!: l.shortName,
    },
    roomNames: {
      for (final r in raeume)
        if (r.id != null) r.id!: r.name,
    },
    blueprintLabels: {
      for (final b in blueprints)
        if (b.id != null) b.id!: _blueprintLabel(b),
    },
  );

  String _blueprintLabel(PreplanBlueprint b) {
    final klasseName = {for (final k in klassen) k.id: k.name};
    final lehrerName = {for (final l in lehrer) l.id: l.shortName};
    final kls = {
      for (final m in b.members) klasseName[m.klasseId] ?? m.klasseId,
    };
    final tea = {
      for (final m in b.members) lehrerName[m.teacherId] ?? m.teacherId,
    };
    return '${kls.join('/')} · ${tea.join('+')} ×${b.count}';
  }

  /// The app's real **Standard preset** — the software defaults from
  /// `defaultPlanConstraintSpecMaps`, exactly the spec set the sidebar feeds the
  /// solver for the built-in preset.
  ///
  /// We deliberately do **not** read the `planConstraint` docs baked into the
  /// JSON: those drift the moment a new default is added (e.g. `minPerDay=4` was
  /// added to the defaults but never re-exported into the fixture), which is
  /// exactly how this suite went green while the app failed. Pin to the code.
  late final List<ConstraintSpec> enabledSpecs = [
    for (final m in defaultPlanConstraintSpecMaps) ?constraintSpecFromJson(m),
  ];

  /// Default spec maps that fail to parse — the app would silently drop these.
  late final List<Map<String, dynamic>> unparseableDefaults = [
    for (final m in defaultPlanConstraintSpecMaps)
      if (constraintSpecFromJson(m) == null) m,
  ];
}

_TestData _loadTestData() {
  final file = File('schuljahr_testdaten.json');
  if (!file.existsSync()) {
    throw StateError(
      'schuljahr_testdaten.json must sit in the package root '
      '(cwd of `flutter test`)',
    );
  }
  final root = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final docs = (root['docs'] as List).cast<Map<String, dynamic>>();

  final stunden = <Stunde>[];
  final klassen = <Klasse>[];
  final lehrer = <Lehrer>[];
  final raeume = <Raum>[];
  final blueprints = <PreplanBlueprint>[];
  final constraintDocs = <PlanConstraintDoc>[];
  ProjectSettings? settings;
  for (final doc in docs) {
    switch (doc['!doc_type']) {
      case 'stunde':
        stunden.add(Stunde.fromMap(doc));
      case 'klasse':
        klassen.add(Klasse.fromMap(doc));
      case 'lehrer':
        lehrer.add(Lehrer.fromMap(doc));
      case 'raum':
        raeume.add(Raum.fromMap(doc));
      case 'preplanBlueprint':
        blueprints.add(PreplanBlueprint.fromMap(doc));
      case 'planConstraint':
        constraintDocs.add(PlanConstraintDoc.fromMap(doc));
      case 'projectSettings':
        settings = ProjectSettings.fromMap(doc);
    }
  }
  return _TestData(
    stunden: stunden,
    klassen: klassen,
    lehrer: lehrer,
    raeume: raeume,
    blueprints: blueprints,
    constraintDocs: constraintDocs,
    numDays: (settings?.includeSaturday ?? false) ? 6 : 5,
    numSlots: settings?.slotsPerDay ?? 8,
  );
}

/// The app's replace-mode problem for the three classes, with [specs] as the
/// active rules — the same call `PlanGenerationService.buildRequest` makes.
PlanRequest _requestWith(_TestData d, Iterable<ConstraintSpec> specs) =>
    buildPlanRequest(
      allBlueprints: d.blueprints,
      realRaw: const {}, // ignored in replace mode
      klassenRaum: d.klassenRaum,
      allStunden: d.stunden,
      selectedKlasseIds: d.selectedIds,
      mode: GenerateMode.replace,
      numDays: d.numDays,
      numSlots: d.numSlots,
      constraintSpecs: specs,
      catalog: d.catalog,
    );

class _SolveOutcome {
  _SolveOutcome({
    required this.result,
    required this.budgetExhausted,
    required this.elapsed,
    required this.incumbents,
    required this.bestCost,
  });

  final SolverResult result;

  /// True when the run hit [maxSteps] without proving infeasibility — the
  /// verdict is then "unknown within budget", not "no plan exists".
  final bool budgetExhausted;
  final Duration elapsed;

  /// How many complete plans the branch-and-bound pass recorded (0 on the
  /// feasibility-only path or when none was found).
  final int incumbents;
  final int? bestCost;

  String get verdict => result.feasible
      ? 'FEASIBLE'
      : budgetExhausted
      ? 'NO PLAN FOUND (step budget exhausted — undecided!)'
      : 'INFEASIBLE (proven)';
}

_SolveOutcome _solve(
  SolverInput input, {
  int maxSteps = _appMaxSteps,
  bool dropSoft = false,
}) {
  final effective = dropSoft
      ? SolverInput(
          numDays: input.numDays,
          numSlots: input.numSlots,
          units: input.units,
          obstacles: input.obstacles,
          constraints: input.constraints,
        )
      : input;
  var lastSteps = 0;
  var incumbents = 0;
  int? bestCost;
  const progressEvery = 250000;
  final solver = TimetableSolver(
    maxSteps: maxSteps,
    progressEvery: progressEvery,
    // Match the app: real solves run with randomized restarts (seeded) and the
    // optimise-plateau cutoff so a feasible plan is returned promptly.
    seed: TimetableSolver.defaultSeed,
    optimizePlateauSteps: TimetableSolver.defaultOptimizePlateau,
    onProgress: (steps, _) => lastSteps = steps,
    onIncumbent: (cost, _) {
      incumbents++;
      bestCost = cost;
    },
  );
  final sw = Stopwatch()..start();
  final result = solver.solve(effective);
  sw.stop();
  return _SolveOutcome(
    result: result,
    budgetExhausted: !result.feasible && lastSteps >= maxSteps - progressEvery,
    elapsed: sw.elapsed,
    incumbents: incumbents,
    bestCost: bestCost,
  );
}

String _fmt(_SolveOutcome o) =>
    '${o.verdict} in ${o.elapsed.inMilliseconds} ms'
    '${o.incumbents > 0 ? ' (${o.incumbents} incumbents, best cost ${o.bestCost})' : ''}';

void main() {
  late final _TestData d;
  setUpAll(() {
    d = _loadTestData();
  });

  test('data loads and the replan problem is scoped like in the app', () {
    expect(d.selectedIds, hasLength(3), reason: 'EBT, EIT, EEG');
    expect(
      d.unparseableDefaults,
      isEmpty,
      reason:
          'a default constraint spec no longer parses — the app would '
          'silently run without it: ${d.unparseableDefaults}',
    );

    final req = _requestWith(d, d.enabledSpecs);
    final bgStunden = d.stunden
        .where((s) => !d.selectedIds.contains(s.klasseId))
        .length;
    _log.info('grid: ${d.numDays} days × ${d.numSlots} slots');
    _log.info('units to place: ${req.input.units.length}');
    _log.info('obstacles (BG fixed lessons): ${req.input.obstacles.length}');
    _log.info(
      'hard constraints: ${req.input.constraints.length} '
      '(${req.input.constraints.map((c) => c.runtimeType).toSet()})',
    );
    _log.info('soft constraints: ${req.input.softConstraints.length}');
    _log.info(
      'active rules: '
      '${d.enabledSpecs.map((s) => s.label(d.catalog)).join(' | ')}',
    );

    expect(req.isEmpty, isFalse, reason: 'there must be blueprints in scope');
    expect(
      req.input.obstacles,
      hasLength(bgStunden),
      reason: 'replace mode keeps exactly the unselected classes fixed',
    );
    expect(
      req.replacing.map((s) => s.klasseId).toSet(),
      d.selectedIds,
      reason: 'replace mode deletes exactly the selected classes',
    );
  });

  test('capacity: demand fits per class / teacher / room around BG', () {
    final req = _requestWith(d, const []);
    final input = req.input;
    final gridSize = d.numDays * d.numSlots;

    final blockedByTeacher = <String, Set<SlotCoord>>{};
    final blockedByRoom = <String, Set<SlotCoord>>{};
    for (final o in input.obstacles) {
      (blockedByTeacher[o.teacherId] ??= {}).add(o.coord);
      if (o.roomId != null) (blockedByRoom[o.roomId!] ??= {}).add(o.coord);
    }

    final demandByKlasse = <String, int>{};
    final demandByTeacher = <String, int>{};
    final demandByRoom = <String, int>{};
    for (final u in input.units) {
      for (final k in u.klasseIds) {
        demandByKlasse[k] = (demandByKlasse[k] ?? 0) + 1;
      }
      for (final t in u.teacherIds) {
        demandByTeacher[t] = (demandByTeacher[t] ?? 0) + 1;
      }
      for (final r in u.roomIds) {
        demandByRoom[r] = (demandByRoom[r] ?? 0) + 1;
      }
    }

    final violations = <String>[];
    demandByKlasse.forEach((k, demand) {
      final name = d.catalog.className(k);
      _log.info('class $name: $demand lessons / $gridSize slots');
      if (demand > gridSize) violations.add('class $name: $demand > $gridSize');
    });
    demandByTeacher.forEach((t, demand) {
      final free = gridSize - (blockedByTeacher[t]?.length ?? 0);
      final name = d.catalog.resourceName(t);
      _log.info('teacher $name: demand $demand, free (after BG) $free');
      if (demand > free) violations.add('teacher $name: $demand > $free');
    });
    demandByRoom.forEach((r, demand) {
      final free = gridSize - (blockedByRoom[r]?.length ?? 0);
      final name = d.catalog.roomName(r);
      _log.info('room $name: demand $demand, free (after BG) $free');
      if (demand > free) violations.add('room $name: $demand > $free');
    });

    expect(
      violations,
      isEmpty,
      reason: 'over-subscribed resource(s) — infeasible regardless of rules',
    );
  });

  test('solver: wall invariants only (no rules) → a plan exists', () {
    final outcome = _solve(_requestWith(d, const []).input);
    _log.info('no rules: ${_fmt(outcome)}');
    expect(
      outcome.result.feasible,
      isTrue,
      reason:
          'even with zero rules no plan is found — the problem is '
          'structural (BG obstacles / blueprint demand), not the rules. '
          '${outcome.verdict}',
    );
  });

  test('solver: no default rule alone (hard part) is proven infeasible', () {
    // A budget-exhausted probe is a search-performance *warning*, not a
    // failure: the all-rules test below is the real feasibility witness (its
    // solution satisfies every rule individually). Only a *proven* infeasible
    // verdict means a rule genuinely can't hold on this data.
    final failures = <String>[];
    for (final spec in d.enabledSpecs) {
      final label = '${spec.runtimeType}: ${spec.label(d.catalog)}';
      final input = _requestWith(d, [spec]).input;
      if (input.constraints.isEmpty) {
        _log.info('$label → soft-only, skipped (cannot cause infeasibility)');
        continue;
      }
      final outcome = _solve(input, maxSteps: _probeMaxSteps, dropSoft: true);
      _log.info('$label → ${_fmt(outcome)}');
      if (!outcome.result.feasible && !outcome.budgetExhausted) {
        failures.add('$label → ${outcome.verdict}');
      }
    }
    expect(
      failures,
      isEmpty,
      reason:
          'these rules are individually unsatisfiable on this data:\n'
          '${failures.join('\n')}',
    );
  });

  test('solver: all default rules together (hard only) → a plan exists', () {
    final outcome = _solve(
      _requestWith(d, d.enabledSpecs).input,
      dropSoft: true,
    );
    _log.info('all rules, hard only: ${_fmt(outcome)}');
    if (!outcome.result.feasible) {
      // Rule-level deletion core (mirrors analyzeInfeasibilityInIsolate, but
      // at spec granularity so the result maps onto the sidebar toggles):
      // drop every rule not needed to keep the problem unsolvable; what's
      // left is a minimal conflicting set. With budget-exhausted probes the
      // core is indicative, not proven — the verdicts printed say which.
      var core = [...d.enabledSpecs];
      for (final spec in [...d.enabledSpecs]) {
        final trial = [
          for (final s in core)
            if (!identical(s, spec)) s,
        ];
        final probe = _solve(
          _requestWith(d, trial).input,
          maxSteps: _probeMaxSteps,
          dropSoft: true,
        );
        _log.info('without "${spec.label(d.catalog)}" → ${_fmt(probe)}');
        if (!probe.result.feasible) core = trial;
      }
      fail(
        'no plan under the combined default rules (${outcome.verdict}). '
        'Minimal conflicting rule set: '
        '${core.map((s) => s.label(d.catalog)).join(' + ')}',
      );
    }
  });

  test('solver: the app\'s actual run (hard + soft, branch-and-bound, '
      'default budget) → a plan is found', () {
    // Exactly what PlanGenerationService.solve gets from buildRequest: the
    // soft rules (spreadEvenly) switch the solver onto the branch-and-bound
    // path, where "no incumbent within the step budget" is reported as
    // infeasible — the suspected failure mode behind the user report.
    final outcome = _solve(_requestWith(d, d.enabledSpecs).input);
    _log.info('app configuration: ${_fmt(outcome)}');
    expect(
      outcome.result.feasible,
      isTrue,
      reason:
          'this is the reported bug: the hard-only tests above say '
          'whether a plan exists at all; if they are green and this is red, '
          'the branch-and-bound pass fails to find any incumbent within '
          '$_appMaxSteps steps (${outcome.verdict})',
    );
  });
}
