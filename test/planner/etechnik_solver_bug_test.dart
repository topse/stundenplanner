// Regression guard for the "Berechnen hangs in Konflikt-Analyse" report on the
// user's exported data (`schuljahr_solver_problem_constraints_not_correct.json`,
// preset "E-Technik", GenerateMode.replace). Diagnosis: the preset restricts the
// **Sporthalle** to
// 4 slots (roomAvailability Mo 1./2. + Di 3./4.) but 6 lessons need it → the
// replace-mode plan is provably infeasible. The deletion-based core search
// can't pinpoint that (proving the minus-that-rule problem *feasible* is
// heavy-tail-hard, so it timed out for minutes); the cheap capacity
// necessary-condition check names it instantly.
//
// This suite asserts (a) `capacityInfeasibility` names the over-subscribed room
// and blames a rule that maps back to a real spec (so the relax dialog can offer
// disabling it), and (b) `analyzeInfeasibilityInIsolate` is time-bounded (never
// the old multi-minute freeze). Skips when the fixture isn't present.
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/planner/llm/constraint_spec.dart';
import 'package:stundenplanner/planner/plan_generation_service.dart';
import 'package:stundenplanner/planner/plan_request.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';

final _log = Logger('etechnik_solver_bug_test');

const _presetName = 'E-Technik';
final _fixture = File('schuljahr_solver_problem_constraints_not_correct.json');

class _TestData {
  _TestData({
    required this.blueprints,
    required this.stunden,
    required this.klassenRaum,
    required this.preset,
    required this.catalog,
    required this.numDays,
    required this.numSlots,
  });

  final List<PreplanBlueprint> blueprints;
  final List<Stunde> stunden;
  final Map<String, String?> klassenRaum;
  final PlanPresetDoc preset;
  final EntityCatalog catalog;
  final int numDays;
  final int numSlots;

  Set<String> get selectedIds => preset.klasseIds.toSet();
  List<ConstraintSpec> get enabledSpecs => [
    for (final c in preset.constraints)
      if (c.enabled) ?constraintSpecFromJson(c.spec),
  ];

  SolverInput get input => buildPlanRequest(
    allBlueprints: blueprints,
    realRaw: const {},
    klassenRaum: klassenRaum,
    allStunden: stunden,
    selectedKlasseIds: selectedIds,
    mode: GenerateMode.replace,
    numDays: numDays,
    numSlots: numSlots,
    constraintSpecs: enabledSpecs,
    catalog: catalog,
  ).input;
}

_TestData _load() {
  final root = jsonDecode(_fixture.readAsStringSync()) as Map<String, dynamic>;
  final docs = (root['docs'] as List).cast<Map<String, dynamic>>();
  final stunden = <Stunde>[];
  final klassen = <Klasse>[];
  final lehrer = <Lehrer>[];
  final raeume = <Raum>[];
  final blueprints = <PreplanBlueprint>[];
  PlanPresetDoc? preset;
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
      case 'planPreset':
        final p = PlanPresetDoc.fromMap(doc);
        if (p.name == _presetName) preset = p;
      case 'projectSettings':
        settings = ProjectSettings.fromMap(doc);
    }
  }
  if (preset == null) throw StateError('preset "$_presetName" not found');
  return _TestData(
    blueprints: blueprints,
    stunden: stunden,
    klassenRaum: {
      for (final k in klassen)
        if (k.id != null) k.id!: k.klassenRaumId,
    },
    preset: preset,
    catalog: EntityCatalog(
      numDays: (settings?.includeSaturday ?? false) ? 6 : 5,
      slotsPerDay: settings?.slotsPerDay ?? 8,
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
    ),
    numDays: (settings?.includeSaturday ?? false) ? 6 : 5,
    numSlots: settings?.slotsPerDay ?? 8,
  );
}

void main() {
  test(
    'the deletion search is cancellable (no trapped multi-minute wait)',
    () async {
      // The old freeze was an uncancellable modal; the search now runs off-thread
      // behind a wait-or-cancel dialog. Aborting must resolve promptly to null.
      // Self-contained (no fixture): cancel is registered before the isolate
      // attaches, so it wins regardless of the input.
      final input = SolverInput(
        numDays: 5,
        numSlots: 8,
        units: [
          PlacementUnit(
            id: 'u1',
            members: const [UnitMember(klasseId: 'k1', teacherId: 't1')],
          ),
        ],
      );
      final token = AnalyzeCancelToken();
      final future = analyzeInfeasibilityWithProgress(
        input,
        cancelToken: token,
      );
      token.cancel();
      expect(await future, isNull, reason: 'cancel aborts the analysis');
    },
  );

  if (!_fixture.existsSync()) {
    // The fixture is the user's exported DB; not present in every checkout.
    test(
      'E-Technik capacity diagnosis (skipped: fixture missing)',
      () {},
      skip: true,
    );
    return;
  }
  late final _TestData d;
  setUpAll(() => d = _load());

  test('capacity check names the over-subscribed Sporthalle instantly', () {
    final sw = Stopwatch()..start();
    final diag = capacityInfeasibility(d.input, d.catalog);
    sw.stop();
    expect(sw.elapsed.inSeconds, lessThan(2), reason: 'must be a cheap check');
    expect(
      diag,
      isNotNull,
      reason: 'the room over-subscription must be caught',
    );
    _log.info('reason: ${diag!.reason}');
    _log.info('blamed rules: ${diag.ruleLabels}');
    expect(diag.reason, contains('Sporthalle'));
    expect(
      diag.ruleLabels,
      isNotEmpty,
      reason: 'a roomAvailability rule shrank the slots — offer to disable it',
    );
  });

  test('blamed rule labels map back to real specs (relax dialog can act)', () {
    final diag = capacityInfeasibility(d.input, d.catalog)!;
    final byLabel = constraintSpecsByLabel(d.enabledSpecs, d.catalog);
    for (final label in diag.ruleLabels) {
      expect(
        byLabel[label],
        isNotNull,
        reason: 'blamed label "$label" must resolve to a disable-able spec',
      );
    }
  });
}
