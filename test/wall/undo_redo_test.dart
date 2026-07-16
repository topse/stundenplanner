import 'dart:async';

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/db/stundenplanner_migration.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/wall/cell_key.dart';
import 'package:stundenplanner/wall/timetable_data_model.dart';

/// Model-level coverage for wall undo/redo ([WallHistory] + the replay path in
/// [TimetableDataModel]). The widget wiring (buttons, Ctrl+Z) is left to the
/// widget-test plan; here we prove the journal semantics on the real
/// optimistic write path against a [LocalDartCouchServer].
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
        'sp_undo_test_${DateTime.now().microsecondsSinceEpoch}',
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

  Future<void> seedAndInit({required List<Stunde> stunden}) async {
    await db.put(Klasse(id: 'k1', name: '3a', color: 0xFF0000));
    await db.put(Klasse(id: 'k2', name: '3b', color: 0x00FF00));
    for (final s in stunden) {
      await db.put(s);
    }
    model = TimetableDataModel(db: db, testChanges: changesCtrl.stream);
    await model.init();
  }

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  ChangeEntry stundeChange(
    Stunde stunde, {
    required String seq,
    required String rev,
  }) {
    final withRev = stunde.copyWith(rev: rev);
    return ChangeEntry(
      id: stunde.id!,
      seq: seq,
      changes: [RevisionListEntry(rev: rev)],
      doc: withRev,
    );
  }

  test('canUndo/canRedo start false', () async {
    await seedAndInit(stunden: []);
    expect(model.canUndo.value, isFalse);
    expect(model.canRedo.value, isFalse);
  });

  test('undo/redo a move', () async {
    await seedAndInit(
      stunden: [Stunde(id: 's', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l')],
    );

    await model.move(model.stundeById('s')!, toKlasseId: 'k1', toDay: 1, toSlot: 2);
    await flush();
    expect(model.stundeById('s')!.slot, 2);
    expect(model.canUndo.value, isTrue);

    await model.undo();
    await flush();
    expect(model.stundeById('s')!.slot, 1, reason: 'undo restores slot');
    expect(model.canRedo.value, isTrue);

    await model.redo();
    await flush();
    expect(model.stundeById('s')!.slot, 2, reason: 'redo re-applies move');
  });

  test('undo a create deletes it; redo re-creates it under the same id', () async {
    await seedAndInit(stunden: []);

    final created = await model.assign(
      klasseId: 'k1',
      day: 2,
      slot: 3,
      teacherId: 'lX',
    );
    await flush();
    final id = created.id!;
    expect(model.stundeById(id), isNotNull);

    await model.undo();
    await flush();
    expect(model.stundeById(id), isNull, reason: 'undo of create deletes');

    await model.redo();
    await flush();
    final back = model.stundeById(id);
    expect(back, isNotNull, reason: 'redo re-creates under the same id');
    expect(back!.day, 2);
    expect(back.slot, 3);
    expect(back.teacherId, 'lX');
  });

  test('undo a delete re-creates it; redo deletes again (cycle survives)', () async {
    await seedAndInit(
      stunden: [Stunde(id: 's', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l')],
    );

    await model.deleteStunde(model.stundeById('s')!);
    await flush();
    expect(model.stundeById('s'), isNull);

    await model.undo();
    await flush();
    expect(model.stundeById('s'), isNotNull, reason: 'undo re-creates the doc');

    // Re-delete via redo, then undo again — exercises the re-created doc's
    // fresh rev and the no-rev recreate against a second tombstone.
    await model.redo();
    await flush();
    expect(model.stundeById('s'), isNull, reason: 'redo deletes again');

    await model.undo();
    await flush();
    expect(model.stundeById('s'), isNotNull, reason: 'second undo re-creates');
  });

  test('undo a replace restores the occupant and the source', () async {
    await seedAndInit(
      stunden: [
        Stunde(id: 'd', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lD'),
        Stunde(id: 's', klasseId: 'k1', day: 1, slot: 2, teacherId: 'lS'),
      ],
    );
    final target = CellKey('k1', 1, 1);

    // Mirrors _DropStripes._replace: delete occupant, move source — one entry.
    await model.withSuppressedSanityChecks(() async {
      await model.deleteStunde(model.stundeById('d')!);
      await model.moveStundeToCell(model.stundeById('s')!, target);
    });
    await flush();
    expect(model.stundeById('d'), isNull);
    expect(model.stundeById('s')!.slot, 1);

    await model.undo();
    await flush();
    expect(model.stundeById('d'), isNotNull, reason: 'occupant restored');
    expect(model.stundeById('d')!.slot, 1);
    expect(model.stundeById('s')!.slot, 2, reason: 'source moved back');
  });

  test('a coupled gesture is one undo step (both partners move and revert)', () async {
    await seedAndInit(
      stunden: [
        Stunde(id: 'a', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lA', couplingGroupId: 'g'),
        Stunde(id: 'b', klasseId: 'k2', day: 1, slot: 1, teacherId: 'lB', couplingGroupId: 'g'),
      ],
    );

    // Move the couple to slot 2 (move() fans out to both members in one batch).
    await model.move(model.stundeById('a')!, toKlasseId: 'k1', toDay: 1, toSlot: 2);
    await flush();
    expect(model.stundeById('a')!.slot, 2);
    expect(model.stundeById('b')!.slot, 2);

    await model.undo();
    await flush();
    expect(model.stundeById('a')!.slot, 1, reason: 'both partners revert in one undo');
    expect(model.stundeById('b')!.slot, 1);
  });

  test('undo/redo a highlight toggle', () async {
    await seedAndInit(
      stunden: [Stunde(id: 's', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l')],
    );

    await model.setStundenHighlighted([model.stundeById('s')!], true);
    await flush();
    expect(model.stundeById('s')!.highlighted, isTrue);
    expect(model.canUndo.value, isTrue);

    await model.undo();
    await flush();
    expect(model.stundeById('s')!.highlighted, isFalse,
        reason: 'undo clears the highlight');
    expect(model.canRedo.value, isTrue);

    await model.redo();
    await flush();
    expect(model.stundeById('s')!.highlighted, isTrue,
        reason: 'redo re-applies the highlight');
  });

  test('a multi-doc highlight toggle is one undo step', () async {
    await seedAndInit(
      stunden: [
        Stunde(id: 'a', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lA'),
        Stunde(id: 'b', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lB'),
      ],
    );

    await model.setStundenHighlighted(
      [model.stundeById('a')!, model.stundeById('b')!],
      true,
    );
    await flush();
    expect(model.stundeById('a')!.highlighted, isTrue);
    expect(model.stundeById('b')!.highlighted, isTrue);

    await model.undo();
    await flush();
    expect(model.stundeById('a')!.highlighted, isFalse,
        reason: 'both docs revert in one undo');
    expect(model.stundeById('b')!.highlighted, isFalse);
    expect(model.canUndo.value, isFalse, reason: 'only one undo step');
  });

  test('a remote change to a doc in history clears undo/redo', () async {
    await seedAndInit(
      stunden: [Stunde(id: 's', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l')],
    );

    await model.move(model.stundeById('s')!, toKlasseId: 'k1', toDay: 1, toSlot: 2);
    await flush();
    expect(model.canUndo.value, isTrue);

    // A replicated edit to 's' (rev the model never enrolled → classified
    // remote) makes the history ambiguous and must drop it.
    changesCtrl.add(
      stundeChange(
        Stunde(id: 's', klasseId: 'k1', day: 1, slot: 4, teacherId: 'l'),
        seq: 'remote-1',
        rev: '99-deadbeef',
      ),
    );
    await flush();

    expect(model.canUndo.value, isFalse, reason: 'history cleared on remote edit');
    expect(model.canRedo.value, isFalse);
  });
}
