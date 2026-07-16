import 'dart:async';

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/db/stundenplanner_migration.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/wall/cell_key.dart';
import 'package:stundenplanner/wall/column_anchor.dart';
import 'package:stundenplanner/wall/drag_drop_handler.dart';
import 'package:stundenplanner/wall/drag_session.dart';
import 'package:stundenplanner/wall/drag_validation.dart';
import 'package:stundenplanner/wall/overwrite_event.dart';
import 'package:stundenplanner/wall/remote_change.dart';
import 'package:stundenplanner/wall/timetable_data_model.dart';

void main() {
  late Directory dir;
  late LocalDartCouchServer server;
  late DartCouchDb db;
  late StreamController<ChangeEntry> changesCtrl;
  late TimetableDataModel model;

  setUpAll(() async {
    DartCouchDb.ensureInitialized();
    initializeMappers();
    // Tests intentionally seed minimal state (e.g. stunden without their
    // referenced lehrer/fach), so the DB-level invariant checker would fire
    // false positives. The checker is exercised through its own tests.
    SanityChecker.enabled = false;
  });

  setUp(() async {
    dir = Directory(
      p.join(
        Directory.systemTemp.path,
        'sp_wall_test_${DateTime.now().microsecondsSinceEpoch}',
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

  // ── Helpers ───────────────────────────────────────────────────────────────

  /// Seed the DB, build the model, and call init().
  Future<void> seedAndInit({
    List<Klasse> klassen = const [],
    List<Lehrer> lehrer = const [],
    List<Fach> faecher = const [],
    List<Stunde> stunden = const [],
    List<AttributeCategory> attributeCategories = const [],
    List<Attribute> attributes = const [],
    ProjectSettings? settings,
    DateTime Function()? clock,
  }) async {
    for (final k in klassen) {
      await db.put(k);
    }
    for (final l in lehrer) {
      await db.put(l);
    }
    for (final f in faecher) {
      await db.put(f);
    }
    for (final c in attributeCategories) {
      await db.put(c);
    }
    for (final a in attributes) {
      await db.put(a);
    }
    for (final s in stunden) {
      await db.put(s);
    }
    if (settings != null) await db.put(settings);

    model = TimetableDataModel(
      db: db,
      testChanges: changesCtrl.stream,
      clock: clock,
    );
    await model.init();
  }

  ChangeEntry stundeChange(Stunde stunde, {required String seq, required String rev}) {
    final withRev = stunde.copyWith(rev: rev);
    return ChangeEntry(
      id: stunde.id!,
      seq: seq,
      changes: [RevisionListEntry(rev: rev)],
      doc: withRev,
    );
  }

  ChangeEntry lehrerChange(Lehrer lehrer, {required String seq, required String rev}) {
    final withRev = lehrer.copyWith(rev: rev);
    return ChangeEntry(
      id: lehrer.id!,
      seq: seq,
      changes: [RevisionListEntry(rev: rev)],
      doc: withRev,
    );
  }

  ChangeEntry deleteChange(String id, {required String seq, required String rev}) {
    return ChangeEntry(
      id: id,
      seq: seq,
      changes: [RevisionListEntry(rev: rev)],
      deleted: true,
    );
  }

  /// Let microtasks (including the coalescing flush) run.
  Future<void> flush() => Future<void>.delayed(Duration.zero);

  // ═══════════════════════════════════════════════════════════════════════════
  // Tests
  // ═══════════════════════════════════════════════════════════════════════════

  test('Seed from fixture populates notifiers correctly', () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0xFF0000),
        Klasse(id: 'k2', name: '3b', color: 0x00FF00),
      ],
      lehrer: [
        Lehrer(id: 'l1', name: 'Müller', shortName: 'MU', color: 0xFF0000, weeklyHours: 24),
      ],
      faecher: [
        Fach(id: 'f1', name: 'Mathe', shortName: 'M'),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1', fachId: 'f1'),
        Stunde(id: 's2', klasseId: 'k2', day: 1, slot: 1, teacherId: 'l1'),
      ],
      settings: ProjectSettings(schoolYear: '2026/27'),
    );

    // Klasse order.
    expect(model.klasseOrder.value, equals(['k1', 'k2']));

    // Klasse notifiers.
    expect(model.klasseFor('k1').value?.name, equals('3a'));
    expect(model.klasseFor('k2').value?.name, equals('3b'));

    // Lehrer/Fach.
    expect(model.lehrerFor('l1').value?.shortName, equals('MU'));
    expect(model.fachFor('f1').value?.shortName, equals('M'));

    // Settings.
    expect(model.projectSettings.value?.schoolYear, equals('2026/27'));

    // Cell states.
    final cell1 = model.cellAt(CellKey('k1', 1, 1));
    expect(cell1.value.stunden, hasLength(1));
    expect(cell1.value.stunden.first.id, equals('s1'));

    // Conflict: l1 is booked in both k1 and k2 at day=1/slot=1.
    expect(cell1.value.hasConflict, isTrue);

    final cell2 = model.cellAt(CellKey('k2', 1, 1));
    expect(cell2.value.hasConflict, isTrue);

    // Empty cell.
    final empty = model.cellAt(CellKey('k1', 1, 2));
    expect(empty.value.isEmpty, isTrue);

    // Synchronous reads.
    expect(model.klassenBookingTeacherAt('l1', 1, 1), equals({'k1', 'k2'}));
  });

  test('Per-doc change fires only the matching cell notifier', () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'),
        Stunde(id: 's2', klasseId: 'k2', day: 2, slot: 3, teacherId: 'l2'),
      ],
    );

    int cell1Fires = 0;
    int cell2Fires = 0;
    model.cellAt(CellKey('k1', 1, 1)).addListener(() => cell1Fires++);
    model.cellAt(CellKey('k2', 2, 3)).addListener(() => cell2Fires++);

    // Push a change only for s2.
    changesCtrl.add(stundeChange(
      Stunde(id: 's2', klasseId: 'k2', day: 2, slot: 3, teacherId: 'l2', fachId: 'f-new'),
      seq: '100-x',
      rev: '2-abc',
    ));
    await flush();

    expect(cell2Fires, equals(1), reason: 'cell (k2,2,3) should fire once');
    expect(cell1Fires, equals(0), reason: 'cell (k1,1,1) should not fire');
  });

  test('lock buffers remote events; unlock flushes them', () async {
    await seedAndInit(
      klassen: [Klasse(id: 'k1', name: '3a', color: 0)],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'),
      ],
    );

    int fires = 0;
    model.cellAt(CellKey('k1', 1, 1)).addListener(() => fires++);

    // Lock s1.
    model.lock('s1');

    // Push a change while locked.
    changesCtrl.add(stundeChange(
      Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1', fachId: 'f-x'),
      seq: '50-a',
      rev: '2-locked',
    ));
    await flush();

    expect(fires, equals(0), reason: 'locked stunde should not trigger notification');

    // Unlock → buffered event replays.
    model.unlock('s1');
    await flush();

    expect(fires, equals(1), reason: 'unlock should replay the buffered event');
    expect(model.cellAt(CellKey('k1', 1, 1)).value.stunden.first.fachId,
        equals('f-x'));
  });

  test('Multiple simultaneous changes coalesce into one flush', () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1', couplingGroupId: 'cg1'),
        Stunde(id: 's2', klasseId: 'k2', day: 1, slot: 1, teacherId: 'l2', couplingGroupId: 'cg1'),
      ],
    );

    int cell1Fires = 0;
    int cell2Fires = 0;
    model.cellAt(CellKey('k1', 1, 2)).addListener(() => cell1Fires++);
    model.cellAt(CellKey('k2', 1, 2)).addListener(() => cell2Fires++);

    // Push two changes synchronously (simulating bulkDocs coupled move).
    changesCtrl.add(stundeChange(
      Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 2, teacherId: 'l1', couplingGroupId: 'cg1'),
      seq: '60-a',
      rev: '2-move1',
    ));
    changesCtrl.add(stundeChange(
      Stunde(id: 's2', klasseId: 'k2', day: 1, slot: 2, teacherId: 'l2', couplingGroupId: 'cg1'),
      seq: '61-b',
      rev: '2-move2',
    ));
    await flush();

    // Both target cells should fire exactly once (one flush, one rebuild each).
    expect(cell1Fires, equals(1));
    expect(cell2Fires, equals(1));
  });

  test('Lehrer color change fans out to all cells using that teacher', () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
      ],
      lehrer: [
        Lehrer(id: 'l1', name: 'Müller', shortName: 'MU', color: 0xFF0000, weeklyHours: 24),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'),
        Stunde(id: 's2', klasseId: 'k2', day: 2, slot: 3, teacherId: 'l1'),
      ],
    );

    int lehrerFires = 0;
    model.lehrerFor('l1').addListener(() => lehrerFires++);

    final remoteEvents = <RemoteChange>[];
    model.remoteChanges.listen(remoteEvents.add);

    // Change l1's color (remote-origin — rev not enrolled).
    changesCtrl.add(lehrerChange(
      Lehrer(id: 'l1', name: 'Müller', shortName: 'MU', color: 0x00FF00, weeklyHours: 24),
      seq: '70-a',
      rev: '2-newcolor',
    ));
    await flush();

    // Lehrer notifier fires with the new color.
    expect(lehrerFires, equals(1));
    expect(model.lehrerFor('l1').value?.color, equals(0x00FF00));

    // RemoteChange events emitted for both cells using l1, but not the empty cell.
    final affectedCells = remoteEvents.map((e) => e.cell).toSet();
    expect(affectedCells, contains(CellKey('k1', 1, 1)));
    expect(affectedCells, contains(CellKey('k2', 2, 3)));
    expect(affectedCells, isNot(contains(CellKey('k1', 1, 2))));
  });

  test('Tombstone: deleted stunde with no doc body is handled via index lookup', () async {
    await seedAndInit(
      klassen: [Klasse(id: 'k1', name: '3a', color: 0)],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'),
      ],
    );

    final cell = model.cellAt(CellKey('k1', 1, 1));
    expect(cell.value.stunden, hasLength(1));

    // Push a tombstone (no doc body, just deleted flag).
    changesCtrl.add(deleteChange('s1', seq: '80-del', rev: '2-tomb'));
    await flush();

    expect(cell.value.isEmpty, isTrue);
  });

  test('Rev-origin: local writes do not emit RemoteChange; unknown revs do', () async {
    await seedAndInit(
      klassen: [Klasse(id: 'k1', name: '3a', color: 0)],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'),
      ],
    );

    final remoteEvents = <RemoteChange>[];
    model.remoteChanges.listen(remoteEvents.add);

    // Simulate a local write by enrolling the rev.
    // (In real usage, a write wrapper does this.)
    // We call assign which enrolls the rev internally.
    final assigned = await model.assign(
      klasseId: 'k1',
      day: 1,
      slot: 2,
      teacherId: 'l2',
    );

    // Push a change with the same rev → should be classified as local.
    changesCtrl.add(stundeChange(
      Stunde(id: assigned.id!, klasseId: 'k1', day: 1, slot: 2, teacherId: 'l2'),
      seq: '90-loc',
      rev: assigned.rev!,
    ));
    await flush();

    expect(remoteEvents, isEmpty, reason: 'local rev should not emit RemoteChange');

    // Push a change with an unknown rev → should be classified as remote.
    changesCtrl.add(stundeChange(
      Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1', fachId: 'f-remote'),
      seq: '91-rem',
      rev: '99-unknown',
    ));
    await flush();

    expect(remoteEvents, hasLength(1));
    expect(remoteEvents.first.cell, equals(CellKey('k1', 1, 1)));
  });

  test('Rev-origin TTL: expired local rev is reclassified as remote', () async {
    var now = DateTime(2026, 1, 1, 12, 0, 0);

    await seedAndInit(
      klassen: [Klasse(id: 'k1', name: '3a', color: 0)],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'),
      ],
      clock: () => now,
    );

    final remoteEvents = <RemoteChange>[];
    model.remoteChanges.listen(remoteEvents.add);

    // Simulate a local write.
    final assigned = await model.assign(
      klasseId: 'k1',
      day: 1,
      slot: 2,
      teacherId: 'l2',
    );

    // Advance clock past 5s TTL.
    now = now.add(const Duration(seconds: 6));

    // Push the same rev — TTL expired, so now classified as remote.
    changesCtrl.add(stundeChange(
      Stunde(id: assigned.id!, klasseId: 'k1', day: 1, slot: 2, teacherId: 'l2'),
      seq: '95-exp',
      rev: assigned.rev!,
    ));
    await flush();

    expect(remoteEvents, hasLength(1),
        reason: 'expired local rev should be treated as remote');
  });

  test('Klasse delete removes it from klasseOrder', () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
      ],
    );

    expect(model.klasseOrder.value, equals(['k1', 'k2']));

    changesCtrl.add(deleteChange('k1', seq: '100-d', rev: '2-del'));
    await flush();

    expect(model.klasseOrder.value, equals(['k2']));
    expect(model.klasseFor('k1').value, isNull);
  });

  test('Conflict flag updates when a teacher is removed from a slot', () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'),
        Stunde(id: 's2', klasseId: 'k2', day: 1, slot: 1, teacherId: 'l1'),
      ],
    );

    // Both cells should show conflict initially.
    expect(model.cellAt(CellKey('k1', 1, 1)).value.hasConflict, isTrue);
    expect(model.cellAt(CellKey('k2', 1, 1)).value.hasConflict, isTrue);

    // Delete s2 → l1 is no longer double-booked.
    changesCtrl.add(deleteChange('s2', seq: '110-d', rev: '2-del'));
    await flush();

    expect(model.cellAt(CellKey('k1', 1, 1)).value.hasConflict, isFalse);
    expect(model.cellAt(CellKey('k2', 1, 1)).value.isEmpty, isTrue);
  });

  test('Unlock emits OverwriteEvent for remote-origin buffered tombstone',
      () async {
    await seedAndInit(
      klassen: [Klasse(id: 'k1', name: '3a', color: 0)],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'),
      ],
    );

    final overwrites = <OverwriteEvent>[];
    model.overwrittenRemotely.listen(overwrites.add);

    model.lock('s1');

    // Remote tombstone arrives while s1 is locked.
    changesCtrl.add(deleteChange('s1', seq: '120-d', rev: '2-remote-tomb'));
    await flush();
    expect(overwrites, isEmpty,
        reason: 'no emission while still locked');

    model.unlock('s1');
    await flush();

    expect(overwrites, hasLength(1));
    expect(overwrites.first.stundeId, equals('s1'));
    expect(overwrites.first.kind, equals(ChangeKind.deleted));
    // Replay still applies: cell is now empty.
    expect(model.cellAt(CellKey('k1', 1, 1)).value.isEmpty, isTrue);
  });

  test('Unlock does NOT emit OverwriteEvent for local-origin buffered event',
      () async {
    await seedAndInit(
      klassen: [Klasse(id: 'k1', name: '3a', color: 0)],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'),
      ],
    );

    final overwrites = <OverwriteEvent>[];
    model.overwrittenRemotely.listen(overwrites.add);

    // Enroll a local rev, then lock, then deliver that same rev.
    final updated = await model.changeFach(
      model.cellAt(CellKey('k1', 1, 1)).value.stunden.first,
      'f-new',
    );
    model.lock('s1');
    changesCtrl.add(stundeChange(
      updated,
      seq: '130-l',
      rev: updated.rev!,
    ));
    await flush();

    model.unlock('s1');
    await flush();

    expect(overwrites, isEmpty,
        reason: 'local-origin buffered events should not surface as overwrite');
  });

  test('Coupling partners are reflected in CellState', () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1', couplingGroupId: 'cg1'),
        Stunde(id: 's2', klasseId: 'k2', day: 1, slot: 1, teacherId: 'l2', couplingGroupId: 'cg1'),
      ],
    );

    final cell1 = model.cellAt(CellKey('k1', 1, 1)).value;
    expect(cell1.couplingPartnerCells, contains(CellKey('k2', 1, 1)));

    final cell2 = model.cellAt(CellKey('k2', 1, 1)).value;
    expect(cell2.couplingPartnerCells, contains(CellKey('k1', 1, 1)));

    // Synchronous read API.
    expect(model.isCouplingMember('s1'), isTrue);
    expect(model.couplingPartnersOf('s1'), equals({'s1', 's2'}));
  });

  // ─── Coupling consistency (same-slot invariant) ──────────────────────────

  test('init repairs a coupling group whose members span different slots',
      () async {
    // Legacy bad data: same couplingGroupId but different slots (s1 @ slot1,
    // s2 @ slot2). init() must uncouple them before any consistency check.
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1', couplingGroupId: 'cg1'),
        Stunde(id: 's2', klasseId: 'k2', day: 1, slot: 2, teacherId: 'l2', couplingGroupId: 'cg1'),
      ],
    );

    expect(model.stundeById('s1')!.couplingGroupId, isNull);
    expect(model.stundeById('s2')!.couplingGroupId, isNull);
    expect(model.isCouplingMember('s1'), isFalse);
    // The uncouple is persisted, not just in-memory.
    final s1 = await db.get('s1');
    expect((s1 as Stunde).couplingGroupId, isNull);
  });

  test('init repairs an orphaned 1-member coupling group', () async {
    await seedAndInit(
      klassen: [Klasse(id: 'k1', name: '3a', color: 0)],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1', couplingGroupId: 'orphan'),
      ],
    );
    expect(model.stundeById('s1')!.couplingGroupId, isNull);
  });

  test('init leaves a well-formed coupling group intact', () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1', couplingGroupId: 'cg1'),
        Stunde(id: 's2', klasseId: 'k2', day: 1, slot: 1, teacherId: 'l2', couplingGroupId: 'cg1'),
      ],
    );
    expect(model.couplingPartnersOf('s1'), equals({'s1', 's2'}));
  });

  test('canCouple rejects different-slot selections', () async {
    // Same-klasse-same-slot is no longer a distinct case — it's a
    // multi-teacher cell, covered by the exclusivity test below.
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'),
        Stunde(id: 's2', klasseId: 'k2', day: 1, slot: 1, teacherId: 'l2'),
        Stunde(id: 's3', klasseId: 'k2', day: 1, slot: 2, teacherId: 'l2'),
      ],
    );
    final s1 = model.stundeById('s1')!;
    final s2 = model.stundeById('s2')!;
    final s3 = model.stundeById('s3')!;

    expect(model.canCouple([s1, s2]), isTrue, reason: 'same slot, distinct klassen');
    expect(model.canCouple([s1, s3]), isFalse, reason: 'different slots');
    expect(model.canCouple([s1]), isFalse, reason: 'needs ≥2');
    expect(() => model.couple([s1, s3]), throwsArgumentError);
  });

  test('coupledCopy duplicates every member into a fresh group, shifted by the '
      'drag delta (#17)', () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1', couplingGroupId: 'cg1'),
        Stunde(id: 's2', klasseId: 'k2', day: 1, slot: 1, teacherId: 'l2', couplingGroupId: 'cg1'),
      ],
    );

    // Copy the couple from slot 1 to slot 3 (Δslot = +2).
    final created =
        await model.coupledCopy(model.stundeById('s1')!, toDay: 1, toSlot: 3);

    // Originals untouched.
    expect(model.stundeById('s1'), isNotNull);
    expect(model.stundeById('s2'), isNotNull);
    // Two fresh copies, both at slot 3, one per original klasse, sharing one
    // *new* coupling group (distinct from cg1).
    expect(created, hasLength(2));
    final newGroup = created.first.couplingGroupId;
    expect(newGroup, isNotNull);
    expect(newGroup, isNot('cg1'));
    expect(created.every((s) => s.couplingGroupId == newGroup), isTrue);
    expect(created.every((s) => s.slot == 3 && s.day == 1), isTrue);
    expect(created.map((s) => s.klasseId).toSet(), {'k1', 'k2'});
    // The new group is a valid coupling pair.
    expect(couplingGroupViolation(created), isNull);
  });

  test('weightFor = (Σ attribute factors, or 1.0) × klasse faktor; stundeValue '
      'delegates to it (#13)', () async {
    await seedAndInit(
      klassen: [Klasse(id: 'k1', name: '3a', color: 0, lehrerStundenFaktor: 0.5)],
      attributeCategories: [AttributeCategory(id: 'c', name: 'HJ', order: 0)],
      attributes: [
        Attribute(id: 'a1', categoryId: 'c', name: 'A1', factor: 2.0, order: 0),
        Attribute(id: 'a2', categoryId: 'c', name: 'A2', factor: 0.5, order: 1),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1', attributeIds: ['a1', 'a2']),
      ],
    );

    // No attributes → base 1.0 × faktor 0.5.
    expect(model.weightFor(const [], 'k1'), 0.5);
    // (2.0 + 0.5) × 0.5 = 1.25.
    expect(model.weightFor(const ['a1', 'a2'], 'k1'), 1.25);
    // stundeValue is a thin wrapper over weightFor.
    expect(model.stundeValue(model.stundeById('s1')!), 1.25);
  });

  test('predictDropConflict checks every member of a combined Pre-Plan drag, '
      'not just the phantom (#25)', () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
      ],
      // Teacher tA already teaches k2 at (day1, slot1).
      stunden: [
        Stunde(id: 'x', klasseId: 'k2', day: 1, slot: 1, teacherId: 'tA'),
      ],
    );

    // Combined blueprint [tB, tA] — phantom mirrors the *first* member (tB,
    // which is free), but the second member (tA) would collide in k1.
    final session = DragSession.preplanBlueprint(
      members: const [
        (teacherId: 'tB', fachId: null, raumId: null, klasseId: null, attributeIds: <String>[]),
        (teacherId: 'tA', fachId: null, raumId: null, klasseId: null, attributeIds: <String>[]),
      ],
      dragDataId: 'dd',
    );
    final result = predictDropConflict(
      model: model,
      session: session,
      target: CellKey.of(const KlasseAnchor('k1'), 1, 1),
      op: DropOp.move,
    );
    expect(result.teacher, isTrue,
        reason: 'tA (2nd member) conflicts with its k2 booking');
  });

  test('writeSourceToRunSlots assigns a sidebar member into every run slot — '
      'replacing a double-height run from the sidebar repopulates it (#21)',
      () async {
    await seedAndInit(klassen: [Klasse(id: 'k1', name: '3a', color: 0)]);

    final session = DragSession.sidebar(teacherId: 'tA');
    await writeSourceToRunSlots(model, session, [
      CellKey('k1', 1, 1),
      CellKey('k1', 1, 2),
    ]);

    final s1 = model.cellAt(CellKey('k1', 1, 1)).value.stunden;
    final s2 = model.cellAt(CellKey('k1', 1, 2)).value.stunden;
    expect(s1, hasLength(1));
    expect(s2, hasLength(1));
    expect(s1.first.teacherId, 'tA');
    expect(s2.first.teacherId, 'tA');
  });

  test('deleteStundenWithCouplingGroups removes the whole group', () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1', couplingGroupId: 'cg1'),
        Stunde(id: 's2', klasseId: 'k2', day: 1, slot: 1, teacherId: 'l2', couplingGroupId: 'cg1'),
      ],
    );

    // Delete only the k1 member; its coupled partner must go too.
    await model.deleteStundenWithCouplingGroups([model.stundeById('s1')!]);

    expect(model.stundeById('s1'), isNull);
    expect(model.stundeById('s2'), isNull);
    expect(await db.get('s1'), isNull);
    expect(await db.get('s2'), isNull);
  });

  // ─── Split gesture ("Paare öffnen" on a coupled member) ──────────────────

  test('split move relocates one coupled member to another klasse, pair stays '
      'valid', () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
        Klasse(id: 'k3', name: '3c', color: 0),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 3, teacherId: 'l1', couplingGroupId: 'cg1'),
        Stunde(id: 's2', klasseId: 'k2', day: 1, slot: 3, teacherId: 'l2', couplingGroupId: 'cg1'),
      ],
    );

    // Split move: s1 (k1) → k3, same slot. This is the exact write the split
    // drop performs (moveStundeToCell, NOT move() — no group fan-out).
    await model.moveStundeToCell(model.stundeById('s1')!, CellKey('k3', 1, 3));

    final movedS1 = model.stundeById('s1')!;
    expect(movedS1.klasseId, 'k3', reason: 'only this member changed klasse');
    expect(movedS1.day, 1);
    expect(movedS1.slot, 3, reason: 'split never changes the slot');
    expect(movedS1.couplingGroupId, 'cg1', reason: 'still coupled');

    final s2 = model.stundeById('s2')!;
    expect(s2.klasseId, 'k2', reason: 'partner untouched');
    expect(s2.day, 1);
    expect(s2.slot, 3);

    expect(model.couplingPartnersOf('s1'), equals({'s1', 's2'}));
    expect(couplingGroupViolation([movedS1, s2]), isNull);
  });

  test('splitCoupledTargetValid: same-slot empty other-klasse OK; rejects '
      'different slot / member klasse / occupied', () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
        Klasse(id: 'k3', name: '3c', color: 0),
        Klasse(id: 'k4', name: '3d', color: 0),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 3, teacherId: 'l1', couplingGroupId: 'cg1'),
        Stunde(id: 's2', klasseId: 'k2', day: 1, slot: 3, teacherId: 'l2', couplingGroupId: 'cg1'),
        // Non-coupled occupant in k4 at the same slot.
        Stunde(id: 'occ', klasseId: 'k4', day: 1, slot: 3, teacherId: 'l3'),
      ],
    );
    final session = DragSession(
      stunde: model.stundeById('s1')!,
      sourceAnchor: const KlasseAnchor('k1'),
      copyMode: false,
      partners: [model.stundeById('s1')!],
      splitCoupled: true,
    );

    // Valid: empty cell in another klasse at the same slot.
    expect(splitCoupledTargetValid(model, session, CellKey('k3', 1, 3)), isTrue);
    // Invalid: different slot.
    expect(splitCoupledTargetValid(model, session, CellKey('k3', 1, 5)), isFalse);
    // Invalid: destination klasse already hosts a group member.
    expect(splitCoupledTargetValid(model, session, CellKey('k2', 1, 3)), isFalse);
    // Invalid: destination cell occupied by a non-partner.
    expect(splitCoupledTargetValid(model, session, CellKey('k4', 1, 3)), isFalse);
    // Invalid: non-klasse target.
    expect(
      splitCoupledTargetValid(model, session, CellKey.of(const LehrerAnchor('l1'), 1, 3)),
      isFalse,
    );
  });

  test('deleteSplitCoupledMember removes one member and uncouples a lone '
      'survivor', () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1', couplingGroupId: 'cg1'),
        Stunde(id: 's2', klasseId: 'k2', day: 1, slot: 1, teacherId: 'l2', couplingGroupId: 'cg1'),
      ],
    );

    await model.deleteSplitCoupledMember(model.stundeById('s1')!);

    expect(model.stundeById('s1'), isNull);
    final s2 = model.stundeById('s2')!;
    expect(s2.couplingGroupId, isNull, reason: 'lone survivor is uncoupled');
  });

  test('deleteSplitCoupledMember keeps a 3-way couple coupled after losing one',
      () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
        Klasse(id: 'k3', name: '3c', color: 0),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1', couplingGroupId: 'cg1'),
        Stunde(id: 's2', klasseId: 'k2', day: 1, slot: 1, teacherId: 'l2', couplingGroupId: 'cg1'),
        Stunde(id: 's3', klasseId: 'k3', day: 1, slot: 1, teacherId: 'l3', couplingGroupId: 'cg1'),
      ],
    );

    await model.deleteSplitCoupledMember(model.stundeById('s1')!);

    expect(model.stundeById('s1'), isNull);
    expect(model.stundeById('s2')!.couplingGroupId, 'cg1');
    expect(model.stundeById('s3')!.couplingGroupId, 'cg1');
    expect(model.couplingPartnersOf('s2'), equals({'s2', 's3'}));
  });

  // ─── Coupled move onto occupied destinations (replace / swap) ────────────

  /// Seeds a 2-way couple A(k1)/B(k2) at slot 3, plus whatever [extra] needs.
  Future<void> seedCouple({List<Stunde> extra = const []}) => seedAndInit(
        klassen: [
          Klasse(id: 'k1', name: '3a', color: 0),
          Klasse(id: 'k2', name: '3b', color: 0),
          Klasse(id: 'k3', name: '3c', color: 0),
        ],
        stunden: [
          Stunde(id: 'a', klasseId: 'k1', day: 1, slot: 3, teacherId: 'l1', couplingGroupId: 'cg1'),
          Stunde(id: 'b', klasseId: 'k2', day: 1, slot: 3, teacherId: 'l2', couplingGroupId: 'cg1'),
          ...extra,
        ],
      );

  DragSession coupleSession() => DragSession(
        stunde: model.stundeById('a')!,
        sourceAnchor: const KlasseAnchor('k1'),
        copyMode: false,
        partners: [model.stundeById('a')!, model.stundeById('b')!],
        dragDataId: 'a',
      );

  CoupledDropMode modeAt(int day, int slot) => coupledDropModeAt(
        model,
        coupleSession(),
        CellKey('k1', day, slot),
        numDays: 5,
        numSlots: 8,
      );

  test('coupledDropModeAt: all-empty destinations → move', () async {
    await seedCouple();
    expect(modeAt(1, 5), CoupledDropMode.move);
  });

  test('coupledDropModeAt: occupied destination → replaceSwap', () async {
    await seedCouple(extra: [
      Stunde(id: 'x', klasseId: 'k1', day: 1, slot: 5, teacherId: 'l3'),
    ]);
    expect(modeAt(1, 5), CoupledDropMode.replaceSwap);
  });

  test('coupledDropModeAt: out of grid → invalid', () async {
    await seedCouple();
    expect(modeAt(1, 9), CoupledDropMode.invalid); // slot 9 > numSlots 8
  });

  test('coupledDropModeAt: foreign couple escaping our destinations → invalid',
      () async {
    // X(k1,s5) coupled to Z(k3,s5); k3 is NOT one of our destinations
    // {k1,k2}, so replace/swap would orphan Z → block.
    await seedCouple(extra: [
      Stunde(id: 'x', klasseId: 'k1', day: 1, slot: 5, teacherId: 'l3', couplingGroupId: 'cg2'),
      Stunde(id: 'z', klasseId: 'k3', day: 1, slot: 5, teacherId: 'l4', couplingGroupId: 'cg2'),
    ]);
    expect(modeAt(1, 5), CoupledDropMode.invalid);
  });

  test('coupledDropModeAt: foreign couple fully inside our destinations → '
      'replaceSwap', () async {
    // X(k1,s5)+Y(k2,s5) form a couple spanning exactly our destination
    // columns → a clean couple-for-couple exchange is allowed.
    await seedCouple(extra: [
      Stunde(id: 'x', klasseId: 'k1', day: 1, slot: 5, teacherId: 'l3', couplingGroupId: 'cg2'),
      Stunde(id: 'y', klasseId: 'k2', day: 1, slot: 5, teacherId: 'l4', couplingGroupId: 'cg2'),
    ]);
    expect(modeAt(1, 5), CoupledDropMode.replaceSwap);
  });

  test('coupledReplace clears all destinations and moves the couple', () async {
    await seedCouple(extra: [
      Stunde(id: 'x', klasseId: 'k1', day: 1, slot: 5, teacherId: 'l3'),
      Stunde(id: 'y', klasseId: 'k2', day: 1, slot: 5, teacherId: 'l4'),
    ]);
    await coupledReplace(model, coupleSession(), CellKey('k1', 1, 5));

    expect(model.stundeById('x'), isNull);
    expect(model.stundeById('y'), isNull);
    final a = model.stundeById('a')!;
    final b = model.stundeById('b')!;
    expect((a.day, a.slot, a.klasseId), (1, 5, 'k1'));
    expect((b.day, b.slot, b.klasseId), (1, 5, 'k2'));
    expect(couplingGroupViolation([a, b]), isNull);
  });

  test('coupledSwap exchanges with non-coupled occupants; couple stays valid',
      () async {
    await seedCouple(extra: [
      Stunde(id: 'x', klasseId: 'k1', day: 1, slot: 5, teacherId: 'l3'),
      Stunde(id: 'y', klasseId: 'k2', day: 1, slot: 5, teacherId: 'l4'),
    ]);
    await coupledSwap(model, coupleSession(), CellKey('k1', 1, 5));

    // Couple moved to slot 5; displaced occupants went to the couple's old slot.
    expect((model.stundeById('a')!.day, model.stundeById('a')!.slot), (1, 5));
    expect((model.stundeById('b')!.day, model.stundeById('b')!.slot), (1, 5));
    expect((model.stundeById('x')!.klasseId, model.stundeById('x')!.slot), ('k1', 3));
    expect((model.stundeById('y')!.klasseId, model.stundeById('y')!.slot), ('k2', 3));
    expect(couplingGroupViolation([model.stundeById('a')!, model.stundeById('b')!]), isNull);
  });

  test('coupledSwap with a fully-contained foreign couple keeps BOTH couples '
      'valid', () async {
    await seedCouple(extra: [
      Stunde(id: 'x', klasseId: 'k1', day: 1, slot: 5, teacherId: 'l3', couplingGroupId: 'cg2'),
      Stunde(id: 'y', klasseId: 'k2', day: 1, slot: 5, teacherId: 'l4', couplingGroupId: 'cg2'),
    ]);
    await coupledSwap(model, coupleSession(), CellKey('k1', 1, 5));

    final a = model.stundeById('a')!, b = model.stundeById('b')!;
    final x = model.stundeById('x')!, y = model.stundeById('y')!;
    // Our couple now at slot 5, the foreign couple at slot 3 — both intact.
    expect((a.slot, b.slot), (5, 5));
    expect((x.slot, y.slot), (3, 3));
    expect(couplingGroupViolation([a, b]), isNull);
    expect(couplingGroupViolation([x, y]), isNull);
    expect(model.couplingPartnersOf('x'), equals({'x', 'y'}));
  });

  // ─── Coupling ⟂ multi-teacher exclusivity ────────────────────────────────

  test('canCouple rejects a Stunde that shares its slot with another teacher',
      () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
      ],
      stunden: [
        // (k1,1,1) is a multi-teacher cell: l1 + l2.
        Stunde(id: 'a', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'),
        Stunde(id: 'a2', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l2'),
        // (k2,1,1) is solo.
        Stunde(id: 'b', klasseId: 'k2', day: 1, slot: 1, teacherId: 'l3'),
      ],
    );
    final a = model.stundeById('a')!;
    final b = model.stundeById('b')!;
    expect(model.canCouple([a, b]), isFalse,
        reason: 'a shares its slot with l2');
    expect(() => model.couple([a, b]), throwsArgumentError);
  });

  test('canCouple rejects a selection where two members share a teacher',
      () async {
    // Same teacher across two classes at the same slot would double-book the
    // teacher (conflict). Coupling it is forbidden at the entry point.
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
        Klasse(id: 'k3', name: '3c', color: 0),
      ],
      stunden: [
        Stunde(id: 'a', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'),
        // Same teacher l1 in another class, same slot.
        Stunde(id: 'b', klasseId: 'k2', day: 1, slot: 1, teacherId: 'l1'),
        // Distinct teacher l2 — couplable with a.
        Stunde(id: 'c', klasseId: 'k3', day: 1, slot: 1, teacherId: 'l2'),
      ],
    );
    final a = model.stundeById('a')!;
    final b = model.stundeById('b')!;
    final c = model.stundeById('c')!;
    expect(model.canCouple([a, b]), isFalse,
        reason: 'a and b share teacher l1');
    expect(() => model.couple([a, b]), throwsArgumentError);
    expect(model.canCouple([a, c]), isTrue,
        reason: 'distinct teachers l1 / l2');
    // A 3-way couple is rejected if any pair shares a teacher.
    expect(model.canCouple([a, b, c]), isFalse,
        reason: 'a and b still share l1');
  });

  test('availableDropOpsAt withholds every op on a target holding a coupled '
      'stunde (no als-2. → no multi-teacher coupled slot)', () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k2', name: '3b', color: 0),
        Klasse(id: 'k3', name: '3c', color: 0),
      ],
      stunden: [
        Stunde(id: 'c1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1', couplingGroupId: 'cg'),
        Stunde(id: 'c2', klasseId: 'k2', day: 1, slot: 1, teacherId: 'l2', couplingGroupId: 'cg'),
        Stunde(id: 'x', klasseId: 'k3', day: 1, slot: 2, teacherId: 'l3'),
      ],
    );
    final session = DragSession(
      stunde: model.stundeById('x')!,
      sourceAnchor: const KlasseAnchor('k3'),
      copyMode: false,
      partners: [model.stundeById('x')!],
      dragDataId: 'x',
    );
    final target = CellKey('k1', 1, 1); // holds coupled c1
    final ops = availableDropOpsAt(
      model: model,
      session: session,
      target: target,
      state: model.cellAt(target).value,
    );
    expect(ops, isEmpty,
        reason: 'replace/swap/als-2. all withheld on a coupled target');
  });

  test('availableDropOpsAt still offers als-2. on a non-coupled occupied '
      'klasse target', () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
        Klasse(id: 'k3', name: '3c', color: 0),
      ],
      stunden: [
        Stunde(id: 'occ', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'),
        Stunde(id: 'x', klasseId: 'k3', day: 1, slot: 2, teacherId: 'l3'),
      ],
    );
    final session = DragSession(
      stunde: model.stundeById('x')!,
      sourceAnchor: const KlasseAnchor('k3'),
      copyMode: false,
      partners: [model.stundeById('x')!],
      dragDataId: 'x',
    );
    final target = CellKey('k1', 1, 1);
    final ops = availableDropOpsAt(
      model: model,
      session: session,
      target: target,
      state: model.cellAt(target).value,
    );
    expect(ops.contains(DropOp.pair), isTrue,
        reason: 'non-coupled cell still accepts als-2.');
  });

  // ── revealedAnchorsForHover (P1: transient hidden-column reveal) ──────────

  group('revealedAnchorsForHover', () {
    Future<void> seedTwoCouple() => seedAndInit(
          klassen: [
            Klasse(id: 'k1', name: '3a', color: 0),
            Klasse(id: 'k2', name: '3b', color: 0),
          ],
          stunden: [
            Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1', couplingGroupId: 'cg1'),
            Stunde(id: 's2', klasseId: 'k2', day: 1, slot: 1, teacherId: 'l2', couplingGroupId: 'cg1'),
          ],
        );

    DragSession coupledSession({bool split = false}) => DragSession(
          stunde: model.stundeById('s1')!,
          sourceAnchor: const KlasseAnchor('k1'),
          copyMode: false,
          partners: [model.stundeById('s1')!, model.stundeById('s2')!],
          splitCoupled: split,
          dragDataId: 's1',
        );

    test('full coupled drag reveals the hidden partner klasse column',
        () async {
      await seedTwoCouple();
      final revealed = revealedAnchorsForHover(
        model: model,
        session: coupledSession(),
        hoveredTarget: CellKey('k1', 1, 3), // empty slot, no conflict
        visibleAnchors: const [KlasseAnchor('k1')], // k2 hidden
      );
      expect(revealed, equals(const [KlasseAnchor('k2')]));
    });

    test('reveals nothing when both partner klassen are already visible',
        () async {
      await seedTwoCouple();
      final revealed = revealedAnchorsForHover(
        model: model,
        session: coupledSession(),
        hoveredTarget: CellKey('k1', 1, 3),
        visibleAnchors: const [KlasseAnchor('k1'), KlasseAnchor('k2')],
      );
      expect(revealed, isEmpty);
    });

    test('split-coupled drag reveals nothing (only one member travels)',
        () async {
      await seedTwoCouple();
      final revealed = revealedAnchorsForHover(
        model: model,
        session: coupledSession(split: true),
        hoveredTarget: CellKey('k1', 1, 3),
        visibleAnchors: const [KlasseAnchor('k1')],
      );
      expect(revealed, isEmpty);
    });

    test('solo (non-coupled) drag reveals nothing', () async {
      await seedAndInit(
        klassen: [
          Klasse(id: 'k1', name: '3a', color: 0),
          Klasse(id: 'k2', name: '3b', color: 0),
        ],
        stunden: [
          Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'),
        ],
      );
      final session = DragSession(
        stunde: model.stundeById('s1')!,
        sourceAnchor: const KlasseAnchor('k1'),
        copyMode: false,
        partners: [model.stundeById('s1')!],
        dragDataId: 's1',
      );
      final revealed = revealedAnchorsForHover(
        model: model,
        session: session,
        hoveredTarget: CellKey('k1', 1, 3), // empty, non-conflicting
        visibleAnchors: const [KlasseAnchor('k1')],
      );
      expect(revealed, isEmpty);
    });

    test('paired blueprint reveals each hidden member klasse, alpha-sorted',
        () async {
      await seedAndInit(
        klassen: [
          Klasse(id: 'k1', name: '3a', color: 0),
          Klasse(id: 'k2', name: '3b', color: 0),
          Klasse(id: 'k3', name: '3c', color: 0),
        ],
      );
      final session = DragSession.preplanBlueprint(
        paired: true,
        dragDataId: 'bp-paired1',
        members: const [
          (teacherId: 'l1', fachId: null, raumId: null, klasseId: 'k3', attributeIds: <String>[]),
          (teacherId: 'l2', fachId: null, raumId: null, klasseId: 'k2', attributeIds: <String>[]),
        ],
      );
      // k1 visible (the hovered member's column, say), k2 + k3 hidden.
      final revealed = revealedAnchorsForHover(
        model: model,
        session: session,
        hoveredTarget: CellKey('k1', 1, 1),
        visibleAnchors: const [KlasseAnchor('k1')],
      );
      // Sorted by klasse name → 3b (k2) before 3c (k3).
      expect(revealed, equals(const [KlasseAnchor('k2'), KlasseAnchor('k3')]));
    });

    test('a referenced klasse that no longer exists is dropped', () async {
      await seedTwoCouple();
      // Couple referencing a klasse the model doesn't have would never form,
      // but a stale partner klasse must be filtered out rather than surfaced.
      final ghost = Stunde(
          id: 's9', klasseId: 'gone', day: 1, slot: 1, teacherId: 'l9', couplingGroupId: 'cg1');
      final session = DragSession(
        stunde: model.stundeById('s1')!,
        sourceAnchor: const KlasseAnchor('k1'),
        copyMode: false,
        partners: [model.stundeById('s1')!, ghost],
        dragDataId: 's1',
      );
      final revealed = revealedAnchorsForHover(
        model: model,
        session: session,
        hoveredTarget: CellKey('k1', 1, 3),
        visibleAnchors: const [KlasseAnchor('k1')],
      );
      expect(revealed, isEmpty, reason: 'klasse "gone" has no doc');
    });

    test('solo drag reveals a hidden class it would teacher-conflict with',
        () async {
      await seedAndInit(
        klassen: [
          Klasse(id: 'k1', name: '3a', color: 0),
          Klasse(id: 'k2', name: '3b', color: 0),
        ],
        lehrer: [
          Lehrer(id: 'l1', name: 'Müller', shortName: 'MU', color: 0, weeklyHours: 24),
        ],
        stunden: [
          // A solo stunde to drag (teacher l1)…
          Stunde(id: 'st-drag', klasseId: 'k1', day: 1, slot: 3, teacherId: 'l1'),
          // …and a settled stunde for the same teacher in the HIDDEN klasse k2
          // at the slot we hover, so the drop would cross-klasse-collide.
          Stunde(id: 'st-conf', klasseId: 'k2', day: 1, slot: 1, teacherId: 'l1'),
        ],
      );
      final session = DragSession(
        stunde: model.stundeById('st-drag')!,
        sourceAnchor: const KlasseAnchor('k1'),
        copyMode: false,
        partners: [model.stundeById('st-drag')!],
        dragDataId: 'st-drag',
      );
      final revealed = revealedAnchorsForHover(
        model: model,
        session: session,
        hoveredTarget: CellKey('k1', 1, 1), // l1 already booked in k2 here
        visibleAnchors: const [KlasseAnchor('k1')], // k2 hidden
      );
      expect(revealed, equals(const [KlasseAnchor('k2')]),
          reason: 'the hidden conflicting class is revealed');
    });
  });

  group('setStundenHighlighted', () {
    test('persists the flag on the doc and survives a reload from the DB', () async {
      await seedAndInit(
        klassen: [Klasse(id: 'k1', name: '3a', color: 0)],
        stunden: [Stunde(id: 's', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l')],
      );
      expect(model.stundeById('s')!.highlighted, isFalse);

      await model.setStundenHighlighted([model.stundeById('s')!], true);
      expect(model.stundeById('s')!.highlighted, isTrue);

      // Re-read the raw doc straight from the DB — the flag is on disk, so a
      // fresh model (other device) sees it too.
      final reloaded = TimetableDataModel(db: db, testChanges: changesCtrl.stream);
      addTearDown(reloaded.dispose);
      await reloaded.init();
      expect(reloaded.stundeById('s')!.highlighted, isTrue,
          reason: 'the highlight replicates via the persisted doc');
    });

    test('toggling off clears the flag', () async {
      await seedAndInit(
        klassen: [Klasse(id: 'k1', name: '3a', color: 0)],
        stunden: [
          Stunde(id: 's', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l', highlighted: true),
        ],
      );
      expect(model.stundeById('s')!.highlighted, isTrue);

      await model.setStundenHighlighted([model.stundeById('s')!], false);
      expect(model.stundeById('s')!.highlighted, isFalse);
    });

    test('applies to every passed doc (multi-teacher / collapsed-pair scope)', () async {
      await seedAndInit(
        klassen: [Klasse(id: 'k1', name: '3a', color: 0)],
        stunden: [
          Stunde(id: 'a', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lA'),
          Stunde(id: 'b', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lB'),
        ],
      );

      await model.setStundenHighlighted(
        [model.stundeById('a')!, model.stundeById('b')!],
        true,
      );
      expect(model.stundeById('a')!.highlighted, isTrue);
      expect(model.stundeById('b')!.highlighted, isTrue);
    });

    test('a no-op toggle writes nothing (no undo entry recorded)', () async {
      await seedAndInit(
        klassen: [Klasse(id: 'k1', name: '3a', color: 0)],
        stunden: [Stunde(id: 's', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l')],
      );

      // Already false → setting false again must be a pure no-op.
      final result = await model.setStundenHighlighted([model.stundeById('s')!], false);
      expect(result, isEmpty);
      expect(model.canUndo.value, isFalse,
          reason: 'a skipped write must not create an undo step');
    });
  });

  group('coupled run (consecutive coupled slots collapse)', () {
    // Two coupling groups in consecutive slots, symmetric across 3a + 3b:
    //   slot1: a1(3a,MU) ↔ b1(3b,SC)   group g1
    //   slot2: a2(3a,MU) ↔ b2(3b,SC)   group g2
    // Each column (3a: MU,MU / 3b: SC,SC) should collapse to a double-height run.
    List<Klasse> klassen() => [
          Klasse(id: 'k1', name: '3a', color: 0),
          Klasse(id: 'k2', name: '3b', color: 0),
          Klasse(id: 'k3', name: '3c', color: 0),
        ];
    Stunde st(String id, String k, int slot, String t, String cg) => Stunde(
          id: id, klasseId: k, day: 1, slot: slot, teacherId: t, couplingGroupId: cg);
    List<Stunde> symmetricRun() => [
          st('a1', 'k1', 1, 'MU', 'g1'),
          st('b1', 'k2', 1, 'SC', 'g1'),
          st('a2', 'k1', 2, 'MU', 'g2'),
          st('b2', 'k2', 2, 'SC', 'g2'),
        ];

    test('runAt collapses both coupled columns symmetrically', () async {
      await seedAndInit(
        klassen: klassen(),
        stunden: symmetricRun(),
        settings: ProjectSettings(schoolYear: '2026/27'),
      );
      expect(model.runAt('k1', 1, 1)?.slots, [1, 2]);
      expect(model.runAt('k2', 1, 1)?.slots, [1, 2]);
    });

    test('runAt does NOT collapse when partner-klasse sets differ', () async {
      // slot2 couples 3a with 3c instead of 3b → asymmetric, no collapse.
      await seedAndInit(
        klassen: klassen(),
        stunden: [
          st('a1', 'k1', 1, 'MU', 'g1'),
          st('b1', 'k2', 1, 'SC', 'g1'),
          st('a2', 'k1', 2, 'MU', 'g2'),
          st('c2', 'k3', 2, 'SC', 'g2'),
        ],
        settings: ProjectSettings(schoolYear: '2026/27'),
      );
      expect(model.runAt('k1', 1, 1), isNull,
          reason: 'partner of slot1 is 3b, of slot2 is 3c — not symmetric');
    });

    test('runAt does NOT collapse a coupled slot with an uncoupled one', () async {
      await seedAndInit(
        klassen: klassen(),
        stunden: [
          st('a1', 'k1', 1, 'MU', 'g1'),
          st('b1', 'k2', 1, 'SC', 'g1'),
          Stunde(id: 'a2', klasseId: 'k1', day: 1, slot: 2, teacherId: 'MU'),
        ],
        settings: ProjectSettings(schoolYear: '2026/27'),
      );
      expect(model.runAt('k1', 1, 1), isNull);
    });

    test('moveCoupledMembers shifts all 4 members, both groups preserved', () async {
      await seedAndInit(
        klassen: klassen(),
        stunden: symmetricRun(),
        settings: ProjectSettings(schoolYear: '2026/27'),
      );
      final members = [
        for (final id in ['a1', 'b1', 'a2', 'b2']) model.stundeById(id)!,
      ];
      await model.moveCoupledMembers(members, dDay: 0, dSlot: 2);
      expect(model.stundeById('a1')!.slot, 3);
      expect(model.stundeById('b1')!.slot, 3);
      expect(model.stundeById('a2')!.slot, 4);
      expect(model.stundeById('b2')!.slot, 4);
      // Klassen + coupling groups untouched → the run survives the move.
      expect(model.stundeById('a1')!.couplingGroupId, 'g1');
      expect(model.stundeById('b2')!.couplingGroupId, 'g2');
      expect(model.stundeById('a1')!.klasseId, 'k1');
      expect(model.runAt('k1', 1, 3)?.slots, [3, 4]);
    });

    test('copyCoupledMembers duplicates into two fresh groups', () async {
      await seedAndInit(
        klassen: klassen(),
        stunden: symmetricRun(),
        settings: ProjectSettings(schoolYear: '2026/27'),
      );
      final members = [
        for (final id in ['a1', 'b1', 'a2', 'b2']) model.stundeById(id)!,
      ];
      final copies = await model.copyCoupledMembers(members, dDay: 0, dSlot: 2);
      expect(copies, hasLength(4));
      final newGroups = copies.map((s) => s.couplingGroupId).toSet();
      expect(newGroups, hasLength(2), reason: 'two original groups → two new');
      expect(newGroups.contains('g1'), isFalse);
      expect(newGroups.contains('g2'), isFalse);
      // Originals untouched.
      expect(model.stundeById('a1')!.slot, 1);
    });

    test('coupledPartnerKlasseNames names the partner class', () async {
      await seedAndInit(
        klassen: klassen(),
        stunden: symmetricRun(),
        settings: ProjectSettings(schoolYear: '2026/27'),
      );
      expect(model.coupledPartnerKlasseNames('g1', excludeKlasseId: 'k1'), ['3b']);
      expect(model.coupledPartnerKlasseNames('g1', excludeKlasseId: 'k2'), ['3a']);
    });

    test('uncoupleAll dissolves every group of a coupled run in one write',
        () async {
      await seedAndInit(
        klassen: klassen(),
        stunden: symmetricRun(),
        settings: ProjectSettings(schoolYear: '2026/27'),
      );
      // Pass one representative per slot (a1 in g1, a2 in g2) — uncoupleAll
      // resolves the full membership of each group from the index.
      await model.uncoupleAll([model.stundeById('a1')!, model.stundeById('a2')!]);
      for (final id in ['a1', 'b1', 'a2', 'b2']) {
        expect(model.stundeById(id)!.couplingGroupId, isNull, reason: id);
      }
      // One atomic write ⇒ a single undo entry dissolves the whole run.
      expect(model.canUndo.value, isTrue);
      await model.undo();
      for (final id in ['a1', 'b1', 'a2', 'b2']) {
        expect(model.stundeById(id)!.couplingGroupId, isNotNull, reason: '$id restored');
      }
    });
  });
}
