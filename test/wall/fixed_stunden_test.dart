import 'dart:async';

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/db/stundenplanner_migration.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/planner/llm/constraint_spec.dart';
import 'package:stundenplanner/planner/llm/edit_spec.dart';
import 'package:stundenplanner/planner/plan_generation_service.dart';
import 'package:stundenplanner/planner/plan_request.dart';
import 'package:stundenplanner/planner/solver/plan_constraints.dart';
import 'package:stundenplanner/wall/preplan_model.dart';
import 'package:stundenplanner/wall/timetable_data_model.dart';

import 'test_log.dart';

/// Model + service integration for the "Fixierte Stunden" feature: the
/// group-atomic lock write, the collapse-signature rule, the fixed-only
/// blueprint counting, and the solver paths that must plan around locked
/// lessons (solveAdjust pins, chat-edit refusal, end-to-end replace keep).
void main() {
  logProcessStart('fixed_stunden_test');
  enableTestLogging();
  late Directory dir;
  late LocalDartCouchServer server;
  late DartCouchDb db;
  late StreamController<ChangeEntry> wallChanges;
  late StreamController<ChangeEntry> preplanChanges;
  late TimetableDataModel wall;
  late PreplanModel preplan;

  setUpAll(() {
    DartCouchDb.ensureInitialized();
    initializeMappers();
    // Same policy as plan_generation_test: the per-batch checker races test
    // teardown; [expectSanityClean] runs one awaited pass where needed.
    SanityChecker.enabled = false;
  });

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
        'sp_fixed_${DateTime.now().microsecondsSinceEpoch}'));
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
    wall.dispose();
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
  }) async {
    await db.put(ProjectSettings(schoolYear: '2026/27', slotsPerDay: 4));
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
    wall = TimetableDataModel(db: db, testChanges: wallChanges.stream);
    await wall.init();
    preplan =
        PreplanModel(db: db, wall: wall, testChanges: preplanChanges.stream);
    await preplan.init();
  }

  Klasse klasse(String id, String name) =>
      Klasse(id: id, name: name, color: 0xFF000000);
  Lehrer lehr(String id) => Lehrer(
      id: id, name: id, shortName: id, color: 0xFF000000, weeklyHours: 28);
  PreplanBlueprint single(String id, String klasse, String teacher,
          {int count = 1}) =>
      PreplanBlueprint(
        id: id,
        klasseId: klasse,
        kind: BlueprintKind.single,
        count: count,
        members: [BlueprintMember(teacherId: teacher, klasseId: klasse)],
      );

  test('setStundenFixed fans out across the coupling group', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a'), klasse('K2', '10b')],
      lehrer: [lehr('T1'), lehr('T2')],
      stunden: [
        Stunde(id: 's1', klasseId: 'K1', day: 1, slot: 1, teacherId: 'T1'),
        Stunde(id: 's2', klasseId: 'K2', day: 1, slot: 1, teacherId: 'T2'),
      ],
    );
    await wall.couple([wall.stundeById('s1')!, wall.stundeById('s2')!]);

    await wall.setStundenFixed([wall.stundeById('s1')!], true);
    expect(wall.stundeById('s1')!.fixed, isTrue);
    expect(wall.stundeById('s2')!.fixed, isTrue,
        reason: 'a couple locks as one unit');

    await wall.setStundenFixed([wall.stundeById('s2')!], false);
    expect(wall.stundeById('s1')!.fixed, isFalse);
    expect(wall.stundeById('s2')!.fixed, isFalse);
  });

  test('setStundenFixed fans out across a multi-teacher cell', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1'), lehr('T2')],
      stunden: [
        Stunde(id: 's1', klasseId: 'K1', day: 1, slot: 1, teacherId: 'T1'),
        Stunde(id: 's2', klasseId: 'K1', day: 1, slot: 1, teacherId: 'T2'),
        Stunde(id: 's3', klasseId: 'K1', day: 1, slot: 2, teacherId: 'T1'),
      ],
    );
    // Split-mode menus pass a single Plättchen — the model still locks the
    // whole cell (the solver plans it as one unit)…
    await wall.setStundenFixed([wall.stundeById('s1')!], true);
    expect(wall.stundeById('s1')!.fixed, isTrue);
    expect(wall.stundeById('s2')!.fixed, isTrue,
        reason: 'a multi-teacher cell locks as one unit');
    // …but never a different slot.
    expect(wall.stundeById('s3')!.fixed, isFalse);

    await wall.setStundenFixed([wall.stundeById('s2')!], false);
    expect(wall.stundeById('s1')!.fixed, isFalse);
    expect(wall.stundeById('s2')!.fixed, isFalse);
  });

  test('half-locked pair does not collapse; uniformly locked pair does',
      () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1')],
      stunden: [
        Stunde(id: 's1', klasseId: 'K1', day: 1, slot: 1, teacherId: 'T1'),
        Stunde(id: 's2', klasseId: 'K1', day: 1, slot: 2, teacherId: 'T1'),
      ],
    );
    expect(wall.runAt('K1', 1, 1), isNotNull);

    await wall.setStundenFixed([wall.stundeById('s1')!], true);
    expect(wall.runAt('K1', 1, 1), isNull,
        reason: 'collapsing would hide that only slot 1 is fixed');

    await wall.setStundenFixed([wall.stundeById('s2')!], true);
    expect(wall.runAt('K1', 1, 1), isNotNull);
  });

  test('fixedRealRawByBlueprint counts only locked matches', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1')],
      stunden: [
        Stunde(
            id: 's1',
            klasseId: 'K1',
            day: 1,
            slot: 1,
            teacherId: 'T1',
            fixed: true),
        Stunde(id: 's2', klasseId: 'K1', day: 2, slot: 1, teacherId: 'T1'),
      ],
      blueprints: [single('a', 'K1', 'T1', count: 3)],
    );
    expect(preplan.realForBlueprint(preplan.blueprintById('a')!).raw, 2);
    expect(preplan.fixedRealRawByBlueprint(), {'a': 1});
  });

  test('solveAdjust pins fixed units instead of soft-keeping them', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1')],
      stunden: [
        Stunde(
            id: 's1',
            klasseId: 'K1',
            day: 1,
            slot: 1,
            teacherId: 'T1',
            fixed: true),
        Stunde(id: 's2', klasseId: 'K1', day: 2, slot: 1, teacherId: 'T1'),
      ],
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);
    final result = await service.solveAdjust(
      selectedKlasseIds: {'K1'},
      constraintSpecs: const [FixedStundenSpec()],
    );
    final pins = result.input.constraints.whereType<PinSlot>().toList();
    expect(pins, hasLength(1), reason: 'only the fixed unit is pinned');
    expect(pins.single.label, 'Fixierte Stunden bleiben unverändert');
  });

  test('chat edit targeting a fixed lesson is refused with a hint', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1')],
      stunden: [
        Stunde(
            id: 's1',
            klasseId: 'K1',
            day: 1,
            slot: 1,
            teacherId: 'T1',
            fixed: true),
      ],
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);
    final result = await service.resolveEditOps(
      const [
        MoveSpec(classId: 'K1', fromDay: 0, fromSlot: 0, toDay: 1, toSlot: 1),
      ],
      constraintSpecs: const [FixedStundenSpec()],
    );
    expect(result.applied, isEmpty);
    expect(result.unresolved.single, contains('fixiert'));
    expect(result.proposal.nothingToPlan, isTrue);
  });

  test('replace mode end-to-end: the locked lesson survives the new plan',
      () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1'), lehr('T2')],
      stunden: [
        Stunde(
            id: 's1',
            klasseId: 'K1',
            day: 1,
            slot: 1,
            teacherId: 'T1',
            fixed: true),
      ],
      blueprints: [single('b', 'K1', 'T2')],
    );
    final service = PlanGenerationService(wall: wall, preplan: preplan);
    final request = service.buildRequest(
      selectedKlasseIds: {'K1'},
      mode: GenerateMode.replace,
      constraintSpecs: const [FixedStundenSpec()],
    );
    expect(request.replacing, isEmpty, reason: 's1 is locked');

    final proposal = await service.solve(request);
    expect(proposal.feasible, isTrue);
    await service.apply(proposal);

    final kept = wall.stundeById('s1');
    expect(kept, isNotNull);
    expect((kept!.day, kept.slot), (1, 1));
    expect(kept.fixed, isTrue);
    // The blueprint lesson was placed somewhere else (class conflict at the
    // pinned slot forbids (1,1)).
    final t2 = wall.allStunden.where((s) => s.teacherId == 'T2').single;
    expect((t2.day, t2.slot), isNot((1, 1)));
    await expectSanityClean();
  });
}
