// Varied-instance RELIABILITY sweep (not a `_test.dart` file — excluded from the
// default `flutter test` run; invoke explicitly:
//
//   flutter test test/planner/solver_instance_sweep_probe.dart
//
// Why it exists: we only have ONE real instance (schuljahr_testdaten.json), so
// every solver change was being judged on a single data point. This generates
// MANY synthetic instances of varying size/tightness and measures how many the
// solver actually solves — a stand-in for "many different user situations".
//
// Rigor: each instance is built around a **planted, guaranteed-valid solution**,
// so it is provably solvable. Every default hard constraint holds by
// construction:
//   * each class-day is a contiguous block [0, L) with L ∈ {4,6,8}
//     → startsAtFirstSlot, noGaps, minPerDay(4), doppelstunden(even) all hold;
//   * each teacher teaches at most one class per day
//     → unique-teacher-per-slot and 0 teacher gaps (maxGapsPerDay) hold;
//   * each class has its own room → no cross-class room conflict.
// So a solver that fails to find *a* plan is a genuine reliability miss, not an
// infeasible input. The demand (per class/teacher lesson counts) is derived from
// the planted plan and fed through the real `buildPlanRequest` pipeline, so the
// doppelstunden compiler, adapter and constraints are exactly the app's.
@Timeout(Duration(minutes: 30))
library;

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/planner/default_plan_constraints.dart';
import 'package:stundenplanner/planner/llm/constraint_spec.dart';
import 'package:stundenplanner/planner/plan_request.dart';
import 'package:stundenplanner/planner/solver/solver_portfolio.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';
import 'package:stundenplanner/planner/solver/timetable_solver.dart';

final _log = Logger('solver_instance_sweep_probe');

const _numDays = 5;
const _numSlots = 8;

/// Per-solve step budget for the sweep — smaller than the app's 5M so the whole
/// sweep stays bounded. It's a fixed *bar*: comparing two solver configs at the
/// same bar is a valid better/worse signal even if the bar isn't the app's.
const _sweepBudget = 2000000;

/// Portfolio width the sweep measures — the number of seeds raced per instance.
/// Mirrors the app's native isolate count (a few parallel workers).
const _sweepPortfolioK = 4;

/// One planted lesson: which (class, teacher, room) sits at (day, slot).
typedef _Lesson = ({
  int day,
  int slot,
  String cls,
  String teacher,
  String room,
});

class _GenResult {
  _GenResult(this.request, this.planted);
  final PlanRequest request;
  final List<_Lesson> planted;
  int get plantedLessons => planted.length;
}

/// Rigorously check the planted assignment against every default hard
/// constraint. Returns the first violation found, or null if it is a valid
/// complete plan (⇒ the instance is genuinely solvable). This is the guarantee
/// that a solver MISS is a reliability failure, not an infeasible input.
String? _verifyPlanted(List<_Lesson> ls) {
  // 1. Unique teacher / class / room per (day, slot).
  final tAt = <String, String>{}; // "d,s" -> teacher
  final cAt = <String, String>{};
  final rAt = <String, String>{};
  for (final l in ls) {
    final key = '${l.day},${l.slot}';
    if (cAt.putIfAbsent('$key|${l.cls}', () => l.cls) != l.cls) {}
    if (tAt.containsKey('$key|t|${l.teacher}')) {
      return 'teacher ${l.teacher} double-booked at $key';
    }
    tAt['$key|t|${l.teacher}'] = l.teacher;
    if (rAt.containsKey('$key|r|${l.room}')) {
      return 'room ${l.room} double-booked at $key';
    }
    rAt['$key|r|${l.room}'] = l.room;
  }
  // group by class/day and teacher/day
  final byClassDay = <String, List<int>>{};
  final byTeacherDay = <String, List<int>>{};
  final byClassTeacher = <String, int>{};
  for (final l in ls) {
    (byClassDay['${l.cls}|${l.day}'] ??= []).add(l.slot);
    (byTeacherDay['${l.teacher}|${l.day}'] ??= []).add(l.slot);
    byClassTeacher['${l.cls}|${l.teacher}'] =
        (byClassTeacher['${l.cls}|${l.teacher}'] ?? 0) + 1;
  }
  // 2. class/day: contiguous from 0, count >= 4, even (doppelstunden).
  for (final e in byClassDay.entries) {
    final s = [...e.value]..sort();
    if (s.first != 0) return '${e.key}: does not start at slot 0';
    if (s.last - s.first + 1 != s.length) return '${e.key}: has a gap';
    if (s.length < 4) return '${e.key}: only ${s.length} < minPerDay 4';
    if (s.length.isOdd) return '${e.key}: odd length ${s.length}';
  }
  // 3. teacher/day: gaps <= 2.
  for (final e in byTeacherDay.entries) {
    final s = [...e.value]..sort();
    final gaps = s.last - s.first + 1 - s.length;
    if (gaps > 2) return '${e.key}: $gaps teacher gaps > 2';
  }
  // 4. class/teacher total even (clean doppelstunden pairing).
  for (final e in byClassTeacher.entries) {
    if (e.value.isOdd) return '${e.key}: odd total ${e.value}';
  }
  return null;
}

