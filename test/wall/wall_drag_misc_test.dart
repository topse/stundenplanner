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
        Klasse(id: 'klasse-3c', name: '3c', color: 0xFFFFCC80),
      ];
  List<Lehrer> lehrer() => [
        Lehrer(id: 'lehrer-mu', name: 'Müller', shortName: 'MU', color: 0xFFEF9A9A, weeklyHours: 24),
        Lehrer(id: 'lehrer-sc', name: 'Schmidt', shortName: 'SC', color: 0xFFCE93D8, weeklyHours: 24),
        Lehrer(id: 'lehrer-we', name: 'Weber', shortName: 'WE', color: 0xFF80CBC4, weeklyHours: 24),
      ];
  List<Fach> faecher() => [Fach(id: 'fach-mathe', name: 'Mathe', shortName: 'M')];
  List<Raum> raeume() => [
        Raum(id: 'raum-r101', name: 'R101'),
        Raum(id: 'raum-r102', name: 'R102'),
      ];

  Stunde st(String id, String k, int slot, String t,
          {String? f = 'fach-mathe', String? raum, String? cg}) =>
      Stunde(
          id: id,
          klasseId: k,
          day: 1,
          slot: slot,
          teacherId: t,
          fachId: f,
          raumId: raum,
          couplingGroupId: cg);

  // ── A13. Wall drag onto the (open) sidebar = delete ──────────────────────
  group('A. Solo drag (sidebar target)', () {
    testWidgets('A13 → dropping a wall Plättchen on the sidebar deletes it',
        (tester) async {
      final h = await pumpWall(tester,
          klassen: klassen(),
          lehrer: lehrer(),
          faecher: faecher(),
          stunden: [st('stunde-01', 'klasse-3a', 1, 'lehrer-mu')]);
      await tapToolbar(tester, 'Lehrkräfte-Seitenleiste');
      // A point inside the right-hand sidebar panel (width 300).
      final sidebarPoint = Offset(
        h.surfaceSize.width - 150,
        h.wallTopOffset + 120,
      );
      await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 1),
          toLocation: sidebarPoint);
      expect(h.model.stundeById('stunde-01'), isNull, reason: 'deleted via sidebar');
      await h.assertDbConsistent(tester);
    });
  });

  // ── F. Sidebar drag (phantom teacher chip) ───────────────────────────────
  group('F. Sidebar drag', () {
    // Sidebar source rows are found by the teacher's full name (unique to the
    // sidebar; never rendered on a Plättchen).
    testWidgets('F1 → empty Klasse cell = assign (new stunde for that teacher)',
        (tester) async {
      final h = await pumpWall(tester,
          klassen: klassen(), lehrer: lehrer(), faecher: faecher());
      await tapToolbar(tester, 'Lehrkräfte-Seitenleiste');
      await dragPlaettchen(tester, find.text('Weber'),
          to: klasseCell('klasse-3a', 1, 1));
      final cell = h.model.cellAt(CellKey('klasse-3a', 1, 1)).value.stunden;
      expect(cell, hasLength(1));
      expect(cell.first.teacherId, 'lehrer-we');
      await h.assertDbConsistent(tester);
    });

    testWidgets('F2 → occupied: replace / als 2. shown, swap hidden',
        (tester) async {
      await pumpWall(tester,
          klassen: klassen(),
          lehrer: lehrer(),
          faecher: faecher(),
          stunden: [st('stunde-01', 'klasse-3a', 1, 'lehrer-mu')]);
      await tapToolbar(tester, 'Lehrkräfte-Seitenleiste');
      final g = await beginDrag(tester, find.text('Weber'),
          to: klasseCell('klasse-3a', 1, 1));
      expect(find.byIcon(_swapIcon), findsNothing, reason: 'sidebar has no swap');
      expect(find.byIcon(_replaceIcon), findsOneWidget);
      expect(find.byIcon(_pairIcon), findsOneWidget);
      await endDrag(tester, g);
    });

    testWidgets('F3 → teacher already in the cell = blocked (sidebarDuplicate)',
        (tester) async {
      await pumpWall(tester,
          klassen: klassen(),
          lehrer: lehrer(),
          faecher: faecher(),
          stunden: [st('stunde-01', 'klasse-3a', 1, 'lehrer-mu')]);
      await tapToolbar(tester, 'Lehrkräfte-Seitenleiste');
      // Drag MU (already at the target) — its full name is unique to the sidebar.
      final g = await beginDrag(tester, find.text('Müller'),
          to: klasseCell('klasse-3a', 1, 1));
      expect(find.byIcon(_replaceIcon), findsNothing, reason: 'duplicate → no ops');
      expect(find.byIcon(_pairIcon), findsNothing);
      await endDrag(tester, g);
    });

    // F4 (sidebar drag onto Lehrer/Raum target stays quiet) needs the sidebar
    // open *and* a non-klasse preset active simultaneously; the sidebar's
    // phantom is filtered out on non-klasse cells (`_EmptyCell`/`_OccupiedCell`
    // treat it as no session), so those columns never light up — covered by
    // that session-nulling guard.

    testWidgets('F5 → trash = silent discard (nothing persisted)', (tester) async {
      final h = await pumpWall(tester,
          klassen: klassen(), lehrer: lehrer(), faecher: faecher());
      await tapToolbar(tester, 'Lehrkräfte-Seitenleiste');
      // A point in the wall whitespace to the right of the columns but left of
      // the (open) sidebar.
      final whitespace = Offset(
        h.klassenContentWidth + 30,
        h.wallTopOffset + kHeaderHeight + kCellHeight,
      );
      await dragPlaettchen(tester, find.text('Weber'), toLocation: whitespace);
      // No stunde was created anywhere.
      expect(h.model.cellAt(CellKey('klasse-3a', 1, 1)).value.isEmpty, isTrue);
      await h.assertDbConsistent(tester);
    });

    testWidgets('F6 → onto a coupled cell = blocked', (tester) async {
      await pumpWall(tester,
          klassen: klassen(),
          lehrer: lehrer(),
          faecher: faecher(),
          stunden: [
            st('stunde-ca', 'klasse-3a', 1, 'lehrer-mu', cg: 'couple-01'),
            st('stunde-cb', 'klasse-3b', 1, 'lehrer-sc', cg: 'couple-01'),
          ]);
      await tapToolbar(tester, 'Lehrkräfte-Seitenleiste');
      final g = await beginDrag(tester, find.text('Weber'),
          to: klasseCell('klasse-3a', 1, 1));
      expect(find.byIcon(_replaceIcon), findsNothing);
      expect(find.byIcon(_pairIcon), findsNothing);
      await endDrag(tester, g);
    });
  });

  // ── G. Coupling ⟂ multi-teacher exclusivity ──────────────────────────────
  group('G. Coupling/multi-teacher exclusivity', () {
    testWidgets('G1 → any drag onto a coupled cell = every op withheld',
        (tester) async {
      final h = await pumpWall(tester,
          klassen: klassen(),
          lehrer: lehrer(),
          faecher: faecher(),
          stunden: [
            st('stunde-ca', 'klasse-3a', 1, 'lehrer-mu', cg: 'couple-01'),
            st('stunde-cb', 'klasse-3b', 1, 'lehrer-sc', cg: 'couple-01'),
            st('stunde-x', 'klasse-3c', 2, 'lehrer-we'),
          ]);
      final g = await beginDrag(tester, klasseCell('klasse-3c', 1, 2),
          to: klasseCell('klasse-3a', 1, 1));
      expect(find.byIcon(_swapIcon), findsNothing);
      expect(find.byIcon(_replaceIcon), findsNothing);
      expect(find.byIcon(_pairIcon), findsNothing, reason: 'G2: no als 2. on couples');
      // Every op withheld → the coupled target is greyed (foreignCoupledBlocked).
      expectGreyed(tester, klasseCell('klasse-3a', 1, 1));
      await endDrag(tester, g);
      // Drop is a no-op: X stays, the couple is intact.
      expect(h.model.stundeById('stunde-x')!.slot, 2);
      expect(h.model.couplingPartnersOf('stunde-ca'), {'stunde-ca', 'stunde-cb'});
      await h.assertDbConsistent(tester);
    });

    testWidgets('G3 → Koppeln of a multi-teacher-cell selection = rejected + SnackBar',
        (tester) async {
      final h = await pumpWall(tester,
          klassen: klassen(),
          lehrer: lehrer(),
          faecher: faecher(),
          stunden: [
            // (k1,1,1) is multi-teacher: MU + SC.
            st('stunde-mu', 'klasse-3a', 1, 'lehrer-mu'),
            st('stunde-sc', 'klasse-3a', 1, 'lehrer-sc'),
            // solo in k2 at the same slot.
            st('stunde-we', 'klasse-3b', 1, 'lehrer-we'),
          ]);
      await tapToolbar(tester, 'Auswählen · Shift gedrückt halten');
      await tester.tap(plaettchenFinder('stunde-mu'));
      await settleWall(tester);
      await tester.tap(plaettchenFinder('stunde-we'));
      await settleWall(tester);
      await tapAsync(tester, find.widgetWithText(FilledButton, 'Koppeln'));
      expect(find.textContaining('Koppeln nur'), findsOneWidget,
          reason: 'rejection SnackBar');
      expect(h.model.stundeById('stunde-mu')!.couplingGroupId, isNull);
      expect(h.model.stundeById('stunde-we')!.couplingGroupId, isNull);
      await h.assertDbConsistent(tester);
    });

    testWidgets('G4 → Koppeln of a valid same-slot/distinct-klasse selection',
        (tester) async {
      final h = await pumpWall(tester,
          klassen: klassen(),
          lehrer: lehrer(),
          faecher: faecher(),
          stunden: [
            st('stunde-a', 'klasse-3a', 1, 'lehrer-mu'),
            st('stunde-b', 'klasse-3b', 1, 'lehrer-sc'),
          ]);
      await tapToolbar(tester, 'Auswählen · Shift gedrückt halten');
      await tester.tap(plaettchenFinder('stunde-a'));
      await settleWall(tester);
      await tester.tap(plaettchenFinder('stunde-b'));
      await settleWall(tester);
      await tapAsync(tester, find.widgetWithText(FilledButton, 'Koppeln'));
      final a = h.model.stundeById('stunde-a')!;
      final b = h.model.stundeById('stunde-b')!;
      expect(a.couplingGroupId, isNotNull);
      expect(a.couplingGroupId, b.couplingGroupId);
      // Coupling badge (K1) renders on the coupled Plättchen at rest.
      expect(find.text('K1'), findsWidgets);
      await h.assertDbConsistent(tester);
    });

    testWidgets('G4b → Koppeln of two double-height runs couples BOTH rows (#16)',
        (tester) async {
      final h = await pumpWall(tester,
          klassen: klassen(),
          lehrer: lehrer(),
          faecher: faecher(),
          stunden: [
            // 3a + 3b each have identical content in slots 1+2 → each renders
            // as one collapsed (double-height) run.
            st('stunde-a1', 'klasse-3a', 1, 'lehrer-mu'),
            st('stunde-a2', 'klasse-3a', 2, 'lehrer-mu'),
            st('stunde-b1', 'klasse-3b', 1, 'lehrer-sc'),
            st('stunde-b2', 'klasse-3b', 2, 'lehrer-sc'),
          ]);
      await tapToolbar(tester, 'Auswählen · Shift gedrückt halten');
      // Selecting a run only selects its odd-slot stunde (a1 / b1).
      await tester.tap(plaettchenFinder('stunde-a1'));
      await settleWall(tester);
      await tester.tap(plaettchenFinder('stunde-b1'));
      await settleWall(tester);
      await tapAsync(tester, find.widgetWithText(FilledButton, 'Koppeln'));

      final a1 = h.model.stundeById('stunde-a1')!;
      final a2 = h.model.stundeById('stunde-a2')!;
      final b1 = h.model.stundeById('stunde-b1')!;
      final b2 = h.model.stundeById('stunde-b2')!;
      // Both rows paired: slot-1 pair shares a group, slot-2 pair shares a
      // (different) group.
      expect(a1.couplingGroupId, isNotNull);
      expect(a1.couplingGroupId, b1.couplingGroupId);
      expect(a2.couplingGroupId, isNotNull);
      expect(a2.couplingGroupId, b2.couplingGroupId);
      expect(a1.couplingGroupId, isNot(a2.couplingGroupId),
          reason: 'each slot is its own coupling group');
      await h.assertDbConsistent(tester);
    });
  });

  // ── H. Conflict-prediction visuals (mid-drag) ────────────────────────────
  group('H. Conflict-prediction visuals', () {
    testWidgets('H1 → would-be teacher conflict = person kind icon', (tester) async {
      await pumpWall(tester,
          klassen: klassen(),
          lehrer: lehrer(),
          faecher: faecher(),
          stunden: [
            st('stunde-01', 'klasse-3a', 1, 'lehrer-mu'),
            st('stunde-02', 'klasse-3b', 3, 'lehrer-mu'),
          ]);
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 1),
          to: klasseCell('klasse-3a', 1, 3));
      expect(find.byIcon(Icons.person), findsWidgets);
      await endDrag(tester, g);
    });

    testWidgets('H2 → would-be room conflict = meeting_room kind icon',
        (tester) async {
      await pumpWall(tester,
          klassen: klassen(),
          lehrer: lehrer(),
          faecher: faecher(),
          raeume: raeume(),
          stunden: [
            st('stunde-01', 'klasse-3a', 1, 'lehrer-mu', raum: 'raum-r101'),
            // same room booked by another klasse at the destination slot.
            st('stunde-02', 'klasse-3b', 3, 'lehrer-sc', raum: 'raum-r101'),
          ]);
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 1),
          to: klasseCell('klasse-3a', 1, 3));
      expect(find.byIcon(Icons.meeting_room), findsWidgets);
      await endDrag(tester, g);
    });

    // H3 (per-stripe conflict tinting) and H4 (settled partner pulse-flash) are
    // animated/per-pixel signals: H3's per-stripe `_StripeKindChip` and H4's
    // `_PartnerPulseGlow` (a repeating animation) don't have stable
    // widget-level assertions. The underlying predictions are exercised by
    // H1/H2/A14 and the `predictDropConflict` unit tests.
  });

  // ── I. Cross-preset consistency ──────────────────────────────────────────
  group('I. Cross-preset consistency', () {
    testWidgets('I1 → a Klassen-preset move is reflected in the Lehrer preset',
        (tester) async {
      final h = await pumpWall(tester,
          klassen: klassen(),
          lehrer: lehrer(),
          faecher: faecher(),
          stunden: [st('stunde-01', 'klasse-3a', 1, 'lehrer-mu')]);
      await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 1),
          to: klasseCell('klasse-3a', 1, 2));
      expect(h.model.stundeById('stunde-01')!.slot, 2);
      await tapToolbar(tester, 'Lehrer-Ansicht');
      // The moved stunde now renders in the lehrer-mu column at slot 2.
      expect(lehrerCell('lehrer-mu', 1, 2), findsOneWidget);
      expect(plaettchenFinder('stunde-01'), findsOneWidget);
      await h.assertDbConsistent(tester);
    });
  });
}
