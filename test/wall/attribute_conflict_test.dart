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

/// Attribute-aware conflict detection (THEMENSPEICHER "Attribute need to be
/// considered"): attributes within one category are mutually exclusive in the
/// executed plan (e.g. "1. Halbjahr" vs "2. Halbjahr"), so two stunden whose
/// attribute sets are disjoint in some shared category can share a teacher or
/// room at the same `(day, slot)` without being a real conflict.
///
/// Pinned here across every conflict surface: the
/// [TimetableDataModel.attributesTimeDisjoint] predicate, the settled
/// per-stunde flags, [CellState.hasConflict], the drag-time
/// [predictDropConflict], and the drag-time filtered flags.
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
    // the flags against them; the DB-level checker has its own tests.
    SanityChecker.enabled = false;
  });

  setUp(() async {
    dir = Directory(p.join(Directory.systemTemp.path,
        'sp_attrconf_${DateTime.now().microsecondsSinceEpoch}'));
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

  /// Three classes (k1..k3), two rooms, and two attribute categories:
  /// Halbjahr (hj1 / hj2) and Woche (woA / woB). Classes carry no Klassenraum
  /// so every effective room is the explicit [Stunde.raumId].
  Future<void> seed(List<Stunde> stunden) async {
    for (final n in [1, 2, 3]) {
      await db.put(Klasse(id: 'k$n', name: 'K$n', color: 0));
    }
    await db.put(Raum(id: 'r1', name: 'R1'));
    await db.put(Raum(id: 'r2', name: 'R2'));
    await db.put(AttributeCategory(id: 'catHj', name: 'Halbjahr', order: 0));
    await db.put(AttributeCategory(id: 'catWo', name: 'Woche', order: 1));
    await db.put(Attribute(
        id: 'hj1', categoryId: 'catHj', name: '1. Halbjahr', factor: 0.5, order: 0));
    await db.put(Attribute(
        id: 'hj2', categoryId: 'catHj', name: '2. Halbjahr', factor: 0.5, order: 1));
    await db.put(Attribute(
        id: 'woA', categoryId: 'catWo', name: 'A-Woche', factor: 0.5, order: 0));
    await db.put(Attribute(
        id: 'woB', categoryId: 'catWo', name: 'B-Woche', factor: 0.5, order: 1));
    for (final s in stunden) {
      await db.put(s);
    }
    model = TimetableDataModel(db: db, testChanges: changesCtrl.stream);
    await model.init();
  }

  Stunde st(String id, String k, int slot, String teacher,
          {String? raum, int day = 1, List<String> attrs = const []}) =>
      Stunde(
          id: id,
          klasseId: k,
          day: day,
          slot: slot,
          teacherId: teacher,
          raumId: raum,
          attributeIds: attrs);

  DragSession solo(Stunde s) => DragSession(
        stunde: s,
        sourceAnchor: KlasseAnchor(s.klasseId),
        copyMode: false,
        partners: [s],
      );

  // ═══════════════════════════════════════════════════════════════════════════
  // A. The disjointness predicate itself
  // ═══════════════════════════════════════════════════════════════════════════
  group('attributesTimeDisjoint', () {
    test('semantics over categories', () async {
      await seed(const []);
      bool d(List<String> a, List<String> b) =>
          model.attributesTimeDisjoint(a, b);

      // Different attributes from the same category never co-occur.
      expect(d(['hj1'], ['hj2']), isTrue);
      // Shared attribute → both run in that half-year → overlap.
      expect(d(['hj1'], ['hj1']), isFalse);
      // Attributes from *different* categories don't restrict each other.
      expect(d(['hj1'], ['woA']), isFalse);
      // No attributes on one side = runs always → overlaps everything.
      expect(d(const [], ['hj1']), isFalse);
      expect(d(const [], const []), isFalse);
      // A side spanning both halves overlaps either single half.
      expect(d(['hj1', 'hj2'], ['hj1']), isFalse);
      // One disjoint category is enough, even when another category overlaps.
      expect(d(['hj1', 'woA'], ['hj2', 'woA']), isTrue);
      // Unknown attribute ids are skipped, never treated as a category.
      expect(d(['ghost'], ['hj1']), isFalse);
      // Symmetry.
      expect(d(['hj2'], ['hj1']), isTrue);
      expect(d(['woA'], ['hj1', 'woB']), isTrue);
    });
  });

  // ═══════════════════════════════════════════════════════════════════════════
  // B. Settled flags + CellState.hasConflict
  // ═══════════════════════════════════════════════════════════════════════════
  group('settled teacher conflicts', () {
    test('disjoint Halbjahr attrs → no conflict', () async {
      await seed([
        st('x', 'k1', 1, 'tA', attrs: ['hj1']),
        st('y', 'k2', 1, 'tA', attrs: ['hj2']),
      ]);
      expect(model.stundeHasTeacherConflict('x').value, isFalse);
      expect(model.stundeHasTeacherConflict('y').value, isFalse);
      expect(model.cellAt(CellKey('k1', 1, 1)).value.hasConflict, isFalse);
      expect(model.cellAt(CellKey('k2', 1, 1)).value.hasConflict, isFalse);
    });

    test('same attribute → conflict', () async {
      await seed([
        st('x', 'k1', 1, 'tA', attrs: ['hj1']),
        st('y', 'k2', 1, 'tA', attrs: ['hj1']),
      ]);
      expect(model.stundeHasTeacherConflict('x').value, isTrue);
      expect(model.stundeHasTeacherConflict('y').value, isTrue);
      expect(model.cellAt(CellKey('k1', 1, 1)).value.hasConflict, isTrue);
    });

    test('attr vs no-attr → conflict (no attr = runs always)', () async {
      await seed([
        st('x', 'k1', 1, 'tA', attrs: ['hj1']),
        st('y', 'k2', 1, 'tA'),
      ]);
      expect(model.stundeHasTeacherConflict('x').value, isTrue);
      expect(model.stundeHasTeacherConflict('y').value, isTrue);
    });

    test('pairwise: disjoint pair stays quiet until an always-on third joins',
        () async {
      await seed([
        st('x', 'k1', 1, 'tA', attrs: ['hj1']),
        st('y', 'k2', 1, 'tA', attrs: ['hj2']),
        st('z', 'k3', 1, 'tA'),
      ]);
      // z overlaps both halves → conflicts with x and with y; x/y stay a
      // valid disjoint pair but are each flagged through z.
      expect(model.stundeHasTeacherConflict('x').value, isTrue);
      expect(model.stundeHasTeacherConflict('y').value, isTrue);
      expect(model.stundeHasTeacherConflict('z').value, isTrue);
    });

    test('attribute edit re-resolves the flags live', () async {
      await seed([
        st('x', 'k1', 1, 'tA'),
        st('y', 'k2', 1, 'tA'),
      ]);
      expect(model.stundeHasTeacherConflict('x').value, isTrue);
      final x = model.stundeById('x')!;
      final y = model.stundeById('y')!;
      await model.setStundenAttributes([x], ['hj1']);
      // Still overlapping: y has no Halbjahr attribute.
      expect(model.stundeHasTeacherConflict('x').value, isTrue);
      await model.setStundenAttributes([y], ['hj2']);
      expect(model.stundeHasTeacherConflict('x').value, isFalse);
      expect(model.stundeHasTeacherConflict('y').value, isFalse);
    });
  });

  group('settled room conflicts', () {
    test('disjoint Halbjahr attrs → no room conflict', () async {
      await seed([
        st('x', 'k1', 1, 'tA', raum: 'r1', attrs: ['hj1']),
        st('y', 'k2', 1, 'tB', raum: 'r1', attrs: ['hj2']),
      ]);
      expect(model.stundeHasRoomConflict('x').value, isFalse);
      expect(model.stundeHasRoomConflict('y').value, isFalse);
    });

    test('same attribute → room conflict', () async {
      await seed([
        st('x', 'k1', 1, 'tA', raum: 'r1', attrs: ['woA']),
        st('y', 'k2', 1, 'tB', raum: 'r1', attrs: ['woA']),
      ]);
      expect(model.stundeHasRoomConflict('x').value, isTrue);
      expect(model.stundeHasRoomConflict('y').value, isTrue);
    });

    test('same-klasse multi-teacher sharing a room stays quiet regardless',
        () async {
      await seed([
        st('x', 'k1', 1, 'tA', raum: 'r1', attrs: ['hj1']),
        st('y', 'k1', 1, 'tB', raum: 'r1', attrs: ['hj2']),
      ]);
      expect(model.stundeHasRoomConflict('x').value, isFalse);
      expect(model.stundeHasRoomConflict('y').value, isFalse);
    });
  });

  // ═══════════════════════════════════════════════════════════════════════════
  // C. Drag-time prediction
  // ═══════════════════════════════════════════════════════════════════════════
  group('predictDropConflict', () {
    test('teacher match with disjoint attrs → no predicted conflict',
        () async {
      await seed([
        st('occ', 'k1', 2, 'tA', attrs: ['hj1']),
        st('src', 'k3', 1, 'tA', attrs: ['hj2']),
      ]);
      final r = predictDropConflict(
        model: model,
        session: solo(model.stundeById('src')!),
        target: CellKey('k2', 1, 2),
        op: DropOp.move,
      );
      expect(r.teacher, isFalse);
      expect(r.room, isFalse);
    });

    test('teacher match, source without attrs → predicted conflict', () async {
      await seed([
        st('occ', 'k1', 2, 'tA', attrs: ['hj1']),
        st('src', 'k3', 1, 'tA'),
      ]);
      final r = predictDropConflict(
        model: model,
        session: solo(model.stundeById('src')!),
        target: CellKey('k2', 1, 2),
        op: DropOp.move,
      );
      expect(r.teacher, isTrue);
    });

    test('room match with disjoint attrs → no predicted conflict', () async {
      await seed([
        st('occ', 'k1', 2, 'tA', raum: 'r1', attrs: ['woA']),
        st('src', 'k3', 1, 'tB', raum: 'r1', attrs: ['woB']),
      ]);
      final r = predictDropConflict(
        model: model,
        session: solo(model.stundeById('src')!),
        target: CellKey('k2', 1, 2),
        op: DropOp.move,
      );
      expect(r.room, isFalse);
    });

    test('room match with same attrs → predicted conflict', () async {
      await seed([
        st('occ', 'k1', 2, 'tA', raum: 'r1', attrs: ['woA']),
        st('src', 'k3', 1, 'tB', raum: 'r1', attrs: ['woA']),
      ]);
      final r = predictDropConflict(
        model: model,
        session: solo(model.stundeById('src')!),
        target: CellKey('k2', 1, 2),
        op: DropOp.move,
      );
      expect(r.room, isTrue);
    });
  });

  // ═══════════════════════════════════════════════════════════════════════════
  // D. Drag-time filtered settled flags
  // ═══════════════════════════════════════════════════════════════════════════
  group('effectiveStundeHasTeacherConflict', () {
    test('dragging the always-on partner leaves the disjoint pair quiet',
        () async {
      await seed([
        st('x', 'k1', 1, 'tA', attrs: ['hj1']),
        st('y', 'k2', 1, 'tA', attrs: ['hj2']),
        st('p', 'k3', 1, 'tA'),
      ]);
      final x = model.stundeById('x')!;
      // Settled: all three are flagged (p overlaps both).
      expect(model.stundeHasTeacherConflict('x').value, isTrue);
      // While p is being dragged away, x's only remaining peer is the
      // disjoint y → no effective conflict.
      final session = solo(model.stundeById('p')!);
      expect(
        effectiveStundeHasTeacherConflict(model, session, x),
        isFalse,
      );
      // Without a drag the settled flag stands.
      expect(effectiveStundeHasTeacherConflict(model, null, x), isTrue);
    });
  });
}
