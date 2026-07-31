import 'dart:async';

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/db/stundenplanner_migration.dart';
import 'package:stundenplanner/db/user_settings_service.dart';
import 'package:watch_it/watch_it.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/planner/llm/constraint_spec.dart';
import 'package:stundenplanner/planner/llm/edit_spec.dart';
import 'package:stundenplanner/planner/plan_generation_service.dart';
import 'package:stundenplanner/planner/plan_request.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart' show SlotCoord;
import 'package:stundenplanner/wall/preplan_model.dart';
import 'package:stundenplanner/wall/timetable_data_model.dart';

import 'test_log.dart';

/// End-to-end coverage of the automatic-plan apply path against a real model +
/// local CouchDB: solve → applyGeneratedPlan → wall state, and the one-undo-entry
/// guarantee. The solver/mapper/scoping logic is covered purely in test/planner;
/// this proves the integration claims (write path + undo) only.
void main() {
  logProcessStart('plan_generation_test');
  enableTestLogging();
  late Directory dir;
  late LocalDartCouchServer server;
  late DartCouchDb db;
  late StreamController<ChangeEntry> wallChanges;
  late StreamController<ChangeEntry> preplanChanges;
  late TimetableDataModel wall;
  late PreplanModel preplan;
  UserSettingsService? settings;

  setUpAll(() {
    DartCouchDb.ensureInitialized();
    initializeMappers();
    // Disabled by default: the model's per-batch checker runs its view query
    // async and would race test teardown (same reason the sibling
    // preplan_model_test disables it). Tests that want to assert DB-level
    // validity call [expectSanityClean], which enables it only for one awaited
    // run against the settled DB.
    SanityChecker.enabled = false;
  });

  /// Run every DB invariant against the settled database, awaited so it can't
  /// race teardown. Throws [SanityViolation] on any violation — including the
  /// 1-based day/slot range check that an off-by-one in the planner trips.
  Future<void> expectSanityClean() async {
    SanityChecker.enabled = true;
    try {
      const SanityChecker().runAll(await SanitySnapshot.fromDb(db));
    } finally {
      SanityChecker.enabled = false;
    }
  }

  setUp(() async {
    dir = Directory(p.join(Directory.systemTemp.path,
        'sp_plangen_${DateTime.now().microsecondsSinceEpoch}'));
    server = LocalDartCouchServer(dir, migration: StundenplannerMigration());
    var existing = await server.db('testdb');
    if (existing == null) {
      await server.createDatabase('testdb');
      existing = await server.db('testdb');
    }
    db = existing!;
    wallChanges = StreamController<ChangeEntry>.broadcast();
    preplanChanges = StreamController<ChangeEntry>.broadcast();
  });

  tearDown(() async {
    preplan.dispose();
    wall.dispose(); // detaches its listener from the settings service first
    if (settings != null) {
      await settings!.settle(); // drain fire-and-forget puts before teardown
      if (di.isRegistered<UserSettingsService>()) {
        di.unregister<UserSettingsService>();
      }
      settings!.dispose();
      settings = null;
    }
    await wallChanges.close();
    await preplanChanges.close();
    await server.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Future<void> seedAndInit({
    List<Klasse> klassen = const [],
    List<Lehrer> lehrer = const [],
    List<Stunde> stunden = const [],
    List<PreplanBlueprint> blueprints = const [],
    String? username,
  }) async {
    for (final k in klassen) {
      await db.put(k);
    }
    for (final l in lehrer) {
      await db.put(l);
    }
    for (final s in stunden) {
      await db.put(s);
    }
    for (final b in blueprints) {
      await db.put(b);
    }
    // A session → register the per-user settings service (as the wall boot
    // does) so the model's Planer-settings delegators persist. Anonymous
    // (username null) → no service, and everything no-ops.
    if (username != null && username.isNotEmpty) {
      if (di.isRegistered<UserSettingsService>()) {
        di.unregister<UserSettingsService>();
      }
      settings = UserSettingsService(db, username);
      await settings!.start();
      di.registerSingleton<UserSettingsService>(settings!);
    }
    wall = TimetableDataModel(db: db, testChanges: wallChanges.stream);
    await wall.init();
    preplan = PreplanModel(db: db, wall: wall, testChanges: preplanChanges.stream);
    await preplan.init();
  }

  Klasse klasse(String id, String name) => Klasse(id: id, name: name, color: 0xFF000000);
  Lehrer lehr(String id) =>
      Lehrer(id: id, name: id, shortName: id, color: 0xFF000000, weeklyHours: 28);
  PreplanBlueprint single(String id, String klasse, String teacher, {int count = 1}) =>
      PreplanBlueprint(
        id: id,
        klasseId: klasse,
        kind: BlueprintKind.single,
        count: count,
        members: [BlueprintMember(teacherId: teacher, klasseId: klasse)],
      );

  test('replace: generates a valid plan, applied as one undo entry', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a'), klasse('K2', '10b')],
      lehrer: [lehr('T1'), lehr('T2')],
      blueprints: [
        single('b1', 'K1', 'T1', count: 2),
        single('b2', 'K2', 'T2', count: 1),
      ],
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);

    final request = service.buildRequest(
      selectedKlasseIds: {'K1', 'K2'},
      mode: GenerateMode.replace,
    );
    final proposal = await service.solve(request);
    expect(proposal.feasible, isTrue);
    expect(proposal.planned.length, 3);

    await service.apply(proposal);
    expect(wall.allStunden.length, 3, reason: '3 blueprint occurrences placed');
    // Every placed lesson is in the 1-based grid the rest of the app expects;
    // a 0-based off-by-one in the planner would land a doc at day/slot 0.
    expect(
        wall.allStunden.every((s) => s.day >= 1 && s.slot >= 1), isTrue,
        reason: 'planner output is 1-based');
    await expectSanityClean();
    expect(wall.canUndo.value, isTrue);

    // One undo entry: a single undo clears the entire generated plan.
    await wall.undo();
    expect(wall.allStunden, isEmpty);

    // Redo restores it in one step.
    await wall.redo();
    expect(wall.allStunden.length, 3);
  });

  test('replace: existing stunden of selected classes are cleared first', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1'), lehr('T9')],
      stunden: [
        Stunde(id: 'old', klasseId: 'K1', day: 4, slot: 7, teacherId: 'T9'),
      ],
      blueprints: [single('b1', 'K1', 'T1', count: 1)],
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);
    final request = service.buildRequest(
      selectedKlasseIds: {'K1'},
      mode: GenerateMode.replace,
    );
    final proposal = await service.solve(request);
    await service.apply(proposal);

    final remaining = wall.allStunden.toList();
    expect(remaining.length, 1);
    expect(remaining.single.teacherId, 'T1', reason: 'old T9 stunde replaced');
    await expectSanityClean();
  });

  test('adjust (warm): keeps existing, fills the gap, no deletes', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1')],
      stunden: [
        Stunde(id: 'have', klasseId: 'K1', day: 1, slot: 1, teacherId: 'T1'),
      ],
      blueprints: [single('b1', 'K1', 'T1', count: 3)],
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);
    final r = await service.solveAdjust(selectedKlasseIds: {'K1'});
    expect(r.proposal.feasible, isTrue);
    expect(r.proposal.replacing, isEmpty, reason: 'warm never deletes');

    await service.apply(r.proposal);
    expect(wall.allStunden.length, 3, reason: '1 kept + 2 gap-filled');
    final kept = wall.allStunden.firstWhere((s) => s.id == 'have');
    expect([kept.day, kept.slot], [1, 1], reason: 'no rule → kept in place');
    await expectSanityClean();
  });

  test('adjust (warm): moves an existing lesson that breaks a new rule', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1')],
      stunden: [
        // 1-based (1,1) == solver 0-based (0,0).
        Stunde(id: 'have', klasseId: 'K1', day: 1, slot: 1, teacherId: 'T1'),
      ],
      blueprints: [single('b1', 'K1', 'T1', count: 1)], // already satisfied
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);
    // Forbid T1 at day 0 slot 0 — exactly where 'have' sits, so warm must move
    // it (KeepAtSlot is soft and yields to the hard rule).
    final r = await service.solveAdjust(
      selectedKlasseIds: {'K1'},
      constraintSpecs: const [
        ForbidSlotSpec(resourceId: 'T1', slots: {0}, days: {0}),
      ],
    );
    expect(r.proposal.feasible, isTrue);

    await service.apply(r.proposal);
    expect(wall.allStunden.length, 1, reason: 'still one lesson, just moved');
    final moved = wall.allStunden.single;
    expect(moved.id, 'have', reason: 'same doc, moved (not recreated)');
    expect([moved.day, moved.slot] == [1, 1], isFalse,
        reason: 'forced off the forbidden slot');
    await expectSanityClean();
  });

  test('paired blueprint places a valid same-slot coupling group', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a'), klasse('K2', '10b')],
      lehrer: [lehr('T1'), lehr('T2')],
      blueprints: [
        PreplanBlueprint(
          id: 'sport',
          klasseId: 'K1',
          kind: BlueprintKind.paired,
          count: 1,
          members: [
            BlueprintMember(teacherId: 'T1', klasseId: 'K1'),
            BlueprintMember(teacherId: 'T2', klasseId: 'K2'),
          ],
        ),
      ],
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);
    final request = service.buildRequest(
      selectedKlasseIds: {'K1', 'K2'},
      mode: GenerateMode.replace,
    );
    final proposal = await service.solve(request);
    await service.apply(proposal);

    final placed = wall.allStunden.toList();
    expect(placed.length, 2);
    // Both members coupled, same group, same slot, distinct classes.
    final group = placed.first.couplingGroupId;
    expect(group, isNotNull);
    expect(placed.every((s) => s.couplingGroupId == group), isTrue);
    expect(placed.map((s) => (s.day, s.slot)).toSet().length, 1);
    expect(placed.map((s) => s.klasseId).toSet(), {'K1', 'K2'});
    // A well-formed cross-class same-slot coupling group passes every invariant.
    await expectSanityClean();
  });

  test('plan dialog settings persist per user across reopen', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a'), klasse('K2', '10b')],
      lehrer: [lehr('T1')],
      username: 'planner',
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);

    // First-ever open with a session: the settings doc reads its defaults
    // (empty selection, no active preset, autosave on) — the sidebar treats
    // that identically to "nothing remembered" and starts on Standard/empty.
    final first = await service.loadSettings();
    expect(first, isNotNull);
    expect(first!.klasseIds, isEmpty);
    expect(first.activePresetId, isNull);
    expect(first.autosave, isTrue);

    await service.saveSettings(
      klasseIds: {'K2'},
      nlConstraints: 'Klasse 10b keine Freistunden',
      autosave: false,
    );
    final restored = await service.loadSettings();
    expect(restored, isNotNull);
    expect(restored!.klasseIds, {'K2'});
    expect(restored.nlConstraints, 'Klasse 10b keine Freistunden');
    expect(restored.autosave, isFalse, reason: 'autosave preference round-trips');

    // Re-saving overwrites (exercises the load-existing-rev path, no 409).
    await service.saveSettings(klasseIds: {'K1'}, autosave: true);
    final again = await service.loadSettings();
    expect(again!.klasseIds, {'K1'});
    expect(again.nlConstraints, '', reason: 'rules cleared when omitted');
    expect(again.autosave, isTrue);
  });

  test('plan dialog settings are a no-op without a session', () async {
    await seedAndInit(klassen: [klasse('K1', '10a')], lehrer: [lehr('T1')]);
    final service = PlanGenerationService(wall: wall, preplan: preplan);
    await service.saveSettings(klasseIds: {'K1'}, autosave: true);
    expect(await service.loadSettings(), isNull);
  });

  test('buildCatalog: selected classes + all teachers + in-scope blueprints',
      () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a'), klasse('K2', '10b')],
      lehrer: [lehr('T1'), lehr('T2')],
      blueprints: [single('b1', 'K1', 'T1'), single('b2', 'K2', 'T2')],
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);
    final catalog = service.buildCatalog({'K1'});

    expect(catalog.classNames, {'K1': '10a'}, reason: 'only selected classes');
    expect(catalog.teacherNames.keys, containsAll(['T1', 'T2']),
        reason: 'any teacher may be named in a rule');
    expect(catalog.blueprintLabels.keys, ['b1'],
        reason: 'b2 belongs to the unselected K2');
  });

  test('infeasibleCore names the conflicting rules; minimal subset', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1')],
      blueprints: [single('b1', 'K1', 'T1', count: 1)],
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);

    // Two forbids that *together* block all 8 slots → infeasible; each alone
    // leaves room → so the minimal conflicting core is both.
    final twoForbids = service.buildRequest(
      selectedKlasseIds: {'K1'},
      mode: GenerateMode.replace,
      constraintSpecs: const [
        ForbidSlotSpec(resourceId: 'T1', slots: {0, 1, 2, 3}),
        ForbidSlotSpec(resourceId: 'T1', slots: {4, 5, 6, 7}),
      ],
      catalog: const EntityCatalog(teacherNames: {'T1': 'T1'}),
    );
    final core = await service.infeasibleCore(twoForbids);
    expect(core, hasLength(2));
    expect(core.every((l) => l.contains('T1')), isTrue);

    // An all-slot forbid is infeasible on its own; an irrelevant DayOff is not
    // part of the conflict, so the core drops it.
    final withRedundant = service.buildRequest(
      selectedKlasseIds: {'K1'},
      mode: GenerateMode.replace,
      constraintSpecs: const [
        ForbidSlotSpec(resourceId: 'T1', slots: {0, 1, 2, 3, 4, 5, 6, 7}),
        DayOffSpec(resourceId: 'T1', day: 0),
      ],
      catalog: const EntityCatalog(teacherNames: {'T1': 'T1'}),
    );
    expect(await service.infeasibleCore(withRedundant), hasLength(1),
        reason: 'only the all-slot forbid is necessary for infeasibility');
  });

  test('infeasibleCore is empty without prompt constraints (structural)',
      () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1')],
      blueprints: [single('b1', 'K1', 'T1')],
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);
    final request =
        service.buildRequest(selectedKlasseIds: {'K1'}, mode: GenerateMode.replace);
    expect(await service.infeasibleCore(request), isEmpty);
  });

  test('resolveEdit: a pinned move re-solves, applies, undoes (one entry)',
      () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a'), klasse('K2', '10b'), klasse('K3', '10c')],
      lehrer: [lehr('T1')],
      stunden: [
        // Same teacher across three classes → distinct 1-based slots 1,2,3
        // (solver coords 0,1,2).
        Stunde(id: 'a', klasseId: 'K1', day: 1, slot: 1, teacherId: 'T1'),
        Stunde(id: 'b', klasseId: 'K2', day: 1, slot: 2, teacherId: 'T1'),
        Stunde(id: 'c', klasseId: 'K3', day: 1, slot: 3, teacherId: 'T1'),
      ],
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);

    final aUnit = service
        .currentPlacedUnits()
        .firstWhere((p) => p.stunden.any((s) => s.id == 'a'));
    // Pins are solver-space (0-based): move a to solver slot 2 → 1-based slot 3.
    final proposal = await service.resolveEdit(
      pins: [(unitId: aUnit.unit.id, to: const SlotCoord(0, 2))],
    );
    expect(proposal.feasible, isTrue);
    // Minimal disturbance: only a (pinned) and c (displaced) move; b stays.
    expect(proposal.planned.map((s) => s.id).toSet(), {'a', 'c'});

    await service.apply(proposal);
    final pos = {for (final s in wall.allStunden) s.id: (s.day, s.slot)};
    expect(pos['a'], (1, 3), reason: 'pinned target (solver 0,2 → doc 1,3)');
    expect(pos['b'], (1, 2), reason: 'untouched');
    expect(pos['c'], isNot((1, 3)), reason: 'displaced off the pinned slot');
    await expectSanityClean();

    // One undo entry restores the whole edit.
    expect(wall.canUndo.value, isTrue);
    await wall.undo();
    final back = {for (final s in wall.allStunden) s.id: (s.day, s.slot)};
    expect(back['a'], (1, 1));
    expect(back['c'], (1, 3));
  });

  test('buildFullCatalog covers every class + teacher', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a'), klasse('K2', '10b')],
      lehrer: [lehr('T1'), lehr('T2')],
    );
    final catalog =
        PlanGenerationService(wall: wall, preplan: preplan).buildFullCatalog();
    expect(catalog.classNames.keys, containsAll(['K1', 'K2']));
    expect(catalog.teacherNames.keys, containsAll(['T1', 'T2']));
  });

  test('resolveEditOps: move resolves; missing source → unresolved', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1')],
      // 1-based doc at (1,1) = the cell the 0-based MoveSpec (0,0) refers to.
      stunden: [Stunde(id: 'a', klasseId: 'K1', day: 1, slot: 1, teacherId: 'T1')],
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);
    final r = await service.resolveEditOps([
      const MoveSpec(classId: 'K1', fromDay: 0, fromSlot: 0, toDay: 0, toSlot: 3),
      // No lesson here → unresolved, not a silent drop.
      const MoveSpec(classId: 'K1', fromDay: 2, fromSlot: 2, toDay: 0, toSlot: 1),
    ]);
    expect(r.applied, hasLength(1));
    expect(r.unresolved, hasLength(1));
    expect(r.proposal.feasible, isTrue);
    expect(r.proposal.planned.single.id, 'a');
    // EditSpec toSlot 3 (0-based) → 1-based doc slot 4.
    expect((r.proposal.planned.single.day, r.proposal.planned.single.slot), (1, 4));
  });

  test('resolveEditOps: delete removes the cell (replacing) and applies', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1')],
      // 1-based doc at (1,1) = the cell the 0-based DeleteSpec (0,0) refers to.
      stunden: [Stunde(id: 'a', klasseId: 'K1', day: 1, slot: 1, teacherId: 'T1')],
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);
    final r = await service
        .resolveEditOps([const DeleteSpec(classId: 'K1', day: 0, slot: 0)]);
    expect(r.proposal.feasible, isTrue);
    expect(r.proposal.replacing.map((s) => s.id), ['a']);

    await service.apply(r.proposal);
    expect(wall.allStunden, isEmpty);
  });

  test('resolveEditOps: add creates a new lesson at the slot', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1')],
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);
    final r = await service.resolveEditOps(
        [const AddSpec(classId: 'K1', teacherId: 'T1', day: 0, slot: 2)]);
    expect(r.proposal.feasible, isTrue);
    expect(r.proposal.planned, hasLength(1));

    await service.apply(r.proposal);
    final placed = wall.allStunden.single;
    // AddSpec slot 2 (0-based) → 1-based doc slot 3.
    expect((placed.klasseId, placed.teacherId, placed.day, placed.slot),
        ('K1', 'T1', 1, 3));
    await expectSanityClean();
  });

  test('resolveEditOps: swap exchanges two cells of a class', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1'), lehr('T2')],
      // 1-based docs: a at (1,1)=solver(0,0), b at (1,4)=solver(0,3).
      stunden: [
        Stunde(id: 'a', klasseId: 'K1', day: 1, slot: 1, teacherId: 'T1'),
        Stunde(id: 'b', klasseId: 'K1', day: 1, slot: 4, teacherId: 'T2'),
      ],
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);
    final r = await service.resolveEditOps([
      const SwapSpec(classId: 'K1', fromDay: 0, fromSlot: 0, toDay: 0, toSlot: 3),
    ]);
    expect(r.proposal.feasible, isTrue);

    await service.apply(r.proposal);
    final pos = {for (final s in wall.allStunden) s.id: (s.day, s.slot)};
    expect(pos['a'], (1, 4), reason: 'a took b\'s slot');
    expect(pos['b'], (1, 1), reason: 'b took a\'s slot');
    await expectSanityClean();
  });

  test('resolveEdit with no pins is a no-op proposal', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1')],
      stunden: [Stunde(id: 'a', klasseId: 'K1', day: 1, slot: 1, teacherId: 'T1')],
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);
    final proposal = await service.resolveEdit(pins: const []);
    expect(proposal.nothingToPlan, isTrue);
    expect(proposal.planned, isEmpty);
  });

  test('explainInfeasibility falls back to a plain list without an LLM',
      () async {
    await seedAndInit(klassen: [klasse('K1', '10a')], lehrer: [lehr('T1')]);
    final service = PlanGenerationService(wall: wall, preplan: preplan);
    final text = await service.explainInfeasibility(
      ['Regel A', 'Regel B'],
      null, // no LLM configured
    );
    expect(text, contains('Regel A'));
    expect(text, contains('Regel B'));
    expect(text, contains('•'));
  });

  test('a forbidSlot rule steers the solver away from the blocked slots',
      () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1')],
      blueprints: [single('b1', 'K1', 'T1', count: 1)],
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);

    // Forbid slots 0..6 for T1 on every day; only slot 7 stays open.
    final request = service.buildRequest(
      selectedKlasseIds: {'K1'},
      mode: GenerateMode.replace,
      constraintSpecs: const [
        ForbidSlotSpec(resourceId: 'T1', slots: {0, 1, 2, 3, 4, 5, 6}),
      ],
      catalog: const EntityCatalog(teacherNames: {'T1': 'T1'}),
    );
    final proposal = await service.solve(request);

    expect(proposal.feasible, isTrue);
    // Solver slots 0..6 forbidden → only solver slot 7 open → 1-based doc slot 8.
    expect(proposal.planned.single.slot, 8,
        reason: 'the only slot the rule leaves open');
    await service.apply(proposal);
    await expectSanityClean();
  });
}
