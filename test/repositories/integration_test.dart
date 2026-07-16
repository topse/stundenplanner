import 'package:dart_couch/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stundenplanner/db/repositories/klasse_repository.dart';
import 'package:stundenplanner/db/repositories/stunde_repository.dart';
import 'package:stundenplanner/db/stundenplanner_migration.dart';
import 'package:stundenplanner/db/write_conflict.dart';
import 'package:stundenplanner/models/models.dart';

// Verifies repository behavior end-to-end against a LocalDartCouchServer
// (SQLite-backed in-process CouchDB). These tests require a sqlite3 runtime;
// they are skipped automatically if the native library cannot load.

void main() {
  late Directory dir;
  late LocalDartCouchServer server;
  late DartCouchDb db;

  setUpAll(() async {
    DartCouchDb.ensureInitialized();
    initializeMappers();
  });

  setUp(() async {
    dir = Directory(
      p.join(
        Directory.systemTemp.path,
        'stundenplanner_test_${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    server = LocalDartCouchServer(dir, migration: StundenplannerMigration());
    // createDatabase doesn't run the migration — only the subsequent `db()`
    // call does (the cache-miss branch). So always fetch via db() afterwards.
    var existing = await server.db('spdb');
    if (existing == null) {
      await server.createDatabase('spdb');
      existing = await server.db('spdb');
    }
    db = existing!;
  });

  tearDown(() async {
    await server.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('Klasse cascade delete removes all Stunden of the class', () async {
    final klasse = Klasse(id: 'k-1', name: '3a', color: 0);
    await db.put(klasse);
    final other = Klasse(id: 'k-2', name: '3b', color: 0);
    await db.put(other);

    final inK1 = [
      Stunde(id: 's1', klasseId: 'k-1', day: 1, slot: 1, teacherId: 't-1'),
      Stunde(id: 's2', klasseId: 'k-1', day: 1, slot: 2, teacherId: 't-1'),
    ];
    final inK2 = [
      Stunde(id: 's3', klasseId: 'k-2', day: 1, slot: 1, teacherId: 't-1'),
    ];
    for (final s in [...inK1, ...inK2]) {
      await db.put(s);
    }

    final saved = (await db.get('k-1')) as Klasse;
    await KlasseRepository(db).delete(saved);

    expect(await db.get('s1'), isNull);
    expect(await db.get('s2'), isNull);
    expect(await db.get('s3'), isNotNull);
    expect(await db.get('k-1'), isNull);
    expect(await db.get('k-2'), isNotNull);
  });

  test('Stunde.move on coupled group shifts every member by the same delta',
      () async {
    final a = Stunde(
      id: 'a',
      klasseId: 'k-A',
      day: 2,
      slot: 3,
      teacherId: 't-1',
      couplingGroupId: 'cg-1',
    );
    final b = Stunde(
      id: 'b',
      klasseId: 'k-B',
      day: 2,
      slot: 3,
      teacherId: 't-2',
      couplingGroupId: 'cg-1',
    );
    await db.put(a);
    await db.put(b);

    final repo = StundeRepository(db);
    final aSaved = (await db.get('a')) as Stunde;
    final moved = await repo.move(
      aSaved,
      toKlasseId: aSaved.klasseId,
      toDay: 3,
      toSlot: 5,
    );
    expect(moved, hasLength(2));

    final aAfter = (await db.get('a')) as Stunde;
    final bAfter = (await db.get('b')) as Stunde;
    expect(aAfter.day, equals(3));
    expect(aAfter.slot, equals(5));
    expect(bAfter.day, equals(3));
    expect(bAfter.slot, equals(5));
    expect(aAfter.klasseId, equals('k-A'));
    expect(bAfter.klasseId, equals('k-B'));
  });

  test('Stunde.move on coupled Stunde rejects cross-class move', () async {
    final a = Stunde(
      id: 'a',
      klasseId: 'k-A',
      day: 1,
      slot: 1,
      teacherId: 't-1',
      couplingGroupId: 'cg-2',
    );
    final b = Stunde(
      id: 'b',
      klasseId: 'k-B',
      day: 1,
      slot: 1,
      teacherId: 't-2',
      couplingGroupId: 'cg-2',
    );
    await db.put(a);
    await db.put(b);

    final repo = StundeRepository(db);
    final aSaved = (await db.get('a')) as Stunde;
    await expectLater(
      repo.move(
        aSaved,
        toKlasseId: 'k-C',
        toDay: 1,
        toSlot: 1,
      ),
      throwsStateError,
    );
  });

  test('debug: stundenByCouplingGroup view returns rows', () async {
    await db.put(
      Stunde(
        id: 'd1',
        klasseId: 'k-A',
        day: 1,
        slot: 1,
        teacherId: 't-1',
        couplingGroupId: 'g-X',
      ),
    );
    await db.put(
      Stunde(
        id: 'd2',
        klasseId: 'k-B',
        day: 1,
        slot: 1,
        teacherId: 't-2',
        couplingGroupId: 'g-X',
      ),
    );
    final all = await db.query(
      'stundenplanner/stundenByCouplingGroup',
      includeDocs: true,
    );
    // ignore: avoid_print
    print('view rows: ${all?.rows.map((r) => '${r.id}->${r.key}').toList()}');
    expect(all!.rows.length, equals(2));
  });

  test('couple then uncouple writes and then clears the group id', () async {
    final a = Stunde(
      id: 'a',
      klasseId: 'k-A',
      day: 1,
      slot: 1,
      teacherId: 't-1',
    );
    final b = Stunde(
      id: 'b',
      klasseId: 'k-B',
      day: 1,
      slot: 1,
      teacherId: 't-2',
    );
    await db.put(a);
    await db.put(b);

    final repo = StundeRepository(db);
    final aSaved = (await db.get('a')) as Stunde;
    final bSaved = (await db.get('b')) as Stunde;
    final coupled = await repo.couple([aSaved, bSaved]);
    expect(coupled, hasLength(2));
    final group = coupled.first.couplingGroupId;
    expect(group, isNotNull);
    expect(coupled.last.couplingGroupId, equals(group));

    final again = (await db.get('a')) as Stunde;
    await repo.uncouple(again);
    expect(((await db.get('a')) as Stunde).couplingGroupId, isNull);
    expect(((await db.get('b')) as Stunde).couplingGroupId, isNull);
  });

  test('conflictsAt returns klasseIds where a teacher is already booked',
      () async {
    final s1 = Stunde(
      id: 's1',
      klasseId: 'k-A',
      day: 1,
      slot: 1,
      teacherId: 't-1',
    );
    final s2 = Stunde(
      id: 's2',
      klasseId: 'k-B',
      day: 1,
      slot: 1,
      teacherId: 't-1',
    );
    final s3 = Stunde(
      id: 's3',
      klasseId: 'k-C',
      day: 1,
      slot: 2,
      teacherId: 't-1',
    );
    for (final s in [s1, s2, s3]) {
      await db.put(s);
    }

    final repo = StundeRepository(db);
    final bookings = await repo.conflictsAt(
      teacherId: 't-1',
      day: 1,
      slot: 1,
    );
    expect(bookings, containsAll(['k-A', 'k-B']));
    expect(bookings, hasLength(2));

    final slot2 = await repo.conflictsAt(
      teacherId: 't-1',
      day: 1,
      slot: 2,
    );
    expect(slot2, equals(['k-C']));
  });

  // Foundation for the app-wide "accept put exceptions" behaviour: a write
  // carrying a stale revision must surface as a CouchDB 409 that
  // [isRevisionConflict] recognises, so the admin dialogs and the model can
  // drop the lost write and let the changes feed re-sync (see
  // lib/db/write_conflict.dart). This holds for the local replica too — not
  // just the HTTP server — because replication advances the local rev.
  test('stale-rev put throws a conflict that isRevisionConflict detects',
      () async {
    await db.put(Fach(id: 'f-1', name: 'Englisch', shortName: 'E'));
    final v1 = (await db.get('f-1')) as Fach;

    // A second editor commits first, advancing the rev.
    await db.put(v1.copyWith(name: 'English'));

    // Our write still carries v1's rev → 409.
    Object? caught;
    try {
      await db.put(v1.copyWith(name: 'Englisch (mein Stand)'));
    } catch (e) {
      caught = e;
    }
    expect(caught, isNotNull);
    expect(isRevisionConflict(caught!), isTrue);

    // The DB kept the winning edit; our lost write changed nothing.
    expect(((await db.get('f-1')) as Fach).name, equals('English'));
  });

  test('isRevisionConflict ignores non-conflict errors', () {
    expect(isRevisionConflict(StateError('boom')), isFalse);
    expect(
      isRevisionConflict(CouchDbException(CouchDbStatusCodes.notFound, 'x')),
      isFalse,
    );
  });
}
