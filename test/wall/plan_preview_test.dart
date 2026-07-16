import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/models/stunde.dart';
import 'package:stundenplanner/wall/cell_key.dart';
import 'package:stundenplanner/wall/column_anchor.dart';
import 'package:stundenplanner/wall/plan_preview.dart';

/// Pure-derivation tests for the wall ghost preview (plan.md Item 7):
/// proposal docs → per-[CellKey] [PreviewCellChange], fanned out across all
/// three anchor kinds.
void main() {
  Stunde stunde(
    String id, {
    String klasse = 'k1',
    int day = 1,
    int slot = 1,
    String teacher = 't1',
    String? raum,
    String? coupling,
  }) =>
      Stunde(
        id: id,
        klasseId: klasse,
        day: day,
        slot: slot,
        teacherId: teacher,
        raumId: raum,
        couplingGroupId: coupling,
      );

  // Wall fixture used by most cases: klasse k1 inherits room r1, k2 has none.
  final Map<String, String?> klassenRaum = {'k1': 'r1', 'k2': null};
  String? raumOf(String k) => klassenRaum[k];

  group('buildPlanPreview', () {
    test('fresh id = create, fanned out to klasse + lehrer + effective raum',
        () {
      final p = buildPlanPreview(
        planned: [stunde('n1', day: 2, slot: 3)],
        replacing: const [],
        existingById: (_) => null,
        klassenRaumOf: raumOf,
      );
      expect(p.createdCount, 1);
      expect(p.movedCount, 0);
      expect(p.deletedCount, 0);
      expect(p.cells.keys, containsAll([
        CellKey.klasse('k1', 2, 3),
        CellKey.lehrer('t1', 2, 3),
        CellKey.raum('r1', 2, 3), // inherited from k1's klassenRaum
      ]));
      final change = p.cells[CellKey.klasse('k1', 2, 3)]!;
      expect(change.incoming.single.kind, PreviewChangeKind.created);
      expect(change.outgoing, isEmpty);
      // A create touches no existing doc — nothing to watch for remote edits.
      expect(p.affectedStundeIds, isEmpty);
    });

    test('explicit raumId beats the inherited klassenRaum in the raum fan-out',
        () {
      final p = buildPlanPreview(
        planned: [stunde('n1', raum: 'r9')],
        replacing: const [],
        existingById: (_) => null,
        klassenRaumOf: raumOf,
      );
      expect(p.cells, contains(CellKey.raum('r9', 1, 1)));
      expect(p.cells, isNot(contains(CellKey.raum('r1', 1, 1))));
    });

    test('no effective room → no raum cell (klasse without Klassenraum)', () {
      final p = buildPlanPreview(
        planned: [stunde('n1', klasse: 'k2')],
        replacing: const [],
        existingById: (_) => null,
        klassenRaumOf: raumOf,
      );
      expect(p.cells.keys.where((k) => k.isRaum), isEmpty);
    });

    test('existing id at a new slot = move: out at source, in at target', () {
      final existing = stunde('m1', day: 1, slot: 1);
      final p = buildPlanPreview(
        planned: [stunde('m1', day: 4, slot: 2)],
        replacing: const [],
        existingById: (id) => id == 'm1' ? existing : null,
        klassenRaumOf: raumOf,
      );
      expect(p.movedCount, 1);
      expect(p.createdCount, 0);
      expect(p.affectedStundeIds, {'m1'});

      final out = p.cells[CellKey.klasse('k1', 1, 1)]!.outgoing.single;
      expect(out.kind, PreviewChangeKind.movedOut);
      expect((out.otherDay, out.otherSlot), (4, 2));

      final inn = p.cells[CellKey.klasse('k1', 4, 2)]!.incoming.single;
      expect(inn.kind, PreviewChangeKind.movedIn);
      expect((inn.otherDay, inn.otherSlot), (1, 1));

      // Fan-out holds on both ends for the lehrer + raum kinds too.
      expect(p.cells[CellKey.lehrer('t1', 1, 1)]!.hasMoveOut, isTrue);
      expect(p.cells[CellKey.raum('r1', 4, 2)]!.incoming, hasLength(1));
    });

    test('planned doc identical to its wall image contributes nothing', () {
      final existing = stunde('m1');
      final p = buildPlanPreview(
        planned: [stunde('m1')],
        replacing: const [],
        existingById: (id) => id == 'm1' ? existing : null,
        klassenRaumOf: raumOf,
      );
      expect(p.isEmpty, isTrue);
      expect(p.movedCount, 0);
      expect(p.summary, 'Keine Änderungen');
    });

    test('replacing = delete, expanded group-atomically to coupling partners',
        () {
      final a = stunde('a', coupling: 'g1');
      final b = stunde('b', klasse: 'k2', coupling: 'g1');
      final byId = {'a': a, 'b': b};
      final p = buildPlanPreview(
        planned: const [],
        replacing: [a],
        existingById: (id) => byId[id],
        klassenRaumOf: raumOf,
        couplingPartnerIdsOf: (id) => id == 'a' ? const ['b'] : const [],
      );
      expect(p.deletedCount, 2);
      expect(p.affectedStundeIds, {'a', 'b'});
      expect(p.cells[CellKey.klasse('k1', 1, 1)]!.hasDeletion, isTrue);
      expect(p.cells[CellKey.klasse('k2', 1, 1)]!.hasDeletion, isTrue);
    });

    test('planned into a replaced id counts as create, not move', () {
      // Replace mode: old doc deleted, fresh doc written. If a proposal ever
      // reused the id, the delete wins and the planned doc must still ghost
      // as an arrival rather than silently comparing against the tombstone.
      final old = stunde('x', day: 1, slot: 1);
      final p = buildPlanPreview(
        planned: [stunde('x', day: 2, slot: 2)],
        replacing: [old],
        existingById: (id) => id == 'x' ? old : null,
        klassenRaumOf: raumOf,
      );
      expect(p.deletedCount, 1);
      expect(p.createdCount, 1);
      expect(p.movedCount, 0);
    });

    test('multi-teacher cell aggregates several entries under one key', () {
      final p = buildPlanPreview(
        planned: [
          stunde('n1', teacher: 't1'),
          stunde('n2', teacher: 't2'),
        ],
        replacing: const [],
        existingById: (_) => null,
        klassenRaumOf: raumOf,
      );
      final klasseCell = p.cells[CellKey.klasse('k1', 1, 1)]!;
      expect(klasseCell.incoming, hasLength(2));
      // Each teacher's own lehrer cell carries only its own arrival.
      expect(p.cells[CellKey.lehrer('t1', 1, 1)]!.incoming, hasLength(1));
      expect(p.cells[CellKey.lehrer('t2', 1, 1)]!.incoming, hasLength(1));
    });

    test('move out and move in can meet at the same cell', () {
      final a = stunde('a', day: 1, slot: 1);
      final b = stunde('b', day: 2, slot: 2, teacher: 't2');
      final byId = {'a': a, 'b': b};
      // a → (2,2), b → (1,1): the (2,2) klasse cell loses b and gains a.
      final p = buildPlanPreview(
        planned: [
          stunde('a', day: 2, slot: 2),
          stunde('b', day: 1, slot: 1, teacher: 't2'),
        ],
        replacing: const [],
        existingById: (id) => byId[id],
        klassenRaumOf: raumOf,
      );
      final cell = p.cells[CellKey.klasse('k1', 2, 2)]!;
      expect(cell.incoming.single.stunde.id, 'a');
      expect(cell.outgoing.single.stunde.id, 'b');
      expect(p.movedCount, 2);
    });
  });

  group('previewRevealAnchors', () {
    final preview = buildPlanPreview(
      planned: [
        stunde('n1', klasse: 'k1'),
        stunde('n2', klasse: 'k2', teacher: 't2'),
      ],
      replacing: const [],
      existingById: (_) => null,
      klassenRaumOf: raumOf,
    );
    final names = <ColumnAnchor, String>{
      const KlasseAnchor('k1'): '10a',
      const KlasseAnchor('k2'): '9b',
      const LehrerAnchor('t1'): 'Mü',
      const LehrerAnchor('t2'): 'Sch',
      const RaumAnchor('r1'): 'R101',
    };
    String? nameOf(ColumnAnchor a) => names[a];

    test('reveals only hidden anchors of the kinds currently shown', () {
      final revealed = previewRevealAnchors(
        preview: preview,
        visibleAnchors: const [KlasseAnchor('k1')],
        nameOf: nameOf,
      );
      // k2 is affected + hidden; lehrer/raum kinds aren't in the layout.
      expect(revealed, const [KlasseAnchor('k2')]);
    });

    test('lehrer layout reveals hidden lehrer columns, name-sorted', () {
      final revealed = previewRevealAnchors(
        preview: preview,
        visibleAnchors: const <ColumnAnchor>[LehrerAnchor('t9')],
        nameOf: nameOf,
      );
      expect(revealed, const [LehrerAnchor('t1'), LehrerAnchor('t2')]);
    });

    test('dangling anchors (no name) are skipped', () {
      final revealed = previewRevealAnchors(
        preview: preview,
        visibleAnchors: const <ColumnAnchor>[KlasseAnchor('k1')],
        nameOf: (a) => a == const KlasseAnchor('k2') ? null : names[a],
      );
      expect(revealed, isEmpty);
    });
  });
}
