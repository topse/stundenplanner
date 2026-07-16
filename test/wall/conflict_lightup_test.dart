import 'dart:async';

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/db/stundenplanner_migration.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/wall/cell_key.dart';
import 'package:stundenplanner/wall/column_anchor.dart';
import 'package:stundenplanner/wall/drag_session.dart';
import 'package:stundenplanner/wall/drag_validation.dart';
import 'package:stundenplanner/wall/timetable_data_model.dart';

/// Exhaustive verification of the **conflict lightup** engine
/// ([predictDropConflict] / [cellConflictUnderOps]) — "the lighting up should
/// show every conflict that may happen after dropping whatever is at hand".
///
/// The structural invariant being pinned (see THEMENSPEICHER §#22): a drop
/// overwrites exactly the field matching the target column kind and carries the
/// other two over, so on an **empty** target cell:
///   * Klasse target → teacher AND room can conflict (both carry over)
///   * Lehrer target → only room can conflict (teacher = the column = free)
///   * Raum   target → only teacher can conflict (room = the column = free)
/// On **occupied** targets the op (move/replace/swap) decides what's removed.
/// Conflicts are **cross-class only**.
void main() {
  late Directory dir;
  late LocalDartCouchServer server;
  late DartCouchDb db;
  late StreamController<ChangeEntry> changesCtrl;
  late TimetableDataModel model;

  setUpAll(() async {
    DartCouchDb.ensureInitialized();
    initializeMappers();
    // Fixtures intentionally seed pre-existing cross-class collisions to test
    // the predictor against them; the DB-level checker has its own tests.
    SanityChecker.enabled = false;
  });

  setUp(() async {
    dir = Directory(p.join(Directory.systemTemp.path,
        'sp_lightup_${DateTime.now().microsecondsSinceEpoch}'));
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

  // ── Fixture helpers ────────────────────────────────────────────────────────

  /// Five classes (k1..k5), two rooms (r1, r2). Classes carry no Klassenraum
  /// by default so every stunde's effective room is its explicit [raumId]
  /// (predictable); the inheritance path is covered by its own test.
  Future<void> seed(List<Stunde> stunden,
      {List<Klasse>? klassen}) async {
    for (final k in klassen ??
        [for (final n in [1, 2, 3, 4, 5]) Klasse(id: 'k$n', name: 'K$n', color: 0)]) {
      await db.put(k);
    }
    await db.put(Raum(id: 'r1', name: 'R1'));
    await db.put(Raum(id: 'r2', name: 'R2'));
    for (final s in stunden) {
      await db.put(s);
    }
    model = TimetableDataModel(db: db, testChanges: changesCtrl.stream);
    await model.init();
  }

  Stunde st(String id, String k, int slot, String teacher,
          {String? raum, int day = 1, String? cg}) =>
      Stunde(
          id: id,
          klasseId: k,
          day: day,
          slot: slot,
          teacherId: teacher,
          raumId: raum,
          couplingGroupId: cg);

  DragSession solo(Stunde s, {ColumnAnchor? source}) => DragSession(
        stunde: s,
        sourceAnchor: source ?? KlasseAnchor(s.klasseId),
        copyMode: false,
        partners: [s],
      );

  ({bool teacher, bool room}) predict(
    DragSession session,
    CellKey target, {
    DropOp op = DropOp.move,
    int? restrictArrivalsToSlot,
  }) =>
      predictDropConflict(
        model: model,
        session: session,
        target: target,
        op: op,
        restrictArrivalsToSlot: restrictArrivalsToSlot,
      );

  // ═══════════════════════════════════════════════════════════════════════════
  // A. Klassen mode — both teacher and room carry over
  // ═══════════════════════════════════════════════════════════════════════════
  group('Klassen mode (KlasseAnchor target)', () {
    test('A1 teacher conflict on empty cell → (teacher, ¬room)', () async {
      await seed([
        st('src', 'k3', 1, 'tA', raum: 'r1'),
        st('x', 'k2', 2, 'tA', raum: 'r2'), // tA busy in k2 @slot2
      ]);
      final r = predict(solo(model.stundeById('src')!), CellKey('k1', 1, 2));
      expect(r, (teacher: true, room: false));
    });

    test('A2 room conflict on empty cell → (¬teacher, room)', () async {
      await seed([
        st('src', 'k3', 1, 'tA', raum: 'r1'),
        st('y', 'k2', 2, 'tB', raum: 'r1'), // r1 busy in k2 @slot2
      ]);
      final r = predict(solo(model.stundeById('src')!), CellKey('k1', 1, 2));
      expect(r, (teacher: false, room: true));
    });

    test('A3 both axes conflict → (teacher, room)', () async {
      await seed([
        st('src', 'k3', 1, 'tA', raum: 'r1'),
        st('x', 'k2', 2, 'tA', raum: 'r1'),
      ]);
      final r = predict(solo(model.stundeById('src')!), CellKey('k1', 1, 2));
      expect(r, (teacher: true, room: true));
    });

    test('A4 clean target → (¬teacher, ¬room)', () async {
      await seed([st('src', 'k3', 1, 'tA', raum: 'r1')]);
      final r = predict(solo(model.stundeById('src')!), CellKey('k1', 1, 2));
      expect(r, (teacher: false, room: false));
    });

    test('A5 inherited room (no explicit raumId) uses TARGET Klassenraum',
        () async {
      // k1 inherits R1; k2 already uses R1 at slot2 → dropping a roomless
      // stunde into k1@slot2 inherits R1 and collides cross-class.
      await seed([
        st('src', 'k3', 1, 'tA'), // no explicit room
        st('y', 'k2', 2, 'tB', raum: 'r1'),
      ], klassen: [
        Klasse(id: 'k1', name: 'K1', color: 0, klassenRaumId: 'r1'),
        Klasse(id: 'k2', name: 'K2', color: 0),
        Klasse(id: 'k3', name: 'K3', color: 0),
      ]);
      final r = predict(solo(model.stundeById('src')!), CellKey('k1', 1, 2));
      expect(r.room, isTrue, reason: 'inherited R1 collides with k2');
    });
  });

  // ═══════════════════════════════════════════════════════════════════════════
  // B. Lehrer mode — teacher IS the column (only room can conflict on empties)
  // ═══════════════════════════════════════════════════════════════════════════
  group('Lehrer mode (LehrerAnchor target)', () {
    test('B1 room conflict lights up on an empty teacher cell', () async {
      await seed([
        st('src', 'k1', 1, 'tA', raum: 'r1'),
        st('y', 'k2', 3, 'tC', raum: 'r1'), // r1 busy @slot3
      ]);
      // tB is free at slot3 → empty Lehrer cell.
      final r = predict(solo(model.stundeById('src')!),
          CellKey.lehrer('tB', 1, 3));
      expect(r, (teacher: false, room: true));
    });

    test('B2 teacher CANNOT conflict on an empty teacher cell, even though the '
        'dragged teacher is busy at that slot (Klasse target WOULD conflict)',
        () async {
      await seed([
        st('src', 'k1', 1, 'tA', raum: 'r1'),
        st('w', 'k2', 3, 'tA', raum: 'r2'), // tA busy @slot3 (in k2)
      ]);
      final src = solo(model.stundeById('src')!);
      // Lehrer target (free teacher tB): teacher overwritten to tB → no clash.
      expect(predict(src, CellKey.lehrer('tB', 1, 3)),
          (teacher: false, room: false));
      // Same source, same slot, KLASSE target: teacher carries over (tA) and
      // collides with w → proves the asymmetry is about the anchor, not data.
      expect(predict(src, CellKey('k3', 1, 3)).teacher, isTrue);
    });

    test('B3 occupied teacher cell: move conflicts, replace clears it', () async {
      await seed([
        st('src', 'k1', 1, 'tA', raum: 'r1'),
        st('occ', 'k2', 2, 'tB', raum: 'r2'), // tB teaches k2 @slot2
      ]);
      final src = solo(model.stundeById('src')!);
      final target = CellKey.lehrer('tB', 1, 2);
      // move: occ stays → after drop k1 & k2 both have tB @slot2 → conflict.
      expect(predict(src, target, op: DropOp.move).teacher, isTrue);
      // replace: occ removed → only k1 has tB → clean.
      expect(predict(src, target, op: DropOp.replace).teacher, isFalse);
    });
  });

  // ═══════════════════════════════════════════════════════════════════════════
  // C. Raum mode — room IS the column (only teacher can conflict on empties)
  // ═══════════════════════════════════════════════════════════════════════════
  group('Raum mode (RaumAnchor target)', () {
    test('C1 teacher conflict lights up on an empty room cell', () async {
      await seed([
        st('src', 'k1', 1, 'tA', raum: 'r2'),
        st('w', 'k2', 3, 'tA', raum: 'r2'), // tA busy @slot3
      ]);
      // r1 free at slot3 → empty Raum cell.
      final r = predict(solo(model.stundeById('src')!),
          CellKey.raum('r1', 1, 3));
      expect(r, (teacher: true, room: false));
    });

    test('C2 room CANNOT conflict on an empty room cell, even though the '
        'dragged room is busy at that slot (Klasse target WOULD conflict)',
        () async {
      await seed([
        st('src', 'k1', 1, 'tA', raum: 'r2'),
        st('y', 'k2', 3, 'tC', raum: 'r2'), // r2 busy @slot3
      ]);
      final src = solo(model.stundeById('src')!);
      // Raum target r1 (free): room overwritten to r1 → no clash.
      expect(predict(src, CellKey.raum('r1', 1, 3)),
          (teacher: false, room: false));
      // KLASSE target: room carries over (r2) and collides with y.
      expect(predict(src, CellKey('k3', 1, 3)).room, isTrue);
    });
  });

  // ═══════════════════════════════════════════════════════════════════════════
  // D. Cross-class only + self-source exclusion
  // ═══════════════════════════════════════════════════════════════════════════
  group('cross-class-only & self-source', () {
    test('D1 same-class room sharing is NOT a conflict; cross-class IS',
        () async {
      await seed([
        st('src', 'k3', 1, 'tC', raum: 'r1'),
        st('mate', 'k1', 2, 'tA', raum: 'r1'), // k1 already uses r1 @slot2
      ]);
      // Dropping into k1@slot2 shares r1 with a SAME-class occupant → quiet.
      expect(predict(solo(model.stundeById('src')!), CellKey('k1', 1, 2)).room,
          isFalse);
    });

    test('D1b same room in ANOTHER class → conflict', () async {
      await seed([
        st('src', 'k3', 1, 'tC', raum: 'r1'),
        st('other', 'k2', 2, 'tA', raum: 'r1'), // k2 uses r1 @slot2
      ]);
      expect(predict(solo(model.stundeById('src')!), CellKey('k1', 1, 2)).room,
          isTrue);
    });

    test('D2 the dragged stunde never conflicts with itself', () async {
      await seed([st('src', 'k1', 2, 'tA', raum: 'r1')]);
      // Move within the same slot to another class: the source is the only tA
      // / r1 occupant, and it is excluded as the moving doc.
      expect(predict(solo(model.stundeById('src')!), CellKey('k2', 1, 2)),
          (teacher: false, room: false));
    });
  });

  // ═══════════════════════════════════════════════════════════════════════════
  // E. Multi-partner sources (group / collapsed) check EVERY member
  // ═══════════════════════════════════════════════════════════════════════════
  group('multi-partner sources', () {
    test('E1 group drag: a conflict on the SECOND teacher still lights up',
        () async {
      await seed([
        st('a', 'k1', 1, 'tA', raum: 'r1'),
        st('b', 'k1', 1, 'tB', raum: 'r2'), // multi-teacher cell k1@slot1
        st('z', 'k2', 2, 'tB', raum: 'r2'), // tB busy @slot2
      ]);
      final group = DragSession(
        stunde: model.stundeById('a')!,
        sourceAnchor: const KlasseAnchor('k1'),
        copyMode: false,
        partners: [model.stundeById('a')!, model.stundeById('b')!],
      );
      expect(group.isGroup, isTrue);
      // Both land at k3@slot2; partner b (tB) collides with z.
      expect(predict(group, CellKey('k3', 1, 2)).teacher, isTrue);
    });

    test('E2 collapsed (multi-slot) drag: restrictArrivalsToSlot isolates the '
        'per-slot conflict', () async {
      await seed([
        st('odd', 'k1', 1, 'tA', raum: 'r1'),
        st('even', 'k1', 2, 'tA', raum: 'r1'),
        st('x', 'k3', 4, 'tA', raum: 'r2'), // tA busy @slot4 only
      ]);
      final run = DragSession(
        stunde: model.stundeById('odd')!,
        sourceAnchor: const KlasseAnchor('k1'),
        copyMode: false,
        partners: [model.stundeById('odd')!, model.stundeById('even')!],
        sourceSlotCount: 2,
      );
      expect(run.isMultiSlotSource, isTrue);
      // Anchor lands at k2@slot3 → odd@slot3, even@slot4.
      final target = CellKey('k2', 1, 3);
      // Restricted to the odd slot (3): clean.
      expect(predict(run, target, restrictArrivalsToSlot: 3).teacher, isFalse);
      // Restricted to the even slot (4): tA collides with x.
      expect(predict(run, target, restrictArrivalsToSlot: 4).teacher, isTrue);
    });
  });

  // ═══════════════════════════════════════════════════════════════════════════
  // F. Sidebar / Pre-Plan sources
  // ═══════════════════════════════════════════════════════════════════════════
  group('sidebar & pre-plan sources', () {
    test('F1 sidebar drag predicts on a Klasse target but is silent on '
        'non-klasse targets', () async {
      await seed([st('x', 'k2', 1, 'tA', raum: 'r1')]); // tA busy @slot1
      final session = DragSession.sidebar(teacherId: 'tA');
      // Klasse target: new tA in k1 collides with k2's tA.
      expect(predict(session, CellKey('k1', 1, 1)).teacher, isTrue);
      // Lehrer/Raum targets: sidebar drops are rejected there → stay quiet.
      expect(predict(session, CellKey.lehrer('tB', 1, 1)),
          (teacher: false, room: false));
      expect(predict(session, CellKey.raum('r2', 1, 1)),
          (teacher: false, room: false));
    });

    test('F2 combined Pre-Plan blueprint checks every member, not just the '
        'phantom', () async {
      await seed([st('x', 'k2', 1, 'tA', raum: 'r1')]); // tA busy @slot1
      // phantom mirrors the first member (tB, free); the 2nd member (tA)
      // collides.
      final session = DragSession.preplanBlueprint(
        members: const [
          (teacherId: 'tB', fachId: null, raumId: null, klasseId: null, attributeIds: <String>[]),
          (teacherId: 'tA', fachId: null, raumId: null, klasseId: null, attributeIds: <String>[]),
        ],
        dragDataId: 'dd',
      );
      expect(predict(session, CellKey('k1', 1, 1)).teacher, isTrue);
    });
  });

  // ═══════════════════════════════════════════════════════════════════════════
  // G. cellConflictUnderOps — cell-level border ANDs across available ops
  // ═══════════════════════════════════════════════════════════════════════════
  group('cellConflictUnderOps (cell-level border)', () {
    test('G1 a clean op keeps the cell-level border quiet even when another op '
        'conflicts', () async {
      await seed([
        st('src', 'k1', 1, 'tA', raum: 'r1'),
        st('occ', 'k2', 2, 'tB', raum: 'r2'), // tB teaches k2 @slot2
      ]);
      final src = solo(model.stundeById('src')!);
      final target = CellKey.lehrer('tB', 1, 2);
      // move conflicts (occ stays), replace is clean (occ removed). AND across
      // both → border quiet on the teacher axis.
      final cell = cellConflictUnderOps(
        model: model,
        session: src,
        target: target,
        availableOps: {DropOp.move, DropOp.replace},
      );
      expect(cell.teacher, isFalse);
      // But the specific move stripe DOES conflict (per-stripe tinting).
      expect(predict(src, target, op: DropOp.move).teacher, isTrue);
    });

    test('G2 every available op conflicts → cell-level border lights up',
        () async {
      await seed([
        st('src', 'k1', 1, 'tA', raum: 'r1'),
        st('occ', 'k2', 2, 'tB', raum: 'r2'),
        // tA busy @slot2 in k4, but in a DIFFERENT room (r1) so a replace of
        // the r2 cell doesn't remove it — the teacher clash survives every op.
        st('ghost', 'k4', 2, 'tA', raum: 'r1'),
      ]);
      final src = solo(model.stundeById('src')!);
      final target = CellKey.raum('r2', 1, 2);
      // On a Raum target the teacher (tA) carries over regardless of op, so
      // both move and replace clash with k4's tA.
      final cell = cellConflictUnderOps(
        model: model,
        session: src,
        target: target,
        availableOps: {DropOp.move, DropOp.replace},
      );
      expect(cell.teacher, isTrue);
    });
  });
}