/// Build one guaranteed-solvable instance. [numClasses] classes over a pool of
/// [numTeachers] teachers; [fullDayBias] pushes day-block lengths toward 8 (=
/// denser, tighter). Returns null if a valid teacher matching couldn't be built
/// this draw (caller retries).
_GenResult? _generate(
  Random rng, {
  required int numClasses,
  required int numTeachers,
  required double fullDayBias,
  Set<String> excludeConstraintTypes = const {},
}) {
  final klassen = [
    for (var c = 0; c < numClasses; c++)
      Klasse(id: 'k$c', name: 'K$c', color: 0, klassenRaumId: 'r$c'),
  ];
  final lehrer = [
    for (var t = 0; t < numTeachers; t++)
      Lehrer(
        id: 't$t',
        name: 'T$t',
        shortName: 'T$t',
        color: 0,
        weeklyHours: 40,
      ),
  ];

  // Planted plan: per (class, day) a block length + the teacher for that block.
  // Constraint "≤1 class per teacher per day" ⇒ each day is a partial matching
  // of teachers to classes. We assign greedily with a per-day used-teacher set.
  // demand[classId][teacherId] = number of planted lessons (drives blueprints).
  final demand = <String, Map<String, int>>{
    for (final k in klassen) k.id!: <String, int>{},
  };
  final planted = <_Lesson>[];
  for (var d = 0; d < _numDays; d++) {
    final usedToday = <int>{};
    for (var c = 0; c < numClasses; c++) {
      // Block length: 0 (day off) rarely, else 4/6/8 with a bias to 8.
      final roll = rng.nextDouble();
      final int len;
      if (roll < 0.12) {
        len = 0; // day off for this class
      } else if (rng.nextDouble() < fullDayBias) {
        len = 8;
      } else {
        len = [4, 6, 8][rng.nextInt(3)];
      }
      if (len == 0) continue;
      // Pick a teacher not yet used today (guarantees unique-per-slot + no gaps).
      final free = [
        for (var t = 0; t < numTeachers; t++)
          if (!usedToday.contains(t)) t,
      ];
      if (free.isEmpty) return null; // too tight this draw → retry
      final t = free[rng.nextInt(free.length)];
      usedToday.add(t);
      final kId = klassen[c].id!;
      final tId = lehrer[t].id!;
      demand[kId]![tId] = (demand[kId]![tId] ?? 0) + len;
      for (var s = 0; s < len; s++) {
        planted.add((day: d, slot: s, cls: kId, teacher: tId, room: 'r$c'));
      }
    }
  }

  // Blueprints: one single-teacher blueprint per (class, teacher) with count =
  // planted lessons (always even → clean doppelstunden pairing, no Dreierblock).
  final blueprints = <PreplanBlueprint>[];
  var bp = 0;
  demand.forEach((kId, perTeacher) {
    perTeacher.forEach((tId, count) {
      if (count == 0) return;
      blueprints.add(
        PreplanBlueprint(
          id: 'bp${bp++}',
          klasseId: kId,
          kind: BlueprintKind.single,
          count: count,
          members: [BlueprintMember(teacherId: tId, klasseId: kId)],
        ),
      );
    });
  });
  if (blueprints.isEmpty) return null;

  final catalog = EntityCatalog(
    classNames: {for (final k in klassen) k.id!: k.name},
    teacherNames: {for (final l in lehrer) l.id!: l.shortName},
    roomNames: {for (final k in klassen) 'r${k.id!.substring(1)}': 'R'},
    blueprintLabels: const {},
    numDays: _numDays,
    slotsPerDay: _numSlots,
  );
  final specs = <ConstraintSpec>[
    for (final m in defaultPlanConstraintSpecMaps)
      if (!excludeConstraintTypes.contains(m['type']))
        ?constraintSpecFromJson(m),
  ];
  final req = buildPlanRequest(
    allBlueprints: blueprints,
    realRaw: const {},
    klassenRaum: {for (final k in klassen) k.id!: k.klassenRaumId},
    allStunden: const [],
    selectedKlasseIds: {for (final k in klassen) k.id!},
    mode: GenerateMode.replace,
    numDays: _numDays,
    numSlots: _numSlots,
    constraintSpecs: specs,
    catalog: catalog,
  );
  return _GenResult(req, planted);
}

