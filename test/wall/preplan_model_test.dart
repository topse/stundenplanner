import 'dart:async';

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/db/stundenplanner_migration.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/wall/preplan_model.dart';
import 'package:stundenplanner/wall/timetable_data_model.dart';

import 'test_log.dart';

void main() {
  logProcessStart('preplan_model_test');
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
    SanityChecker.enabled = false; // minimal seeds; checker has its own tests
  });

  setUp(() async {
    dir = Directory(p.join(Directory.systemTemp.path,
        'sp_preplan_${DateTime.now().microsecondsSinceEpoch}'));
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
    List<Attribute> attributes = const [],
    List<PreplanBlueprint> blueprints = const [],
  }) async {
    for (final k in klassen) {
      await db.put(k);
    }
    for (final l in lehrer) {
      await db.put(l);
    }
    for (final a in attributes) {
      await db.put(a);
    }
    for (final s in stunden) {
      await db.put(s);
    }
    for (final b in blueprints) {
      await db.put(b);
    }
    wall = TimetableDataModel(db: db, testChanges: wallChanges.stream);
    await wall.init();
    preplan = PreplanModel(db: db, wall: wall, testChanges: preplanChanges.stream);
    await preplan.init();
  }

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  Stunde stunde(String id, String klasse, int day, int slot, String teacher,
          {String? fach, String? group, List<String> attrs = const []}) =>
      Stunde(
        id: id,
        klasseId: klasse,
        day: day,
        slot: slot,
        teacherId: teacher,
        fachId: fach,
        couplingGroupId: group,
        attributeIds: attrs,
      );

  ChangeEntry stundeChange(Stunde s, String rev) => ChangeEntry(
        id: s.id!,
        seq: s.id!,
        changes: [RevisionListEntry(rev: rev)],
        doc: s.copyWith(rev: rev),
      );

  // ── Wall projection ─────────────────────────────────────────────────────────

  group('wall projection', () {
    loggedTest('solo stunde → single occurrence, matrix real = 1', () async {
      await seedAndInit(stunden: [stunde('s1', 'K', 0, 0, 't1', fach: 'f1')]);
      expect(preplan.realFor('K', 't1').raw, 1);
      expect(preplan.realFor('K', 't1').weighted, 1.0);
    });

    loggedTest('multi-teacher slot → combined; each teacher counts 1 in matrix', () async {
      await seedAndInit(stunden: [
        stunde('a', 'K', 0, 0, 't1'),
        stunde('b', 'K', 0, 0, 't2'),
      ]);
      expect(preplan.realFor('K', 't1').raw, 1);
      expect(preplan.realFor('K', 't2').raw, 1);
      // A combined blueprint for {t1,t2} matches the slot once.
      final rows = preplan.rowsForKlasse('K');
      final combinedRow = rows.firstWhere((r) => r.kind == BlueprintKind.combined);
      expect(combinedRow.real.raw, 1);
    });

    loggedTest('coupling group → paired occurrence in both classes', () async {
      await seedAndInit(stunden: [
        stunde('a', 'A', 0, 0, 't1', group: 'g1'),
        stunde('b', 'B', 0, 0, 't2', group: 'g1'),
      ]);
      final aRows = preplan.rowsForKlasse('A');
      final bRows = preplan.rowsForKlasse('B');
      expect(aRows.where((r) => r.kind == BlueprintKind.paired), hasLength(1));
      expect(bRows.where((r) => r.kind == BlueprintKind.paired), hasLength(1));
    });

    loggedTest('weighted real uses attribute factors × class faktor', () async {
      await seedAndInit(
        klassen: [Klasse(id: 'K', name: 'K', color: 0, lehrerStundenFaktor: 0.5)],
        attributes: [Attribute(id: 'half', categoryId: 'c', name: '1.Hj', factor: 0.5, order: 1)],
        stunden: [stunde('s1', 'K', 0, 0, 't1', attrs: ['half'])],
      );
      // value = 0.5 (attr) * 0.5 (faktor) = 0.25
      expect(preplan.realFor('K', 't1').raw, 1);
      expect(preplan.realFor('K', 't1').weighted, closeTo(0.25, 1e-9));
    });
  });

  // ── Virtual entries & matching ──────────────────────────────────────────────

  group('rows', () {
    loggedTest('wall content with no blueprint → virtual row (planned 0, real 1)', () async {
      await seedAndInit(stunden: [stunde('s1', 'K', 0, 0, 't1', fach: 'f1')]);
      final rows = preplan.rowsForKlasse('K');
      expect(rows, hasLength(1));
      expect(rows.single.isVirtual, isTrue);
      expect(rows.single.planned, 0);
      expect(rows.single.real.raw, 1);
    });

    loggedTest('blueprint matching teacher+fach shows planned + real', () async {
      await seedAndInit(
        stunden: [stunde('s1', 'K', 0, 0, 't1', fach: 'f1')],
        blueprints: [
          PreplanBlueprint(
            id: 'bp', klasseId: 'K', kind: BlueprintKind.single, count: 3,
            members: [BlueprintMember(teacherId: 't1', klasseId: 'K', fachId: 'f1')],
          ),
        ],
      );
      final rows = preplan.rowsForKlasse('K');
      expect(rows, hasLength(1)); // no separate virtual row — it's covered
      expect(rows.single.isVirtual, isFalse);
      expect(rows.single.planned, 3);
      expect(rows.single.real.raw, 1);
    });
  });

  // ── CRUD ────────────────────────────────────────────────────────────────────

  group('CRUD', () {
    loggedTest('create + update + delete; delete does not touch wall stunden', () async {
      await seedAndInit(stunden: [stunde('s1', 'K', 0, 0, 't1', fach: 'f1')]);
      await preplan.createBlueprint(PreplanBlueprint(
        klasseId: 'K', kind: BlueprintKind.single, count: 2,
        members: [BlueprintMember(teacherId: 't1', klasseId: 'K', fachId: 'f1')],
      ));
      var bp = preplan.allBlueprints.single;
      expect(bp.id, isNotNull);
      expect(bp.rev, isNotNull); // canonical rev captured
      expect(bp.count, 2);

      await preplan.updateBlueprint(bp.copyWith(count: 5));
      expect(preplan.allBlueprints.single.count, 5);

      bp = preplan.allBlueprints.single;
      await preplan.deleteBlueprint(bp);
      expect(preplan.allBlueprints, isEmpty);
      // wall stunde untouched
      expect(wall.stundeById('s1'), isNotNull);
    });
  });

  // ── setPlanned (admin matrix) ───────────────────────────────────────────────

  group('setPlanned', () {
    loggedTest('increment creates a single blueprint and persists', () async {
      await seedAndInit();
      final notes = await preplan.setPlanned(klasseId: 'K', teacherId: 't1', target: 2);
      expect(notes, isEmpty);
      expect(preplan.plannedFor('K', 't1'), 2);
      // round-trips to DB
      final reread = await db.query('stundenplanner/blueprintsByKlasse', includeDocs: true);
      final docs = reread!.rows.map((r) => r.doc).whereType<PreplanBlueprint>().toList();
      expect(docs, hasLength(1));
      expect(docs.single.count, 2);
    });

    loggedTest('decrement dissolves a combined and keeps the other teacher', () async {
      await seedAndInit(blueprints: [
        PreplanBlueprint(
          id: 'c', klasseId: 'K', kind: BlueprintKind.combined, count: 1,
          members: [
            BlueprintMember(teacherId: 't1', klasseId: 'K'),
            BlueprintMember(teacherId: 't2', klasseId: 'K'),
          ],
        ),
      ]);
      final notes = await preplan.setPlanned(klasseId: 'K', teacherId: 't1', target: 0);
      expect(preplan.plannedFor('K', 't1'), 0);
      expect(preplan.plannedFor('K', 't2'), 1);
      expect(notes, contains('Kombination aufgelöst'));
      expect(
        preplan.allBlueprints.any((b) => b.kind == BlueprintKind.combined),
        isFalse,
      );
    });
  });

  // ── setRowPlanned (sidebar stepper) ─────────────────────────────────────────

  group('setRowPlanned', () {
    loggedTest('incrementing a virtual row materialises a single blueprint', () async {
      await seedAndInit(stunden: [stunde('s1', 'K', 0, 0, 't1', fach: 'f1')]);
      final row = preplan.rowsForKlasse('K').single;
      expect(row.isVirtual, isTrue);
      await preplan.setRowPlanned(row, 2);
      expect(preplan.allBlueprints, hasLength(1));
      final bp = preplan.allBlueprints.single;
      expect(bp.kind, BlueprintKind.single);
      expect(bp.count, 2);
      expect(bp.members.single.fachId, 'f1');
    });

    loggedTest('decrementing a real blueprint to 0 deletes it', () async {
      await seedAndInit(blueprints: [
        PreplanBlueprint(
          id: 'bp', klasseId: 'K', kind: BlueprintKind.single, count: 1,
          members: [BlueprintMember(teacherId: 't1', klasseId: 'K')],
        ),
      ]);
      final row = preplan.rowsForKlasse('K').single;
      expect(row.isVirtual, isFalse);
      await preplan.setRowPlanned(row, 0);
      expect(preplan.allBlueprints, isEmpty);
    });

    loggedTest('addSingleBlueprint creates, then increments same signature', () async {
      await seedAndInit();
      await preplan.addSingleBlueprint(klasseId: 'K', teacherId: 't1', fachId: 'f1');
      expect(preplan.allBlueprints, hasLength(1));
      expect(preplan.allBlueprints.single.count, 1);
      // Same (teacher, fach) → increments, no duplicate.
      await preplan.addSingleBlueprint(klasseId: 'K', teacherId: 't1', fachId: 'f1');
      expect(preplan.allBlueprints, hasLength(1));
      expect(preplan.allBlueprints.single.count, 2);
      // Different fach → a separate blueprint.
      await preplan.addSingleBlueprint(klasseId: 'K', teacherId: 't1', fachId: 'f2');
      expect(preplan.allBlueprints, hasLength(2));
    });

    loggedTest('materialising a combined virtual row keeps its shape', () async {
      await seedAndInit(stunden: [
        stunde('a', 'K', 0, 0, 't1'),
        stunde('b', 'K', 0, 0, 't2'),
      ]);
      final row = preplan
          .rowsForKlasse('K')
          .firstWhere((r) => r.kind == BlueprintKind.combined);
      await preplan.setRowPlanned(row, 1);
      final bp = preplan.allBlueprints.single;
      expect(bp.kind, BlueprintKind.combined);
      expect(bp.members.map((m) => m.teacherId).toSet(), {'t1', 't2'});
    });
  });

  // ── Editable class properties ───────────────────────────────────────────────

  group('class properties', () {
    loggedTest('setKlasseFaktor persists the weight to the db', () async {
      await seedAndInit(klassen: [Klasse(id: 'K', name: '10a', color: 0)]);
      final k = wall.klasseFor('K').value!;
      await wall.setKlasseFaktor(k, 0.5);
      final reread = await db.get('K');
      expect((reread as Klasse).lehrerStundenFaktor, 0.5);
    });

    loggedTest('assign carries fach + raum (blueprint drop result)', () async {
      await seedAndInit(klassen: [Klasse(id: 'K', name: '10a', color: 0)]);
      final s = await wall.assign(
        klasseId: 'K', day: 1, slot: 1, teacherId: 't1', fachId: 'f1', raumId: 'r1',
      );
      expect(s.teacherId, 't1');
      expect(s.fachId, 'f1');
      expect(s.raumId, 'r1');
    });
  });

  // ── Combine / pair / dissolve (slice e) ─────────────────────────────────────

  PreplanBlueprint single(String id, String klasse, String teacher,
          {String? fach, int count = 1}) =>
      PreplanBlueprint(
        id: id,
        klasseId: klasse,
        kind: BlueprintKind.single,
        count: count,
        members: [BlueprintMember(teacherId: teacher, klasseId: klasse, fachId: fach)],
      );

  group('combine', () {
    loggedTest('two singles in one class → combined; sources deleted at 0', () async {
      await seedAndInit(blueprints: [
        single('a', 'K', 't1'),
        single('b', 'K', 't2'),
      ]);
      final a = preplan.allBlueprints.firstWhere((b) => b.id == 'a');
      final b = preplan.allBlueprints.firstWhere((b) => b.id == 'b');
      final ok = await preplan.combineBlueprints(a, b);
      expect(ok, isTrue);
      final combined =
          preplan.allBlueprints.where((x) => x.kind == BlueprintKind.combined);
      expect(combined, hasLength(1));
      expect(combined.single.members.map((m) => m.teacherId).toSet(), {'t1', 't2'});
      expect(combined.single.count, 1);
      // both sources had count 1 → deleted
      expect(preplan.allBlueprints.where((x) => x.kind == BlueprintKind.single),
          isEmpty);
    });

    loggedTest('higher-count sources are decremented, not deleted', () async {
      await seedAndInit(blueprints: [
        single('a', 'K', 't1', count: 3),
        single('b', 'K', 't2', count: 2),
      ]);
      final a = preplan.allBlueprints.firstWhere((b) => b.id == 'a');
      final b = preplan.allBlueprints.firstWhere((b) => b.id == 'b');
      await preplan.combineBlueprints(a, b);
      expect(preplan.allBlueprints.firstWhere((x) => x.id == 'a').count, 2);
      expect(preplan.allBlueprints.firstWhere((x) => x.id == 'b').count, 1);
    });

    loggedTest('combine is rejected across classes', () async {
      await seedAndInit(blueprints: [
        single('a', 'A', 't1'),
        single('b', 'B', 't2'),
      ]);
      final a = preplan.allBlueprints.firstWhere((b) => b.id == 'a');
      final b = preplan.allBlueprints.firstWhere((b) => b.id == 'b');
      expect(await preplan.combineBlueprints(a, b), isFalse);
      expect(preplan.allBlueprints, hasLength(2));
    });

    loggedTest('combine into an existing combined signature increments it', () async {
      await seedAndInit(blueprints: [
        PreplanBlueprint(
          id: 'c', klasseId: 'K', kind: BlueprintKind.combined, count: 1,
          members: [
            BlueprintMember(teacherId: 't1', klasseId: 'K'),
            BlueprintMember(teacherId: 't2', klasseId: 'K'),
          ],
        ),
        single('a', 'K', 't1'),
        single('b', 'K', 't2'),
      ]);
      final a = preplan.allBlueprints.firstWhere((b) => b.id == 'a');
      final b = preplan.allBlueprints.firstWhere((b) => b.id == 'b');
      await preplan.combineBlueprints(a, b);
      final combined =
          preplan.allBlueprints.where((x) => x.kind == BlueprintKind.combined);
      expect(combined, hasLength(1));
      expect(combined.single.count, 2); // existing bumped, not duplicated
    });
  });

  group('pair', () {
    loggedTest('two singles in distinct classes → paired, owner = first class', () async {
      await seedAndInit(blueprints: [
        single('a', 'B', 't1'),
        single('b', 'A', 't2'),
      ]);
      final a = preplan.allBlueprints.firstWhere((b) => b.id == 'a');
      final b = preplan.allBlueprints.firstWhere((b) => b.id == 'b');
      expect(await preplan.pairBlueprints(a, b), isTrue);
      final paired =
          preplan.allBlueprints.where((x) => x.kind == BlueprintKind.paired);
      expect(paired, hasLength(1));
      expect(paired.single.klasseId, 'A'); // alphabetically first
      // surfaces in both class sidebars
      expect(preplan.rowsForKlasse('A').where((r) => r.kind == BlueprintKind.paired),
          hasLength(1));
      expect(preplan.rowsForKlasse('B').where((r) => r.kind == BlueprintKind.paired),
          hasLength(1));
    });

    loggedTest('pair is rejected within one class', () async {
      await seedAndInit(blueprints: [
        single('a', 'K', 't1'),
        single('b', 'K', 't2'),
      ]);
      final a = preplan.allBlueprints.firstWhere((b) => b.id == 'a');
      final b = preplan.allBlueprints.firstWhere((b) => b.id == 'b');
      expect(await preplan.pairBlueprints(a, b), isFalse);
    });
  });

  group('combine/pair with a new member', () {
    loggedTest('combineWithNewMember adds a fresh teacher, decrements base', () async {
      await seedAndInit(blueprints: [single('a', 'K', 't1', count: 2)]);
      final a = preplan.allBlueprints.single;
      final ok = await preplan.combineWithNewMember(a, teacherId: 't2', fachId: 'f2');
      expect(ok, isTrue);
      expect(preplan.allBlueprints.firstWhere((b) => b.id == 'a').count, 1);
      final combined =
          preplan.allBlueprints.firstWhere((b) => b.kind == BlueprintKind.combined);
      expect(combined.members.map((m) => m.teacherId).toSet(), {'t1', 't2'});
    });

    loggedTest('combineWithNewMember rejects a duplicate teacher', () async {
      await seedAndInit(blueprints: [single('a', 'K', 't1')]);
      final a = preplan.allBlueprints.single;
      expect(await preplan.combineWithNewMember(a, teacherId: 't1'), isFalse);
    });

    loggedTest('pairWithNewMember adds a partner class, owner = first', () async {
      await seedAndInit(blueprints: [single('a', 'M', 't1')]);
      final a = preplan.allBlueprints.single;
      final ok = await preplan.pairWithNewMember(a, teacherId: 't2', klasseId: 'B');
      expect(ok, isTrue);
      final paired =
          preplan.allBlueprints.firstWhere((b) => b.kind == BlueprintKind.paired);
      expect(paired.klasseId, 'B'); // B < M
      expect(paired.members.map((m) => m.klasseId).toSet(), {'M', 'B'});
    });

    loggedTest('pairWithNewMember rejects a class already in the pairing', () async {
      await seedAndInit(blueprints: [single('a', 'K', 't1')]);
      final a = preplan.allBlueprints.single;
      expect(await preplan.pairWithNewMember(a, teacherId: 't2', klasseId: 'K'),
          isFalse);
    });
  });

  group('couple (count-aware, staged dialog)', () {
    loggedTest('coupleBlueprints couples N: both sources decremented by N', () async {
      await seedAndInit(blueprints: [
        single('a', 'B', 't1', count: 4),
        single('b', 'A', 't2', count: 3),
      ]);
      final a = preplan.allBlueprints.firstWhere((x) => x.id == 'a');
      final b = preplan.allBlueprints.firstWhere((x) => x.id == 'b');
      expect(await preplan.coupleBlueprints(a, b, count: 2), isTrue);
      expect(preplan.allBlueprints.firstWhere((x) => x.id == 'a').count, 2);
      expect(preplan.allBlueprints.firstWhere((x) => x.id == 'b').count, 1);
      final paired =
          preplan.allBlueprints.firstWhere((x) => x.kind == BlueprintKind.paired);
      expect(paired.count, 2);
      expect(paired.klasseId, 'A'); // alphabetically first
      expect(paired.members.map((m) => m.teacherId).toSet(), {'t1', 't2'});
    });

    loggedTest('coupleBlueprints clamps N to the smaller source count', () async {
      await seedAndInit(blueprints: [
        single('a', 'B', 't1', count: 2),
        single('b', 'A', 't2', count: 5),
      ]);
      final a = preplan.allBlueprints.firstWhere((x) => x.id == 'a');
      final b = preplan.allBlueprints.firstWhere((x) => x.id == 'b');
      // Request 4, but base only has 2 → clamp to 2.
      expect(await preplan.coupleBlueprints(a, b, count: 4), isTrue);
      expect(preplan.allBlueprints.any((x) => x.id == 'a'), isFalse); // deleted
      expect(preplan.allBlueprints.firstWhere((x) => x.id == 'b').count, 3);
      expect(
          preplan.allBlueprints
              .firstWhere((x) => x.kind == BlueprintKind.paired)
              .count,
          2);
    });

    loggedTest('coupleBlueprints rejects a shared teacher (canPair guard)', () async {
      await seedAndInit(blueprints: [
        single('a', 'A', 't1'),
        single('b', 'B', 't1'),
      ]);
      final a = preplan.allBlueprints.firstWhere((x) => x.id == 'a');
      final b = preplan.allBlueprints.firstWhere((x) => x.id == 'b');
      expect(await preplan.coupleBlueprints(a, b, count: 1), isFalse);
      expect(preplan.allBlueprints.any((x) => x.kind == BlueprintKind.paired),
          isFalse);
    });

    loggedTest('coupleBlueprints with count 0 is a no-op', () async {
      await seedAndInit(blueprints: [
        single('a', 'A', 't1'),
        single('b', 'B', 't2'),
      ]);
      final a = preplan.allBlueprints.firstWhere((x) => x.id == 'a');
      final b = preplan.allBlueprints.firstWhere((x) => x.id == 'b');
      expect(await preplan.coupleBlueprints(a, b, count: 0), isFalse);
      expect(preplan.allBlueprints, hasLength(2));
    });

    loggedTest('coupleWithNewMember couples N with a fresh partner class', () async {
      await seedAndInit(blueprints: [single('a', 'M', 't1', count: 3)]);
      final a = preplan.allBlueprints.single;
      final ok = await preplan.coupleWithNewMember(a,
          teacherId: 't2', klasseId: 'B', fachId: 'f2', raumId: 'r2', count: 2);
      expect(ok, isTrue);
      expect(preplan.allBlueprints.firstWhere((x) => x.id == 'a').count, 1);
      final paired =
          preplan.allBlueprints.firstWhere((b) => b.kind == BlueprintKind.paired);
      expect(paired.count, 2);
      expect(paired.klasseId, 'B'); // B < M
      final newMember =
          paired.members.firstWhere((m) => m.klasseId == 'B');
      expect(newMember.teacherId, 't2');
      expect(newMember.fachId, 'f2');
      expect(newMember.raumId, 'r2');
    });

    loggedTest('coupleWithNewMember rejects a teacher already in the base', () async {
      await seedAndInit(blueprints: [single('a', 'K', 't1')]);
      final a = preplan.allBlueprints.single;
      expect(
          await preplan.coupleWithNewMember(a,
              teacherId: 't1', klasseId: 'B', count: 1),
          isFalse);
    });
  });

  group('dissolve', () {
    loggedTest('combined → per-member singles, totals preserved', () async {
      await seedAndInit(blueprints: [
        PreplanBlueprint(
          id: 'c', klasseId: 'K', kind: BlueprintKind.combined, count: 2,
          members: [
            BlueprintMember(teacherId: 't1', klasseId: 'K'),
            BlueprintMember(teacherId: 't2', klasseId: 'K'),
          ],
        ),
      ]);
      final c = preplan.allBlueprints.single;
      await preplan.dissolveBlueprint(c);
      expect(preplan.allBlueprints.where((b) => b.kind == BlueprintKind.combined),
          isEmpty);
      expect(preplan.plannedFor('K', 't1'), 2);
      expect(preplan.plannedFor('K', 't2'), 2);
    });

    loggedTest('paired → singles in each member class', () async {
      await seedAndInit(blueprints: [
        PreplanBlueprint(
          id: 'p', klasseId: 'A', kind: BlueprintKind.paired, count: 1,
          members: [
            BlueprintMember(teacherId: 't1', klasseId: 'A'),
            BlueprintMember(teacherId: 't2', klasseId: 'B'),
          ],
        ),
      ]);
      final p = preplan.allBlueprints.single;
      await preplan.dissolveBlueprint(p);
      expect(preplan.plannedFor('A', 't1'), 1);
      expect(preplan.plannedFor('B', 't2'), 1);
      expect(preplan.allBlueprints.every((b) => b.kind == BlueprintKind.single),
          isTrue);
    });
  });

  group('member edits', () {
    loggedTest('changeBlueprintFach updates the member fach', () async {
      await seedAndInit(blueprints: [single('a', 'K', 't1', fach: 'f1')]);
      final a = preplan.allBlueprints.single;
      await preplan.changeBlueprintFach(a, 0, 'f2');
      expect(preplan.allBlueprints.single.members.single.fachId, 'f2');
    });

    loggedTest('changeBlueprintTeacher updates the member teacher', () async {
      await seedAndInit(blueprints: [single('a', 'K', 't1')]);
      final a = preplan.allBlueprints.single;
      await preplan.changeBlueprintTeacher(a, 0, 't9');
      expect(preplan.allBlueprints.single.members.single.teacherId, 't9');
    });
  });

  // ── Attributes & weighted planned (slice: full attribute support) ───────────

  group('attributes & weighted planned', () {
    loggedTest('plannedWeightedFor = attribute factors × class faktor × count', () async {
      await seedAndInit(
        klassen: [Klasse(id: 'K', name: 'K', color: 0, lehrerStundenFaktor: 0.5)],
        attributes: [
          Attribute(id: 'half', categoryId: 'c', name: '1.Hj', factor: 0.5, order: 1)
        ],
        blueprints: [
          PreplanBlueprint(
            id: 'bp', klasseId: 'K', kind: BlueprintKind.single, count: 2,
            members: [
              BlueprintMember(teacherId: 't1', klasseId: 'K', attributeIds: ['half'])
            ],
          ),
        ],
      );
      // weight = 0.5 (attr) × 0.5 (faktor) = 0.25; × count 2 = 0.5
      expect(preplan.plannedWeightedFor('K', 't1'), closeTo(0.5, 1e-9));
      // raw planned is unaffected by attributes
      expect(preplan.plannedFor('K', 't1'), 2);
    });

    loggedTest('no attributes → weight is class faktor only', () async {
      await seedAndInit(
        klassen: [Klasse(id: 'K', name: 'K', color: 0, lehrerStundenFaktor: 0.5)],
        blueprints: [single('bp', 'K', 't1', count: 3)],
      );
      expect(preplan.plannedWeightedFor('K', 't1'), closeTo(1.5, 1e-9));
    });

    loggedTest('changeBlueprintAttributes updates the member attribute set', () async {
      await seedAndInit(blueprints: [single('a', 'K', 't1')]);
      final a = preplan.allBlueprints.single;
      await preplan.changeBlueprintAttributes(a, 0, ['x', 'y']);
      expect(preplan.allBlueprints.single.members.single.attributeIds, ['x', 'y']);
    });

    loggedTest('combine preserves each member attributeIds', () async {
      await seedAndInit(blueprints: [
        PreplanBlueprint(
          id: 'a', klasseId: 'K', kind: BlueprintKind.single, count: 1,
          members: [
            BlueprintMember(teacherId: 't1', klasseId: 'K', attributeIds: ['half'])
          ],
        ),
        single('b', 'K', 't2'),
      ]);
      final a = preplan.allBlueprints.firstWhere((b) => b.id == 'a');
      final b = preplan.allBlueprints.firstWhere((b) => b.id == 'b');
      await preplan.combineBlueprints(a, b);
      final combined = preplan.allBlueprints
          .firstWhere((x) => x.kind == BlueprintKind.combined);
      expect(combined.members.firstWhere((m) => m.teacherId == 't1').attributeIds,
          ['half']);
    });

    loggedTest('assign carries attributeIds (blueprint placement)', () async {
      await seedAndInit(klassen: [Klasse(id: 'K', name: '10a', color: 0)]);
      final s = await wall.assign(
          klasseId: 'K', day: 1, slot: 1, teacherId: 't1', attributeIds: ['half']);
      expect(s.attributeIds, ['half']);
    });
  });

  // ── Alphabetical row order (no jumping when counts change) ───────────────────

  group('row order', () {
    loggedTest('rows sort alphabetically by teacher, stable across count edits', () async {
      await seedAndInit(
        lehrer: [
          Lehrer(id: 't1', name: 'Zeta', shortName: 'ZZ', color: 0, weeklyHours: 0),
          Lehrer(id: 't2', name: 'Alpha', shortName: 'AA', color: 0, weeklyHours: 0),
        ],
        blueprints: [single('a', 'K', 't1'), single('b', 'K', 't2')],
      );
      List<String> order() => preplan
          .rowsForKlasse('K')
          .where((r) => !r.isVirtual)
          .map((r) => r.members.first.teacherId)
          .toList();
      expect(order(), ['t2', 't1']); // AA before ZZ, not insertion/order:0
      // Editing a planned count must not reshuffle the rows.
      final row = preplan.rowsForKlasse('K').firstWhere((r) => !r.isVirtual);
      await preplan.setRowPlanned(row, 7);
      expect(order(), ['t2', 't1']);
    });
  });

  // ── Reactive link to the wall ───────────────────────────────────────────────

  group('reactivity', () {
    loggedTest('a remote wall stunde bumps revision and updates real counts', () async {
      await seedAndInit();
      expect(preplan.realFor('K', 't1').raw, 0);
      final rev0 = preplan.revision.value;

      final s = stunde('s9', 'K', 0, 0, 't1', fach: 'f1');
      await db.put(s); // make the doc real so allStunden reflects it
      wallChanges.add(stundeChange(s, '1-x'));
      await flush();

      expect(preplan.revision.value, greaterThan(rev0));
      expect(preplan.realFor('K', 't1').raw, 1);
    });
  });
}
