import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/wall/cell_key.dart';

import 'wall_harness.dart';

const _swapIcon = Icons.sync_alt;
const _replaceIcon = Icons.swap_horizontal_circle_outlined;
const _pairIcon = Icons.add_circle_outline;

void main() {
  setUpAll(() => SanityChecker.enabled = true);

  List<Klasse> klassen() => [
        Klasse(id: 'klasse-3a', name: '3a', color: 0xFF90CAF9),
        Klasse(id: 'klasse-3b', name: '3b', color: 0xFFA5D6A7),
      ];
  List<Lehrer> lehrer() => [
        Lehrer(id: 'lehrer-mu', name: 'Müller', shortName: 'MU', color: 0xFFEF9A9A, weeklyHours: 24),
        Lehrer(id: 'lehrer-sc', name: 'Schmidt', shortName: 'SC', color: 0xFFCE93D8, weeklyHours: 24),
        Lehrer(id: 'lehrer-we', name: 'Weber', shortName: 'WE', color: 0xFF80CBC4, weeklyHours: 24),
      ];
  List<Fach> faecher() => [Fach(id: 'fach-mathe', name: 'Mathe', shortName: 'M')];

  Stunde st(String id, String k, int slot, String t, {String? f = 'fach-mathe'}) =>
      Stunde(id: id, klasseId: k, day: 1, slot: slot, teacherId: t, fachId: f);

  // ── D. Multi-teacher group drag ──────────────────────────────────────────
  group('D. Multi-teacher group drag', () {
    // (k1,1,1) holds two teachers MU + SC.
    List<Stunde> twoTeacherCell({List<Stunde> extra = const []}) => [
          st('stunde-mu', 'klasse-3a', 1, 'lehrer-mu'),
          st('stunde-sc', 'klasse-3a', 1, 'lehrer-sc'),
          ...extra,
        ];

    Future<WallHarness> pump(WidgetTester tester, List<Stunde> s) => pumpWall(
          tester,
          klassen: klassen(),
          lehrer: lehrer(),
          faecher: faecher(),
          stunden: s,
          slotsPerDay: 6,
        );

    testWidgets('D1 → empty cell = all partners move together', (tester) async {
      final h = await pump(tester, twoTeacherCell());
      await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 1),
          to: klasseCell('klasse-3a', 1, 3));
      final dst = h.model.cellAt(CellKey('klasse-3a', 1, 3)).value.stunden;
      expect(dst, hasLength(2));
      expect(dst.map((s) => s.teacherId).toSet(), {'lehrer-mu', 'lehrer-sc'});
      expect(h.model.cellAt(CellKey('klasse-3a', 1, 1)).value.isEmpty, isTrue);
      await h.assertDbConsistent(tester);
    });

    testWidgets('D2 → occupied: replace (delete non-partners, move all)',
        (tester) async {
      final h = await pump(tester,
          twoTeacherCell(extra: [st('stunde-x', 'klasse-3a', 3, 'lehrer-we')]));
      final target = klasseCell('klasse-3a', 1, 3);
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 1),
          toLocation: stripeCenter(tester, target, 1, 3)); // replace
      await endDrag(tester, g);
      expect(h.model.stundeById('stunde-x'), isNull);
      final dst = h.model.cellAt(CellKey('klasse-3a', 1, 3)).value.stunden;
      expect(dst.map((s) => s.teacherId).toSet(), {'lehrer-mu', 'lehrer-sc'});
      await h.assertDbConsistent(tester);
    });

    testWidgets('D3 → occupied: swap', (tester) async {
      final h = await pump(tester,
          twoTeacherCell(extra: [st('stunde-x', 'klasse-3a', 3, 'lehrer-we')]));
      final target = klasseCell('klasse-3a', 1, 3);
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 1),
          toLocation: stripeCenter(tester, target, 0, 3)); // swap
      await endDrag(tester, g);
      // Group now at slot 3; the displaced teacher back at slot 1.
      expect(h.model.cellAt(CellKey('klasse-3a', 1, 3)).value.stunden
          .map((s) => s.teacherId).toSet(), {'lehrer-mu', 'lehrer-sc'});
      expect(h.model.stundeById('stunde-x')!.slot, 1);
      await h.assertDbConsistent(tester);
    });

    testWidgets('D4 → occupied: als + (append all as extras)', (tester) async {
      final h = await pump(tester,
          twoTeacherCell(extra: [st('stunde-x', 'klasse-3a', 3, 'lehrer-we')]));
      final target = klasseCell('klasse-3a', 1, 3);
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 1),
          toLocation: stripeCenter(tester, target, 2, 3)); // als +
      await endDrag(tester, g);
      final dst = h.model.cellAt(CellKey('klasse-3a', 1, 3)).value.stunden;
      expect(dst, hasLength(3));
      expect(dst.map((s) => s.teacherId).toSet(),
          {'lehrer-mu', 'lehrer-sc', 'lehrer-we'});
      await h.assertDbConsistent(tester);
    });

    testWidgets('D5 → partner-teacher already at target → als + hidden',
        (tester) async {
      // Target already hosts MU (a partner) → groupCanAddAsExtras is false.
      await pump(tester,
          twoTeacherCell(extra: [st('stunde-x', 'klasse-3a', 3, 'lehrer-mu')]));
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 1),
          to: klasseCell('klasse-3a', 1, 3));
      expect(find.byIcon(_pairIcon), findsNothing);
      expect(find.byIcon(_replaceIcon), findsOneWidget);
      await endDrag(tester, g);
    });

    // D6 (group onto Lehrer/Raum target rejected) can't be staged from a single
    // preset: a multi-teacher cell only exists in the Klassen preset, which has
    // no Lehrer/Raum columns. The rejection lives in `acceptDrop`'s non-klasse
    // group guard (exercised indirectly; pure-logic).

    testWidgets('D7 → grabbing the non-first teacher still drags the group',
        (tester) async {
      final h = await pump(tester, twoTeacherCell());
      // Grab SC (the second teacher) by its own Plättchen key.
      await dragPlaettchen(tester, plaettchenFinder('stunde-sc'),
          to: klasseCell('klasse-3a', 1, 3));
      final dst = h.model.cellAt(CellKey('klasse-3a', 1, 3)).value.stunden;
      expect(dst.map((s) => s.teacherId).toSet(), {'lehrer-mu', 'lehrer-sc'},
          reason: 'whole group moved (dragDataId fix)');
      await h.assertDbConsistent(tester);
    });

    testWidgets('D8 → trash = all deleted', (tester) async {
      final h = await pump(tester, twoTeacherCell());
      await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 1),
          toLocation: h.outsidePoint);
      expect(h.model.stundeById('stunde-mu'), isNull);
      expect(h.model.stundeById('stunde-sc'), isNull);
      await h.assertDbConsistent(tester);
    });
  });

  // ── E. Collapsed-pair (multi-slot) drag ──────────────────────────────────
  group('E. Collapsed-pair drag', () {
    // A collapsed pair = identical content in slots 1 and 2.
    List<Stunde> pair({List<Stunde> extra = const []}) => [
          st('stunde-p1', 'klasse-3a', 1, 'lehrer-mu'),
          st('stunde-p2', 'klasse-3a', 2, 'lehrer-mu'),
          ...extra,
        ];

    Future<WallHarness> pump(WidgetTester tester, List<Stunde> s,
            {int slots = 6}) =>
        pumpWall(
          tester,
          klassen: klassen(),
          lehrer: lehrer(),
          faecher: faecher(),
          stunden: s,
          slotsPerDay: slots,
        );

    testWidgets('E1 → empty odd anchor (both slots empty) = move both slots',
        (tester) async {
      final h = await pump(tester, pair());
      // The collapsed run is keyed on its odd anchor (k1,1,1).
      await dragPlaettchen(tester, cellFinder(CellKey('klasse-3a', 1, 1)),
          to: cellFinder(CellKey('klasse-3a', 1, 3)));
      expect(h.model.cellAt(CellKey('klasse-3a', 1, 3)).value.stunden, hasLength(1));
      expect(h.model.cellAt(CellKey('klasse-3a', 1, 4)).value.stunden, hasLength(1));
      expect(h.model.cellAt(CellKey('klasse-3a', 1, 1)).value.isEmpty, isTrue);
      expect(h.model.cellAt(CellKey('klasse-3a', 1, 2)).value.isEmpty, isTrue);
      await h.assertDbConsistent(tester);
    });

    testWidgets('E2 → partial target (one slot occupied) = replace/swap, no als 2.',
        (tester) async {
      await pump(tester,
          pair(extra: [st('stunde-x', 'klasse-3a', 3, 'lehrer-we')]));
      final g = await beginDrag(tester, cellFinder(CellKey('klasse-3a', 1, 1)),
          to: cellFinder(CellKey('klasse-3a', 1, 3)));
      expect(find.byIcon(_swapIcon), findsOneWidget);
      expect(find.byIcon(_replaceIcon), findsOneWidget);
      expect(find.byIcon(_pairIcon), findsNothing);
      await endDrag(tester, g);
    });

    testWidgets('E3 → collapsed target (both slots match) = replace/swap/als 2.',
        (tester) async {
      // A second collapsed pair (different teacher) at slots 3+4.
      await pump(tester, pair(extra: [
        st('stunde-q1', 'klasse-3a', 3, 'lehrer-sc'),
        st('stunde-q2', 'klasse-3a', 4, 'lehrer-sc'),
      ]));
      final g = await beginDrag(tester, cellFinder(CellKey('klasse-3a', 1, 1)),
          to: cellFinder(CellKey('klasse-3a', 1, 3)));
      expect(find.byIcon(_swapIcon), findsOneWidget);
      expect(find.byIcon(_replaceIcon), findsOneWidget);
      expect(find.byIcon(_pairIcon), findsOneWidget);
      await endDrag(tester, g);
    });

    testWidgets(
        'E3b → collapsed target with the SAME teacher = no als 2. '
        '(would double the teacher)', (tester) async {
      // A second collapsed pair using the *same* teacher (mu) at slots 3+4.
      // "als 2." would append mu as a second teacher in a cell that already
      // has mu → unique-teacher-per-cell violation, so it must be withheld.
      await pump(tester, pair(extra: [
        st('stunde-q1', 'klasse-3a', 3, 'lehrer-mu'),
        st('stunde-q2', 'klasse-3a', 4, 'lehrer-mu'),
      ]));
      final g = await beginDrag(tester, cellFinder(CellKey('klasse-3a', 1, 1)),
          to: cellFinder(CellKey('klasse-3a', 1, 3)));
      expect(find.byIcon(_swapIcon), findsOneWidget);
      expect(find.byIcon(_replaceIcon), findsOneWidget);
      expect(find.byIcon(_pairIcon), findsNothing,
          reason: 'als 2. withheld — mu already occupies the target slots');
      await endDrag(tester, g);
    });

    testWidgets('E4 → drop on the lower (even) half routes to the odd anchor',
        (tester) async {
      final h = await pump(tester, pair());
      // Drop on the empty even cell (k1,1,4); the drop delegates up to (k1,1,3).
      await dragPlaettchen(tester, cellFinder(CellKey('klasse-3a', 1, 1)),
          to: cellFinder(CellKey('klasse-3a', 1, 4)));
      expect(h.model.cellAt(CellKey('klasse-3a', 1, 3)).value.stunden, hasLength(1));
      expect(h.model.cellAt(CellKey('klasse-3a', 1, 4)).value.stunden, hasLength(1));
      await h.assertDbConsistent(tester);
    });

    // E5 (collapsed-pair onto Lehrer/Raum target) can't be staged from a single
    // preset — a collapsed run only exists in the Klassen preset (`runAt` is
    // klasse-only), which has no Lehrer/Raum columns. The per-partner uniform
    // rule lives in `_moveCollapsedPartnersUniform`.

    testWidgets('E6 → out of range (slot+1 > numSlots) = blocked', (tester) async {
      // numSlots = 5 (odd): the last odd slot is 5, and slot 6 doesn't exist.
      final h = await pump(tester, pair(), slots: 5);
      final g = await beginDrag(tester, cellFinder(CellKey('klasse-3a', 1, 1)),
          to: cellFinder(CellKey('klasse-3a', 1, 5)));
      expectGreyed(tester, cellFinder(CellKey('klasse-3a', 1, 5)));
      await endDrag(tester, g);
      expect(h.model.stundeById('stunde-p1')!.slot, 1, reason: 'no-op');
      expect(h.model.stundeById('stunde-p2')!.slot, 2);
      await h.assertDbConsistent(tester);
    });

    testWidgets('E7 → trash = both deleted', (tester) async {
      final h = await pump(tester, pair());
      await dragPlaettchen(tester, cellFinder(CellKey('klasse-3a', 1, 1)),
          toLocation: h.outsidePoint);
      expect(h.model.stundeById('stunde-p1'), isNull);
      expect(h.model.stundeById('stunde-p2'), isNull);
      await h.assertDbConsistent(tester);
    });
  });
}
