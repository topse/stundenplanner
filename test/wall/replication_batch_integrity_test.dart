import 'dart:async';

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/db/stundenplanner_migration.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/wall/timetable_data_model.dart';

/// Replication batches that another instance produced (notably an applied
/// solver plan: delete the old stunden, create fresh docs for the same
/// lessons) must leave every derived index intact — a drift schedules a
/// fail-safe reload and the wall visibly falls apart (CLAUDE.md §⚑2).
void main() {
  late Directory dir;
  late LocalDartCouchServer server;
  late DartCouchDb db;
  late StreamController<ChangeEntry> changesCtrl;
  late TimetableDataModel model;

  setUpAll(() async {
    DartCouchDb.ensureInitialized();
    initializeMappers();
    // Stunden reference lehrer/fach that these fixtures don't fully seed;
    // the DB-side checker has its own tests. The *in-memory* integrity check
    // is what this file exercises, and it is gated on the same flag, so it is
    // re-enabled per test below via [SanityChecker.enabled].
    SanityChecker.enabled = false;
  });

  setUp(() async {
    dir = Directory(
      p.join(
        Directory.systemTemp.path,
        'sp_repl_test_${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    server = LocalDartCouchServer(dir, migration: StundenplannerMigration());
    var existing = await server.db('testdb');
    if (existing == null) {
      await server.createDatabase('testdb');
      existing = await server.db('testdb');
    }
    db = existing!;
    changesCtrl = StreamController<ChangeEntry>.broadcast();
  });

  tearDown(() async {
    model.dispose();
    await changesCtrl.close();
    await server.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Future<void> seedAndInit({
    required List<Klasse> klassen,
    required List<Lehrer> lehrer,
    required List<Stunde> stunden,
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
    model = TimetableDataModel(
      db: db,
      testChanges: changesCtrl.stream,
      // Short enough that `settle()` outlasts it, so every test here actually
      // exercises the settled-state semantic check.
      sanitySettleDelay: const Duration(milliseconds: 100),
    );
    await model.init();
  }

  ChangeEntry upsert(Stunde s, {required String rev}) => ChangeEntry(
    id: s.id!,
    seq: '${s.id}-$rev',
    changes: [RevisionListEntry(rev: rev)],
    doc: s.copyWith(rev: rev),
  );

  ChangeEntry remove(String id, {required String rev}) => ChangeEntry(
    id: id,
    seq: '$id-$rev',
    changes: [RevisionListEntry(rev: rev)],
    deleted: true,
  );

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  /// Outlast the debounced semantic sanity check so it runs before the
  /// assertions.
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 400));

  final klassen = [
    Klasse(id: 'k1', name: '3a', color: 0),
    Klasse(id: 'k2', name: '3b', color: 0),
  ];
  final lehrer = [
    Lehrer(
      id: 'l1',
      name: 'Müller',
      shortName: 'MU',
      color: 0,
      weeklyHours: 24,
    ),
  ];

  test('plan apply seen remotely: delete + recreate at the same cell keeps the '
      'conflict index intact', () async {
    await seedAndInit(
      klassen: klassen,
      lehrer: lehrer,
      stunden: [
        Stunde(id: 'old', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'),
      ],
    );
    SanityChecker.enabled = true;
    addTearDown(() => SanityChecker.enabled = false);

    final reloads = <void>[];
    final sub = model.fatalReloads.listen(reloads.add);
    addTearDown(sub.cancel);

    // One replicated batch: the generated plan re-created the same lesson
    // under a fresh id and deleted the old doc.
    changesCtrl.add(
      upsert(
        Stunde(id: 'new', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'),
        rev: '1-new',
      ),
    );
    changesCtrl.add(remove('old', rev: '2-tomb'));
    await flush();
    await flush();
    await settle();

    expect(reloads, isEmpty, reason: 'no integrity violation expected');
    expect(model.klassenBookingTeacherAt('l1', 1, 1), equals({'k1'}));
  });

  test(
    'remote cross-class swap of one teacher keeps the conflict index intact',
    () async {
      await seedAndInit(
        klassen: klassen,
        lehrer: lehrer,
        stunden: [
          Stunde(id: 'a', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'),
          Stunde(id: 'b', klasseId: 'k2', day: 1, slot: 2, teacherId: 'l1'),
        ],
      );
      SanityChecker.enabled = true;
      addTearDown(() => SanityChecker.enabled = false);

      final reloads = <void>[];
      final sub = model.fatalReloads.listen(reloads.add);
      addTearDown(sub.cancel);

      // Another instance swapped the two lessons: both docs stay alive, but
      // during the batch they transiently share (teacher, day, slot).
      changesCtrl.add(
        upsert(
          Stunde(id: 'a', klasseId: 'k1', day: 1, slot: 2, teacherId: 'l1'),
          rev: '2-a',
        ),
      );
      changesCtrl.add(
        upsert(
          Stunde(id: 'b', klasseId: 'k2', day: 1, slot: 1, teacherId: 'l1'),
          rev: '2-b',
        ),
      );
      await flush();
      await flush();
      await settle();

      expect(reloads, isEmpty, reason: 'no integrity violation expected');
      expect(model.klassenBookingTeacherAt('l1', 1, 1), equals({'k2'}));
      expect(model.klassenBookingTeacherAt('l1', 1, 2), equals({'k1'}));
    },
  );

  // Replication delivers an arbitrary *prefix* of another instance's
  // transaction: a group-atomic write there arrives here as one batch, two
  // batches, or two batches seconds apart. Semantic invariants (a coupling
  // group is a well-formed same-slot cross-class pair, one teacher per cell,
  // refs resolve) therefore do not hold per batch — only once the stream goes
  // quiet. Tripping them mid-stream is a false positive, and the fail-safe
  // reload it triggers is what tears the wall apart.
  group('half-replicated remote transactions', () {
    Stunde coupled(String id, String klasseId, int slot) => Stunde(
      id: id,
      klasseId: klasseId,
      day: 1,
      slot: slot,
      teacherId: 'l1',
      couplingGroupId: 'g1',
    );

    test('one member of a coupled pair deleted ahead of its partner', () async {
      await seedAndInit(
        klassen: klassen,
        lehrer: lehrer,
        stunden: [coupled('c1', 'k1', 1), coupled('c2', 'k2', 1)],
      );
      SanityChecker.enabled = true;
      addTearDown(() => SanityChecker.enabled = false);

      final reloads = <void>[];
      final sub = model.fatalReloads.listen(reloads.add);
      addTearDown(sub.cancel);

      // Batch 1 carries only the first partner's tombstone.
      changesCtrl.add(remove('c1', rev: '2-tomb'));
      await flush();
      await flush();
      // Batch 2 completes the group-atomic delete.
      changesCtrl.add(remove('c2', rev: '2-tomb'));
      await flush();
      await flush();
      await settle();

      expect(reloads, isEmpty, reason: 'transient 1-member group is not drift');
    });

    test('a coupled pair moved one member per batch', () async {
      await seedAndInit(
        klassen: klassen,
        lehrer: lehrer,
        stunden: [coupled('c1', 'k1', 1), coupled('c2', 'k2', 1)],
      );
      SanityChecker.enabled = true;
      addTearDown(() => SanityChecker.enabled = false);

      final reloads = <void>[];
      final sub = model.fatalReloads.listen(reloads.add);
      addTearDown(sub.cancel);

      // The partners land in separate batches, so the group transiently spans
      // two slots — the shape `couplingGroupViolation` calls corruption.
      changesCtrl.add(upsert(coupled('c1', 'k1', 3), rev: '2-c1'));
      await flush();
      await flush();
      changesCtrl.add(upsert(coupled('c2', 'k2', 3), rev: '2-c2'));
      await flush();
      await flush();
      await settle();

      expect(reloads, isEmpty, reason: 'transient split group is not drift');
      expect(model.stundeById('c1')?.slot, equals(3));
      expect(model.stundeById('c2')?.slot, equals(3));
    });

    // The debounce must not amount to switching the checks off: a violation
    // the settle does not resolve is real corruption and still gets reported.
    test('a violation that outlives the settle is still reported', () async {
      final zoneErrors = <Object>[];
      final violations = <SanityViolation>[];
      final reloads = <void>[];

      await runZonedGuarded(() async {
        await seedAndInit(
          klassen: klassen,
          lehrer: lehrer,
          stunden: [coupled('c1', 'k1', 1), coupled('c2', 'k2', 1)],
        );
        SanityChecker.enabled = true;
        addTearDown(() => SanityChecker.enabled = false);
        final vSub = model.sanityViolations.listen(violations.add);
        addTearDown(vSub.cancel);
        final rSub = model.fatalReloads.listen(reloads.add);
        addTearDown(rSub.cancel);

        // The partner's tombstone never arrives: the group stays 1-member.
        changesCtrl.add(remove('c1', rev: '2-tomb'));
        await flush();
        await flush();
        await settle();
      }, (e, _) => zoneErrors.add(e));

      expect(violations, hasLength(1));
      expect(violations.single.message, contains('coupling group g1'));
      expect(
        zoneErrors.single,
        isA<SanityViolation>(),
        reason: 'still reported to the zone / crash reporter',
      );
      expect(
        reloads,
        isEmpty,
        reason: 'bad data is not index drift — a reload would only re-read it',
      );
    });
  });

  // A fail-safe reload can be requested twice before the first one finishes
  // (a batch violating integrity while an optimistic write is also failing,
  // or two violating batches in a row). Overlapping reloads must not seed the
  // indices twice — that renders every klasse column twice — nor leave an
  // orphaned changes subscription behind, which would double-deliver every
  // later change.
  test('overlapping resyncs seed the indices exactly once', () async {
    await seedAndInit(
      klassen: klassen,
      lehrer: lehrer,
      stunden: [
        Stunde(id: 'a', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'),
      ],
    );

    await Future.wait([
      model.resyncFromDb(reason: 'first'),
      model.resyncFromDb(reason: 'second'),
    ]);

    expect(model.klasseOrder.value, equals(['k1', 'k2']));

    // Exactly one live changes subscription: a remote change is reported once.
    final remote = <String?>[];
    final sub = model.remoteChanges.listen((c) => remote.add(c.stundeId));
    addTearDown(sub.cancel);
    changesCtrl.add(
      upsert(
        Stunde(id: 'a', klasseId: 'k1', day: 1, slot: 2, teacherId: 'l1'),
        rev: '2-a',
      ),
    );
    await flush();
    await flush();
    await settle();

    expect(remote, equals(['a']));
  });
}
