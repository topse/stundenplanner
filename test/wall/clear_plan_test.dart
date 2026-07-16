import 'dart:async';

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/db/stundenplanner_migration.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/wall/timetable_data_model.dart';

import 'test_log.dart';

/// "Plan leeren" model paths: [TimetableDataModel.clearStundenForKlassen] and
/// its preview counterpart [TimetableDataModel.stundenToClearForKlassen] —
/// klasse-scoped delete that keeps fixed stunden by default, removes coupling
/// groups whole, and folds into a single undo entry.
void main() {
  logProcessStart('clear_plan_test');
  enableTestLogging();
  late Directory dir;
  late LocalDartCouchServer server;
  late DartCouchDb db;
  late StreamController<ChangeEntry> wallChanges;
  late TimetableDataModel wall;

  setUpAll(() {
    DartCouchDb.ensureInitialized();
    initializeMappers();
    SanityChecker.enabled = false;
  });

  setUp(() async {
    dir = Directory(p.join(Directory.systemTemp.path,
        'sp_clearplan_${DateTime.now().microsecondsSinceEpoch}'));
    server = LocalDartCouchServer(dir, migration: StundenplannerMigration());
    var existing = await server.db('testdb');
    if (existing == null) {
      await server.createDatabase('testdb');
      existing = await server.db('testdb');
    }
    db = existing!;
    wallChanges = StreamController<ChangeEntry>.broadcast();
  });

  tearDown(() async {
    wall.dispose();
    await wallChanges.close();
    await server.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Future<void> seedAndInit({
    List<Klasse> klassen = const [],
    List<Lehrer> lehrer = const [],
    List<Stunde> stunden = const [],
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
    wall = TimetableDataModel(db: db, testChanges: wallChanges.stream);
    await wall.init();
  }

  Klasse klasse(String id, String name) =>
      Klasse(id: id, name: name, color: 0xFF000000);
  Lehrer lehr(String id) => Lehrer(
      id: id, name: id, shortName: id, color: 0xFF000000, weeklyHours: 28);

  test('clears only the selected klasse; keeps fixed by default', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a'), klasse('K2', '10b')],
      lehrer: [lehr('T1')],
      stunden: [
        Stunde(id: 's1', klasseId: 'K1', day: 1, slot: 1, teacherId: 'T1'),
        Stunde(id: 's2', klasseId: 'K1', day: 1, slot: 2, teacherId: 'T1'),
        Stunde(
            id: 'sfix',
            klasseId: 'K1',
            day: 2,
            slot: 1,
            teacherId: 'T1',
            fixed: true),
        Stunde(id: 'sother', klasseId: 'K2', day: 1, slot: 1, teacherId: 'T1'),
      ],
    );

    // Preview matches: two non-fixed in K1, fixed excluded.
    final preview = wall.stundenToClearForKlassen({'K1'});
    expect(preview.map((s) => s.id).toSet(), {'s1', 's2'});

    await wall.clearStundenForKlassen({'K1'});

    expect(wall.stundeById('s1'), isNull);
    expect(wall.stundeById('s2'), isNull);
    expect(wall.stundeById('sfix'), isNotNull,
        reason: 'fixed stunden survive by default');
    expect(wall.stundeById('sother'), isNotNull,
        reason: 'unselected klasse untouched');
  });

  test('includeFixed also deletes fixed stunden', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1')],
      stunden: [
        Stunde(id: 's1', klasseId: 'K1', day: 1, slot: 1, teacherId: 'T1'),
        Stunde(
            id: 'sfix',
            klasseId: 'K1',
            day: 2,
            slot: 1,
            teacherId: 'T1',
            fixed: true),
      ],
    );

    expect(
        wall.stundenToClearForKlassen({'K1'}, includeFixed: true).length, 2);
    await wall.clearStundenForKlassen({'K1'}, includeFixed: true);
    expect(wall.stundeById('s1'), isNull);
    expect(wall.stundeById('sfix'), isNull);
  });

  test('deletes a coupling group whole, even the partner in an unselected '
      'klasse', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a'), klasse('K2', '10b')],
      lehrer: [lehr('T1'), lehr('T2')],
      stunden: [
        Stunde(id: 's1', klasseId: 'K1', day: 1, slot: 1, teacherId: 'T1'),
        Stunde(id: 's2', klasseId: 'K2', day: 1, slot: 1, teacherId: 'T2'),
      ],
    );
    await wall.couple([wall.stundeById('s1')!, wall.stundeById('s2')!]);

    // Clearing K1 must pull in the coupled partner s2 (in K2) to avoid an
    // orphaned 1-member group.
    expect(wall.stundenToClearForKlassen({'K1'}).map((s) => s.id).toSet(),
        {'s1', 's2'});

    await wall.clearStundenForKlassen({'K1'});
    expect(wall.stundeById('s1'), isNull);
    expect(wall.stundeById('s2'), isNull,
        reason: 'coupled partner goes too so no orphaned group remains');
  });

  test('is a single undo entry that restores the whole plan', () async {
    await seedAndInit(
      klassen: [klasse('K1', '10a')],
      lehrer: [lehr('T1')],
      stunden: [
        Stunde(id: 's1', klasseId: 'K1', day: 1, slot: 1, teacherId: 'T1'),
        Stunde(id: 's2', klasseId: 'K1', day: 1, slot: 2, teacherId: 'T1'),
        Stunde(id: 's3', klasseId: 'K1', day: 2, slot: 1, teacherId: 'T1'),
      ],
    );

    await wall.clearStundenForKlassen({'K1'});
    expect(wall.stundeById('s1'), isNull);
    expect(wall.stundeById('s2'), isNull);
    expect(wall.stundeById('s3'), isNull);

    expect(wall.canUndo.value, isTrue);
    await wall.undo();

    expect(wall.stundeById('s1'), isNotNull);
    expect(wall.stundeById('s2'), isNotNull);
    expect(wall.stundeById('s3'), isNotNull);
    expect(wall.canUndo.value, isFalse,
        reason: 'the whole clear folded into one undo entry');
  });
}
