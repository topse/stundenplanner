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
import 'package:stundenplanner/wall/timetable_data_model.dart';

/// §10b — model-level undo/redo coverage still to add (UR8–UR17). Same shape
/// as `undo_redo_test.dart`: drive the real optimistic write path against a
/// [LocalDartCouchServer] and assert journal semantics. SanityChecker stays
/// off here so tests can seed minimal docs.
void main() {
  late Directory dir;
  late LocalDartCouchServer server;
  late DartCouchDb db;
  late StreamController<ChangeEntry> changesCtrl;
  late TimetableDataModel model;

  setUpAll(() async {
    DartCouchDb.ensureInitialized();
    initializeMappers();
    SanityChecker.enabled = false;
  });

  setUp(() async {
    dir = Directory(
      p.join(
        Directory.systemTemp.path,
        'sp_undo2_test_${DateTime.now().microsecondsSinceEpoch}',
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
    List<Klasse> klassen = const [],
    List<Stunde> stunden = const [],
    List<AttributeCategory> attributeCategories = const [],
    List<Attribute> attributes = const [],
  }) async {
    final ks = klassen.isEmpty
        ? [
            Klasse(id: 'k1', name: '3a', color: 0xFF0000),
            Klasse(id: 'k2', name: '3b', color: 0x00FF00),
            Klasse(id: 'k3', name: '3c', color: 0x0000FF),
          ]
        : klassen;
    for (final k in ks) {
      await db.put(k);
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
    model = TimetableDataModel(db: db, testChanges: changesCtrl.stream);
    await model.init();
  }

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  ChangeEntry stundeChange(Stunde s, {required String seq, required String rev}) =>
      ChangeEntry(
        id: s.id!,
        seq: seq,
        changes: [RevisionListEntry(rev: rev)],
        doc: s.copyWith(rev: rev),
      );

  // ── UR8: multi-teacher group drag is one undo step ───────────────────────
  test('UR8 group move (both partners) is one undo step', () async {
    await seedAndInit(stunden: [
      Stunde(id: 'a', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lA'),
      Stunde(id: 'b', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lB'),
    ]);
    // Mirrors acceptDrop's isGroup branch: move every partner inside one
    // suppressed-sanity bracket → a single undo entry.
    await model.withSuppressedSanityChecks(() => Future.wait([
          model.move(model.stundeById('a')!, toKlasseId: 'k1', toDay: 1, toSlot: 3),
          model.move(model.stundeById('b')!, toKlasseId: 'k1', toDay: 1, toSlot: 3),
        ]));
    await flush();
    expect(model.stundeById('a')!.slot, 3);
    expect(model.stundeById('b')!.slot, 3);

    await model.undo();
    await flush();
    expect(model.stundeById('a')!.slot, 1, reason: 'both revert in one undo');
    expect(model.stundeById('b')!.slot, 1);
    expect(model.canUndo.value, isFalse, reason: 'exactly one entry');
  });

  // ── UR9: collapsed-pair replace is one undo step across both slots ───────
  test('UR9 collapsed-pair replace is one undo step across both slots', () async {
    await seedAndInit(
      klassen: [Klasse(id: 'klasse-aa', name: '3a', color: 0)],
      stunden: [
        // Collapsed pair (same teacher) at slots 1+2.
        Stunde(id: 'stunde-p1', klasseId: 'klasse-aa', day: 1, slot: 1, teacherId: 'lP'),
        Stunde(id: 'stunde-p2', klasseId: 'klasse-aa', day: 1, slot: 2, teacherId: 'lP'),
        // Occupants at the destination slots 3+4.
        Stunde(id: 'stunde-o3', klasseId: 'klasse-aa', day: 1, slot: 3, teacherId: 'lO'),
        Stunde(id: 'stunde-o4', klasseId: 'klasse-aa', day: 1, slot: 4, teacherId: 'lO'),
      ],
    );
    final session = DragSession(
      stunde: model.stundeById('stunde-p1')!,
      sourceAnchor: const KlasseAnchor('klasse-aa'),
      copyMode: false,
      partners: [model.stundeById('stunde-p1')!, model.stundeById('stunde-p2')!],
      sourceSlotCount: 2,
      dragDataId: 'stunde-p1',
    );
    // Mirrors _CollapsedPairDropHandler.replace: delete occupants + shift the
    // pair, all in one bracket.
    await model.withSuppressedSanityChecks(() async {
      await model.deleteStunde(model.stundeById('stunde-o3')!);
      await model.deleteStunde(model.stundeById('stunde-o4')!);
      await movePartnersBy(model, session, CellKey('klasse-aa', 1, 3));
    });
    await flush();
    expect(model.stundeById('stunde-o3'), isNull);
    expect(model.stundeById('stunde-o4'), isNull);
    expect(model.stundeById('stunde-p1')!.slot, 3);
    expect(model.stundeById('stunde-p2')!.slot, 4);

    await model.undo();
    await flush();
    expect(model.stundeById('stunde-o3'), isNotNull, reason: 'occupants restored');
    expect(model.stundeById('stunde-o4'), isNotNull);
    expect(model.stundeById('stunde-p1')!.slot, 1, reason: 'pair restored');
    expect(model.stundeById('stunde-p2')!.slot, 2);
    expect(model.canUndo.value, isFalse, reason: 'exactly one entry');
  });

  // ── UR10: attribute edit undo restores prior attributeIds ────────────────
  test('UR10 attribute edit → undo restores prior attributeIds', () async {
    await seedAndInit(
      attributeCategories: [AttributeCategory(id: 'cat1', name: 'HJ', order: 0)],
      attributes: [Attribute(id: 'attr1', categoryId: 'cat1', name: 'A1', factor: 1, order: 0)],
      stunden: [Stunde(id: 's', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l')],
    );
    await model.setStundenAttributes([model.stundeById('s')!], ['attr1']);
    await flush();
    expect(model.stundeById('s')!.attributeIds, ['attr1']);

    await model.undo();
    await flush();
    expect(model.stundeById('s')!.attributeIds, isEmpty, reason: 'prior set restored');

    await model.redo();
    await flush();
    expect(model.stundeById('s')!.attributeIds, ['attr1']);
  });

  // ── UR11: couple / uncouple undo restores couplingGroupId on every member ─
  test('UR11 couple → undo uncouples; uncouple → undo re-couples', () async {
    await seedAndInit(stunden: [
      Stunde(id: 'a', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lA'),
      Stunde(id: 'b', klasseId: 'k2', day: 1, slot: 1, teacherId: 'lB'),
    ]);
    await model.couple([model.stundeById('a')!, model.stundeById('b')!]);
    await flush();
    final groupId = model.stundeById('a')!.couplingGroupId;
    expect(groupId, isNotNull);
    expect(model.stundeById('b')!.couplingGroupId, groupId);

    await model.undo();
    await flush();
    expect(model.stundeById('a')!.couplingGroupId, isNull, reason: 'undo couple');
    expect(model.stundeById('b')!.couplingGroupId, isNull);

    await model.redo();
    await flush();
    expect(model.stundeById('a')!.couplingGroupId, groupId, reason: 'redo re-couples');

    // Now uncouple and undo that.
    await model.uncouple(model.stundeById('a')!);
    await flush();
    expect(model.stundeById('a')!.couplingGroupId, isNull);

    await model.undo();
    await flush();
    expect(model.stundeById('a')!.couplingGroupId, groupId,
        reason: 'undo of uncouple restores the group on every member');
    expect(model.stundeById('b')!.couplingGroupId, groupId);
  });

  // ── UR12: recordUndoable groups assign-then-pin-room into one entry ───────
  test('UR12 assign-then-pin-room (recordUndoable) is one undo entry', () async {
    await seedAndInit();
    final created = await model.recordUndoable('Stunde anlegen', () async {
      final s = await model.assign(klasseId: 'k1', day: 1, slot: 1, teacherId: 'l');
      await model.changeRaum(s, 'r1');
      return s;
    });
    await flush();
    final id = created.id!;
    expect(model.stundeById(id)!.raumId, 'r1');
    expect(model.canUndo.value, isTrue);

    await model.undo();
    await flush();
    expect(model.stundeById(id), isNull, reason: 'create+pin reverted together');
    expect(model.canUndo.value, isFalse, reason: 'exactly one entry, not two');
  });

  // ── UR13: a fresh edit forks the timeline (clears redo) ──────────────────
  test('UR13 a fresh edit after undo clears the redo stack', () async {
    await seedAndInit(
      stunden: [Stunde(id: 's', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l')],
    );
    await model.move(model.stundeById('s')!, toKlasseId: 'k1', toDay: 1, toSlot: 2);
    await flush();
    await model.undo();
    await flush();
    expect(model.canRedo.value, isTrue, reason: 'redo available after undo');

    // A new write forks the timeline.
    await model.move(model.stundeById('s')!, toKlasseId: 'k1', toDay: 1, toSlot: 3);
    await flush();
    expect(model.canRedo.value, isFalse, reason: 'fresh edit clears redo');
    expect(model.canUndo.value, isTrue);
  });

  // ── UR14: history is bounded (oldest entries fall off) ───────────────────
  test('UR14 history is capped at maxEntries (oldest dropped)', () async {
    await seedAndInit();
    // WallHistory.maxEntries defaults to 50. Make 51 create gestures.
    final ids = <String>[];
    for (var i = 1; i <= 51; i++) {
      final s = await model.assign(klasseId: 'k1', day: 1, slot: i, teacherId: 'l');
      await flush();
      ids.add(s.id!);
    }
    // Undo as far as the stack allows.
    var undos = 0;
    while (model.canUndo.value) {
      await model.undo();
      await flush();
      undos++;
    }
    expect(undos, 50, reason: 'only the most recent 50 gestures are retained');
    // The first-created stunde's entry fell off, so it survives the undos.
    expect(model.stundeById(ids.first), isNotNull,
        reason: 'oldest gesture was dropped from the stack');
  });

  // ── UR15: recording suspended during boot heal ───────────────────────────
  test('UR15 boot heal (repair invalid coupling) leaves canUndo false', () async {
    // Legacy bad data: same couplingGroupId but DIFFERENT slots → init's
    // _repairInvalidCouplingGroups uncouples them, with recording suspended.
    await seedAndInit(stunden: [
      Stunde(id: 'a', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lA', couplingGroupId: 'bad'),
      Stunde(id: 'b', klasseId: 'k2', day: 1, slot: 2, teacherId: 'lB', couplingGroupId: 'bad'),
    ]);
    // The repair ran (they're uncoupled) ...
    expect(model.stundeById('a')!.couplingGroupId, isNull);
    expect(model.stundeById('b')!.couplingGroupId, isNull);
    // ... but it was NOT recorded as an undoable gesture.
    expect(model.canUndo.value, isFalse, reason: 'heal writes are not journaled');
  });

  // ── UR16: a write that throws clears history (fail-safe reload) ───────────
  test('UR16 a failed write triggers fail-safe reload that clears history',
      () async {
    await seedAndInit(
      stunden: [Stunde(id: 's', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l')],
    );
    await model.move(model.stundeById('s')!, toKlasseId: 'k1', toDay: 1, toSlot: 2);
    await flush();
    expect(model.canUndo.value, isTrue);

    // Bump the doc's rev on disk behind the model's back (testChanges never
    // emits, so the model keeps its stale rev). The next optimistic write then
    // 409s, which routes through `_failSafeReload`.
    await db.put(model.stundeById('s')!.copyWith(slot: 9));

    await expectLater(
      model.move(model.stundeById('s')!, toKlasseId: 'k1', toDay: 1, toSlot: 5),
      throwsA(isA<Object>()),
      reason: 'stale-rev write rejected',
    );
    await flush();
    expect(model.canUndo.value, isFalse, reason: 'fail-safe reload cleared history');
    expect(model.stundeById('s')!.slot, 9, reason: 'reloaded from disk');
  });

  // ── UR17: a local echo is NOT a remote change (history kept) ─────────────
  test('UR17 our own write echo does not clear history', () async {
    await seedAndInit(
      stunden: [Stunde(id: 's', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l')],
    );
    await model.move(model.stundeById('s')!, toKlasseId: 'k1', toDay: 1, toSlot: 2);
    await flush();
    expect(model.canUndo.value, isTrue);

    // Replay the change-feed echo of OUR write (the enrolled canonical rev) →
    // classified local → history must survive.
    final moved = model.stundeById('s')!;
    changesCtrl.add(stundeChange(moved, seq: 'echo-1', rev: moved.rev!));
    await flush();
    expect(model.canUndo.value, isTrue, reason: 'local echo keeps history');
  });
}