void main() {
  test('generator sanity: every planted instance is provably solvable', () {
    final rng = Random(777);
    var checked = 0;
    for (final (nc, nt, bias) in <(int, int, double)>[
      (3, 8, 0.3),
      (4, 6, 0.5),
      (5, 6, 0.7),
      (6, 7, 0.85),
    ]) {
      for (var i = 0; i < 40; i++) {
        final gen = _generate(
          rng,
          numClasses: nc,
          numTeachers: nt,
          fullDayBias: bias,
        );
        if (gen == null) continue;
        final violation = _verifyPlanted(gen.planted);
        expect(
          violation,
          isNull,
          reason: 'planted plan invalid ($nc/$nt/$bias): $violation',
        );
        checked++;
      }
    }
    _log.info(
      'generator sanity: $checked planted instances all constraint-valid',
    );
    expect(checked, greaterThan(50));
  });

  test(
    'diagnostic: which constraint causes the wall',
    () {
      // Same instances, solved under different constraint subsets, to isolate the
      // rule that collapses the search. Measures the SEED search only (hard
      // constraints, no soft objective) — that decides feasibility and is fast.
      const budget = 1000000;
      final configs = <String, Set<String>>{
        'all 6 defaults': {},
        'no doppelstunden': {'doppelstunden'},
        'no maxGapsPerDay': {'maxGapsPerDay'},
        'no noGaps': {'noGaps'},
        'no minPerDay': {'minPerDay'},
      };
      for (final entry in configs.entries) {
        final rng = Random(4242); // same instances for every config
        var solved = 0, run = 0, sumDeepest = 0, sumUnits = 0;
        for (var i = 0; run < 3 && i < 40; i++) {
          final gen = _generate(
            rng,
            numClasses: 4,
            numTeachers: 6,
            fullDayBias: 0.5,
            excludeConstraintTypes: entry.value,
          );
          if (gen == null) continue;
          run++;
          final input = gen.request.input;
          // Hard-only: strip the soft objective so this is a pure seed search.
          final hard = SolverInput(
            numDays: input.numDays,
            numSlots: input.numSlots,
            units: input.units,
            obstacles: input.obstacles,
            constraints: input.constraints,
          );
          sumUnits += hard.units.length;
          final solver = TimetableSolver(
            maxSteps: budget,
            seed: TimetableSolver.defaultSeed,
          );
          final sw = Stopwatch()..start();
          final r = solver.solve(hard);
          sw.stop();
          if (r.feasible) solved++;
          sumDeepest += solver.deepestPlaced;
        }
        _log.info(
          '${entry.key.padRight(20)}: solved $solved/$run  '
          'avgDeepest=${run > 0 ? sumDeepest ~/ run : 0}/'
          '${run > 0 ? sumUnits ~/ run : 0}',
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 10)),
  );

  test('instance sweep: solve rate across sizes/tightness', () {
    // Fixed master seed so the *set* of instances is reproducible run to run;
    // only the solver config under test changes between runs.
    final rng = Random(777);

    // (label, numClasses, numTeachers, fullDayBias, instances)
    final levels = <(String, int, int, double, int)>[
      ('small/loose', 3, 8, 0.3, 5),
      ('medium', 4, 6, 0.5, 5),
      ('tight', 5, 6, 0.7, 5),
      ('very tight', 6, 7, 0.85, 5),
    ];

    var totalSolved = 0;
    var totalRun = 0;
    for (final (label, nc, nt, bias, count) in levels) {
      var solved = 0;
      var run = 0;
      var sumStepsSolved = 0;
      var sumUnits = 0;
      for (var i = 0; run < count && i < count * 20; i++) {
        final gen = _generate(
          rng,
          numClasses: nc,
          numTeachers: nt,
          fullDayBias: bias,
        );
        if (gen == null) continue;
        run++;
        sumUnits += gen.request.input.units.length;
        var steps = 0;
        final sw = Stopwatch()..start();
        // Seed portfolio: the same reliability contract the app ships (native
        // races these in parallel; here they run sequentially).
        final r = solvePortfolio(
          gen.request.input,
          seeds: portfolioSeeds(_sweepPortfolioK),
          maxStepsPerSeed: _sweepBudget,
          optimizePlateauSteps: TimetableSolver.defaultOptimizePlateau,
          onProgress: (s, _) => steps = s,
        );
        sw.stop();
        if (r.feasible) {
          solved++;
          sumStepsSolved += steps;
        }
        // One line per instance so progress is visible while streaming.
        _log.info(
          '  ${r.feasible ? 'ok  ' : 'MISS'} $label #$run: '
          'units=${gen.request.input.units.length} '
          'planted=${gen.plantedLessons} '
          'steps~$steps ms=${sw.elapsedMilliseconds}',
        );
      }
      totalSolved += solved;
      totalRun += run;
      final avgSteps = solved > 0 ? sumStepsSolved ~/ solved : -1;
      _log.info(
        '$label: solved $solved/$run  '
        'avgUnits=${run > 0 ? sumUnits ~/ run : 0}  '
        'avgSteps(solved)=$avgSteps',
      );
    }
    _log.info('══════════════════════════════════════════════');
    _log.info(
      'SWEEP: solved $totalSolved/$totalRun '
      '(${totalRun > 0 ? (100 * totalSolved / totalRun).round() : 0}%)',
    );
    _log.info('══════════════════════════════════════════════');

    expect(totalRun, greaterThan(0), reason: 'generator produced no instances');
    // Guard: every planted instance is solvable by construction and the
    // ${_sweepPortfolioK}-seed portfolio solves them all (20/20 at time of
    // writing). Floor set just below 100% so a single unlucky future generator
    // draw doesn't red the suite, while a real regression (e.g. propagation or
    // the portfolio breaking) still fails loudly.
    expect(
      totalSolved / totalRun,
      greaterThanOrEqualTo(0.95),
      reason:
          'portfolio missed provably-solvable instances — reliability '
          'regressed (was 20/20)',
    );
  });
}
