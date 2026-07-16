// Solver RELIABILITY probe (not a `_test.dart` file on purpose — excluded from
// the default `flutter test` run; invoke explicitly:
//
//   flutter test test/planner/solver_reliability_probe.dart
//
// Why it exists: the app runs one *fixed* seed, so on any given instance it
// either always solves it or always fails. This probe sweeps many seeds over
// the SAME real instance to measure how *seed-robust* the search is — i.e. what
// fraction of the "luck draws" find a plan within budget. A high rate means the
// strategy solves the instance no matter the seed (robust); a low rate means
// success hinges on a lucky seed, which on a different user instance could be an
// unlucky one. This is our stand-in for "many different user situations" until a
// varied-instance generator exists. Optimising for reliability = pushing this
// fraction toward 100%.
//
// It measures the SEED phase only (hard constraints, no soft objective): the
// seed decides feasibility, the optimise pass only trims soft cost, so hard-only
// feasibility == what the user sees as "a plan was found", and it's far faster.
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

final _log = Logger('solver_reliability_probe');

/// Budget per seed. Kept below the app's 5M so the sweep stays bounded; a seed
/// that can't find a plan in this many steps counts as a reliability miss.
const _budgetPerSeed = 3000000;

/// How many distinct seeds to sweep.
const _seedCount = 16;

SolverInput _loadHardOnlyInput() {
  final root =
      jsonDecode(File('schuljahr_testdaten.json').readAsStringSync())
          as Map<String, dynamic>;
  final docs = (root['docs'] as List).cast<Map<String, dynamic>>();
  final stunden = <Stunde>[];
  final klassen = <Klasse>[];
  final lehrer = <Lehrer>[];
  final raeume = <Raum>[];
  final blueprints = <PreplanBlueprint>[];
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
      case 'projectSettings':
        settings = ProjectSettings.fromMap(doc);
    }
  }
  final numDays = (settings?.includeSaturday ?? false) ? 6 : 5;
  final numSlots = settings?.slotsPerDay ?? 8;
  final catalog = EntityCatalog(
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
    blueprintLabels: const {},
  );
  final specs = <ConstraintSpec>[
    for (final m in defaultPlanConstraintSpecMaps) ?constraintSpecFromJson(m),
  ];
  final req = buildPlanRequest(
    allBlueprints: blueprints,
    realRaw: const {},
    klassenRaum: {
      for (final k in klassen)
        if (k.id != null) k.id!: k.klassenRaumId,
    },
    allStunden: stunden,
    selectedKlasseIds: {
      for (final k in klassen)
        if (k.id != null && k.name != 'BG') k.id!,
    },
    mode: GenerateMode.replace,
    numDays: numDays,
    numSlots: numSlots,
    constraintSpecs: specs,
    catalog: catalog,
  );
  // Strip the soft objective → measure the feasibility seed only.
  return SolverInput(
    numDays: req.input.numDays,
    numSlots: req.input.numSlots,
    units: req.input.units,
    obstacles: req.input.obstacles,
    constraints: req.input.constraints,
  );
}

void main() {
  test('seed sweep: fraction of seeds that find a plan within budget', () {
    final input = _loadHardOnlyInput();
    _log.info(
      'instance: units=${input.units.length} '
      'hard=${input.constraints.length} budget=$_budgetPerSeed',
    );

    var solved = 0;
    final solvedSteps = <int>[];
    var totalMs = 0;
    for (var seed = 1; seed <= _seedCount; seed++) {
      var steps = 0;
      final solver = TimetableSolver(
        maxSteps: _budgetPerSeed,
        seed: seed,
        progressEvery: 200000,
        onProgress: (s, _) => steps = s,
      );
      final sw = Stopwatch()..start();
      final r = solver.solve(input);
      sw.stop();
      totalMs += sw.elapsedMilliseconds;
      if (r.feasible) {
        solved++;
        solvedSteps.add(steps);
      }
      _log.info(
        'seed $seed: ${r.feasible ? 'OK' : 'MISS'} '
        'deepest=${solver.deepestPlaced}/${input.units.length} '
        'steps~$steps ms=${sw.elapsedMilliseconds}',
      );
    }
    solvedSteps.sort();
    final median = solvedSteps.isEmpty
        ? -1
        : solvedSteps[solvedSteps.length ~/ 2];
    _log.info('══════════════════════════════════════════════');
    _log.info(
      'RELIABILITY: solved $solved/$_seedCount seeds '
      '(${(100 * solved / _seedCount).round()}%)  '
      'median-steps-when-solved=$median  total=${totalMs}ms',
    );
    _log.info('══════════════════════════════════════════════');

    // Guard: a big reliability drop should fail loudly. Threshold intentionally
    // conservative — raise it as the strategy improves.
    expect(
      solved,
      greaterThanOrEqualTo(_seedCount ~/ 2),
      reason:
          'seed-robustness regressed: only $solved/$_seedCount seeds solved',
    );
  });
}
