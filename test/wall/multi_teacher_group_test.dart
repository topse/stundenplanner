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

/// Tests for the Phase 2/4 multi-teacher-in-slot group semantics: the data
/// model treats N stunden in one cell as N independent docs (no
/// positionInSlot), and the drag/drop validators handle the cell as a unit.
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
        'sp_group_test_${DateTime.now().microsecondsSinceEpoch}',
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
    required List<Stunde> stunden,
  }) async {
    for (final k in klassen) {
      await db.put(k);
    }
    for (final s in stunden) {
      await db.put(s);
    }
    model = TimetableDataModel(db: db, testChanges: changesCtrl.stream);
    await model.init();
  }

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  ChangeEntry deleteChange(String id, {required String seq, required String rev}) {
    return ChangeEntry(
      id: id,
      seq: seq,
      changes: [RevisionListEntry(rev: rev)],
      deleted: true,
    );
  }

  // ─────────────────────────────────────────────────────────────────────────

  test('groupCanAddAsExtras: rejects when any source teacher already at target',
      () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lA'),
        Stunde(id: 's2', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lB'),
        Stunde(id: 's3', klasseId: 'k1', day: 1, slot: 2, teacherId: 'lA'),
      ],
    );

    final source = model.stundeById('s1')!;
    final partners = model.cellAt(CellKey('k1', 1, 1)).value.stunden;
    final session = DragSession(
      stunde: source,
      sourceAnchor: KlasseAnchor(source.klasseId),
      copyMode: false,
      partners: List.unmodifiable(partners),
    );

    // Target (k1,1,2) holds lA already → collision → cannot add as extras.
    expect(
      groupCanAddAsExtras(model, session, CellKey('k1', 1, 2)),
      isFalse,
    );
  });

  test('groupCanAddAsExtras: accepts when no teacher overlap with target',
      () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lA'),
        Stunde(id: 's2', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lB'),
        Stunde(id: 's3', klasseId: 'k1', day: 1, slot: 2, teacherId: 'lC'),
      ],
    );

    final source = model.stundeById('s1')!;
    final partners = model.cellAt(CellKey('k1', 1, 1)).value.stunden;
    final session = DragSession(
      stunde: source,
      sourceAnchor: KlasseAnchor(source.klasseId),
      copyMode: false,
      partners: List.unmodifiable(partners),
    );

    expect(
      groupCanAddAsExtras(model, session, CellKey('k1', 1, 2)),
      isTrue,
    );
  });

  test('groupTargetValid: empty target accepts; occupied-by-non-partner rejects',
      () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lA'),
        Stunde(id: 's2', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lB'),
        Stunde(id: 's3', klasseId: 'k1', day: 1, slot: 2, teacherId: 'lC'),
      ],
    );

    final source = model.stundeById('s1')!;
    final partners = model.cellAt(CellKey('k1', 1, 1)).value.stunden;
    final session = DragSession(
      stunde: source,
      sourceAnchor: KlasseAnchor(source.klasseId),
      copyMode: false,
      partners: List.unmodifiable(partners),
    );

    // Empty target → ok.
    expect(
      groupTargetValid(model, session, CellKey('k1', 1, 3)),
      isTrue,
    );
    // Target holds non-partner → not a plain move; stripes-only.
    expect(
      groupTargetValid(model, session, CellKey('k1', 1, 2)),
      isFalse,
    );
  });

  test('Group delete removes every cell member', () async {
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lA'),
        Stunde(id: 's2', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lB'),
        Stunde(id: 's3', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lC'),
      ],
    );

    final cell = model.cellAt(CellKey('k1', 1, 1));
    expect(cell.value.stunden, hasLength(3));

    // The wall's group-delete handler iterates partners and calls
    // deleteStunde on each. Replicate that, then deliver the resulting
    // tombstones via the test changes stream so the model picks them up.
    final partners = List<Stunde>.from(cell.value.stunden);
    var seq = 200;
    for (final s in partners) {
      await model.deleteStunde(s);
      changesCtrl.add(deleteChange(s.id!, seq: '$seq-d', rev: '2-tomb-$seq'));
      seq++;
    }
    await flush();

    expect(cell.value.isEmpty, isTrue);
  });

  test('Scope toggle: group session vs single session built from same cell',
      () async {
    // The Space toggle / split toolbar button governs whether a drag
    // pickup snapshots the whole cell as partners (group) or only the
    // touched stunde (solo). The widget reads ui.expandEffective and
    // builds the DragSession accordingly. Here we directly construct
    // both shapes and assert isGroup flips.
    await seedAndInit(
      klassen: [
        Klasse(id: 'k1', name: '3a', color: 0),
      ],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lA'),
        Stunde(id: 's2', klasseId: 'k1', day: 1, slot: 1, teacherId: 'lB'),
      ],
    );

    final source = model.stundeById('s1')!;
    final cell = model.cellAt(CellKey('k1', 1, 1)).value;

    // expandEffective == false → group pickup.
    final groupSession = DragSession(
      stunde: source,
      sourceAnchor: KlasseAnchor(source.klasseId),
      copyMode: false,
      partners: List.unmodifiable(cell.stunden),
    );
    expect(groupSession.isGroup, isTrue);
    expect(groupSession.partners, hasLength(2));

    // expandEffective == true → single pickup.
    final soloSession = DragSession(
      stunde: source,
      sourceAnchor: KlasseAnchor(source.klasseId),
      copyMode: false,
      partners: const [],
    ).copyWithPartner(source);
    expect(soloSession.isGroup, isFalse);
    expect(soloSession.partners, hasLength(1));
  });

}

extension on DragSession {
  DragSession copyWithPartner(Stunde p) => DragSession(
        stunde: stunde,
        sourceAnchor: sourceAnchor,
        copyMode: copyMode,
        partners: List.unmodifiable([p]),
        sourceSlotCount: sourceSlotCount,
      );
}
