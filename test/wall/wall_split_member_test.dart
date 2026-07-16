// Split-mode ("Paare öffnen") member ops — THEMENSPEICHER item:
//   * A solo drag onto ONE partner of a coupled pair may replace/swap just
//     that partner; the incoming stunde adopts the coupling group, so the
//     partnership survives with the new teacher/fach/raum.
//   * A solo drag hovering a multi-teacher cell for [kMemberZoomDwell] zooms
//     the members out of the wall; each card carries member-scoped
//     tauschen/ersetzen zones.
// Both are gated on split mode (Space / "Paare öffnen") and on plain solo
// wall sessions; teacher duplication withholds the ops (grey, not red).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/screens/wall/wall_screen.dart'
    show kMemberZoomDwell;
import 'package:stundenplanner/wall/cell_key.dart';
import 'package:stundenplanner/wall/column_anchor.dart';
import 'package:stundenplanner/wall/drag_session.dart';
import 'package:stundenplanner/wall/drag_validation.dart';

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
        Lehrer(id: 'lehrer-ba', name: 'Bauer', shortName: 'BA', color: 0xFFB0BEC5, weeklyHours: 24),
      ];

  Stunde st(String id, String k, int slot, String t, {String? cg}) => Stunde(
        id: id,
        klasseId: k,
        day: 1,
        slot: slot,
        teacherId: t,
        fachId: null,
        couplingGroupId: cg,
      );

  // Couple MU(3a,slot3) / SC(3b,slot3) + a solo source in 3c slot1.
  List<Stunde> coupleAndSolo({String soloTeacher = 'lehrer-we'}) => [
        st('stunde-ca', 'klasse-3a', 3, 'lehrer-mu', cg: 'couple-01'),
        st('stunde-cb', 'klasse-3b', 3, 'lehrer-sc', cg: 'couple-01'),
        st('stunde-solo', 'klasse-3c', 1, soloTeacher),
      ];

  // Multi-teacher cell MU+SC (3a,slot3) + a solo source in 3c slot1.
  List<Stunde> groupAndSolo({String soloTeacher = 'lehrer-we'}) => [
        st('stunde-m1', 'klasse-3a', 3, 'lehrer-mu'),
        st('stunde-m2', 'klasse-3a', 3, 'lehrer-sc'),
        st('stunde-solo', 'klasse-3c', 1, soloTeacher),
      ];

  Future<WallHarness> pump(WidgetTester tester, List<Stunde> stunden) =>
      pumpWall(
        tester,
        klassen: klassen(),
        lehrer: lehrer(),
        stunden: stunden,
        slotsPerDay: 6,
      );

  Finder memberZone(String op, String stundeId) =>
      find.byKey(ValueKey('memberZoom:$op:$stundeId'));

  group('V. validation: split-mode member ops availability', () {
    testWidgets('V1 availableDropOpsAt: coupled target blocked ↔ member ops',
        (tester) async {
      final h = await pump(tester, coupleAndSolo());
      final solo = h.model.stundeById('stunde-solo')!;
      final target = CellKey('klasse-3a', 1, 3);
      final state = h.model.cellAt(target).value;
      final session = DragSession(
        stunde: solo,
        sourceAnchor: const KlasseAnchor('klasse-3c'),
        copyMode: false,
        partners: [solo],
      );
      // Split mode off → foreign couple blocks everything (unchanged).
      expect(
        availableDropOpsAt(
          model: h.model,
          session: session,
          target: target,
          state: state,
        ),
        isEmpty,
      );
      // Split mode on → member-scoped replace + swap.
      expect(
        availableDropOpsAt(
          model: h.model,
          session: session,
          target: target,
          state: state,
          splitModeActive: true,
        ),
        {DropOp.replace, DropOp.swap},
      );
      // Copy mode drops swap (a swap-copy has no clean semantic).
      final copySession = DragSession(
        stunde: solo,
        sourceAnchor: const KlasseAnchor('klasse-3c'),
        copyMode: true,
        partners: [solo],
      );
      expect(
        availableDropOpsAt(
          model: h.model,
          session: copySession,
          target: target,
          state: state,
          splitModeActive: true,
        ),
        {DropOp.replace},
      );
    });

    testWidgets(
        'V2 same-teacher guard: source teacher == remaining partner → withheld',
        (tester) async {
      // Solo teacher SC == the 3b partner's teacher. Replacing the 3a member
      // would leave the group {solo(SC), cb(SC)} — a same-teacher couple.
      final h = await pump(tester, coupleAndSolo(soloTeacher: 'lehrer-sc'));
      final solo = h.model.stundeById('stunde-solo')!;
      final target = CellKey('klasse-3a', 1, 3);
      final session = DragSession(
        stunde: solo,
        sourceAnchor: const KlasseAnchor('klasse-3c'),
        copyMode: false,
        partners: [solo],
      );
      expect(
        splitCoupledMemberOpTarget(
          h.model,
          session,
          target,
          splitModeActive: true,
        ),
        isNull,
      );
      expect(
        availableDropOpsAt(
          model: h.model,
          session: session,
          target: target,
          state: h.model.cellAt(target).value,
          splitModeActive: true,
        ),
        isEmpty,
      );
      // The multi-teacher guard mirrors it: replacing m2 (SC) is fine for an
      // SC source, replacing m1 (MU) would duplicate SC — checked in G-tests.
    });
  });

  group('P. split-mode ops on a coupled partner cell', () {
    testWidgets('P1 without split mode: coupled partner stays blocked (greyed)',
        (tester) async {
      final h = await pump(tester, coupleAndSolo());
      final target = klasseCell('klasse-3a', 1, 3);
      final g = await beginDrag(tester, klasseCell('klasse-3c', 1, 1),
          to: target);
      expectGreyed(tester, target);
      expect(find.byIcon(_swapIcon), findsNothing);
      expect(find.byIcon(_replaceIcon), findsNothing);
      await endDrag(tester, g);
      // Nothing changed.
      final solo = h.model.stundeById('stunde-solo')!;
      expect((solo.klasseId, solo.slot), ('klasse-3c', 1));
      expect(h.model.stundeById('stunde-ca')!.couplingGroupId, 'couple-01');
      await h.assertDbConsistent(tester);
    });

    testWidgets('P2 split mode: replace swaps the member INTO the partnership',
        (tester) async {
      final h = await pump(tester, coupleAndSolo());
      final target = klasseCell('klasse-3a', 1, 3);
      final g = await beginDrag(tester, klasseCell('klasse-3c', 1, 1),
          to: target, expand: true);
      // Member stripes: tauschen + ersetzen, no als 2. (coupling ⟂ multi-T).
      expect(find.byIcon(_swapIcon), findsOneWidget);
      expect(find.byIcon(_replaceIcon), findsOneWidget);
      expect(find.byIcon(_pairIcon), findsNothing);
      await g.moveTo(stripeCenter(tester, target, 1, 2)); // ersetzen
      await tester.pump();
      await endDrag(tester, g, expand: true);

      expect(h.model.stundeById('stunde-ca'), isNull,
          reason: 'replaced member deleted');
      final solo = h.model.stundeById('stunde-solo')!;
      expect((solo.klasseId, solo.day, solo.slot), ('klasse-3a', 1, 3));
      expect(solo.couplingGroupId, 'couple-01',
          reason: 'incoming stunde adopts the group — partnership survives');
      final cb = h.model.stundeById('stunde-cb')!;
      expect((cb.klasseId, cb.slot, cb.couplingGroupId),
          ('klasse-3b', 3, 'couple-01'));
      await h.assertDbConsistent(tester);

      // One undo restores the whole gesture.
      await tester.runAsync(() async {
        await h.model.undo();
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await settleWall(tester);
      expect(h.model.stundeById('stunde-ca')!.couplingGroupId, 'couple-01');
      final soloBack = h.model.stundeById('stunde-solo')!;
      expect((soloBack.klasseId, soloBack.slot), ('klasse-3c', 1));
      expect(soloBack.couplingGroupId, isNull);
      await h.assertDbConsistent(tester);
    });

    testWidgets('P3 split mode: swap — member leaves group, source joins it',
        (tester) async {
      final h = await pump(tester, coupleAndSolo());
      final target = klasseCell('klasse-3a', 1, 3);
      final g = await beginDrag(tester, klasseCell('klasse-3c', 1, 1),
          to: target, expand: true);
      await g.moveTo(stripeCenter(tester, target, 0, 2)); // tauschen
      await tester.pump();
      await endDrag(tester, g, expand: true);

      final ca = h.model.stundeById('stunde-ca')!;
      expect((ca.klasseId, ca.day, ca.slot), ('klasse-3c', 1, 1),
          reason: 'swapped-out member lands at the source cell');
      expect(ca.couplingGroupId, isNull, reason: 'it left the partnership');
      final solo = h.model.stundeById('stunde-solo')!;
      expect((solo.klasseId, solo.slot), ('klasse-3a', 3));
      expect(solo.couplingGroupId, 'couple-01');
      expect(h.model.stundeById('stunde-cb')!.couplingGroupId, 'couple-01');
      await h.assertDbConsistent(tester);
    });

    testWidgets('P4 split mode + same-teacher: withheld (greyed, no stripes)',
        (tester) async {
      final h = await pump(tester, coupleAndSolo(soloTeacher: 'lehrer-sc'));
      final target = klasseCell('klasse-3a', 1, 3);
      final g = await beginDrag(tester, klasseCell('klasse-3c', 1, 1),
          to: target, expand: true);
      expectGreyed(tester, target);
      expect(find.byIcon(_swapIcon), findsNothing);
      expect(find.byIcon(_replaceIcon), findsNothing);
      await endDrag(tester, g, expand: true);
      final solo = h.model.stundeById('stunde-solo')!;
      expect((solo.klasseId, solo.slot), ('klasse-3c', 1));
      await h.assertDbConsistent(tester);
    });
  });

  group('P-sidebar. sidebar drags get the same member ops (minus tauschen)', () {
    testWidgets(
        'P5 sidebar → coupled partner: ersetzen only; new stunde adopts group',
        (tester) async {
      final h = await pump(tester, [
        st('stunde-ca', 'klasse-3a', 3, 'lehrer-mu', cg: 'couple-01'),
        st('stunde-cb', 'klasse-3b', 3, 'lehrer-sc', cg: 'couple-01'),
      ]);
      await tapToolbar(tester, 'Lehrkräfte-Seitenleiste');
      final target = klasseCell('klasse-3a', 1, 3);
      final g = await beginDrag(tester, find.text('Weber'),
          to: target, expand: true);
      // The sweep from the sidebar crosses the coupled partner's cell (3b,
      // same row), whose own member strip clears via the deferred post-frame
      // mechanism — give it a repaint frame before counting icons.
      await settleWall(tester);
      expect(find.byIcon(_replaceIcon), findsOneWidget);
      expect(find.byIcon(_swapIcon), findsNothing,
          reason: 'sidebar has no source cell to swap with');
      expect(find.byIcon(_pairIcon), findsNothing,
          reason: 'als 2. stays withheld on coupled cells');
      // Single stripe spans the whole cell → releasing at center commits it.
      await endDrag(tester, g, expand: true);

      expect(h.model.stundeById('stunde-ca'), isNull);
      final cell = h.model.cellAt(CellKey('klasse-3a', 1, 3)).value.stunden;
      expect(cell, hasLength(1));
      expect(cell.first.teacherId, 'lehrer-we');
      expect(cell.first.couplingGroupId, 'couple-01',
          reason: 'created stunde adopts the partnership');
      expect(h.model.stundeById('stunde-cb')!.couplingGroupId, 'couple-01');
      await h.assertDbConsistent(tester);
    });

    testWidgets('P6 sidebar without split mode: coupled partner stays blocked',
        (tester) async {
      final h = await pump(tester, [
        st('stunde-ca', 'klasse-3a', 3, 'lehrer-mu', cg: 'couple-01'),
        st('stunde-cb', 'klasse-3b', 3, 'lehrer-sc', cg: 'couple-01'),
      ]);
      await tapToolbar(tester, 'Lehrkräfte-Seitenleiste');
      final g = await beginDrag(tester, find.text('Weber'),
          to: klasseCell('klasse-3a', 1, 3)); // no expand
      expect(find.byIcon(_replaceIcon), findsNothing);
      await endDrag(tester, g);
      expect(h.model.stundeById('stunde-ca'), isNotNull);
      await h.assertDbConsistent(tester);
    });
  });

  group('G. member-zoom overlay on a multi-teacher cell', () {
    testWidgets('G1 dwell opens the overlay; replace hits ONE member only',
        (tester) async {
      final h = await pump(tester, groupAndSolo());
      final target = klasseCell('klasse-3a', 1, 3);
      final g = await beginDrag(tester, klasseCell('klasse-3c', 1, 1),
          to: target, expand: true);
      // Before the dwell: no member cards.
      expect(memberZone('replace', 'stunde-m2'), findsNothing);
      await tester.pump(kMemberZoomDwell + const Duration(milliseconds: 50));
      await settleWall(tester);
      expect(memberZone('replace', 'stunde-m1'), findsOneWidget);
      expect(memberZone('replace', 'stunde-m2'), findsOneWidget);
      expect(memberZone('swap', 'stunde-m1'), findsOneWidget);

      await g.moveTo(tester.getCenter(memberZone('replace', 'stunde-m2')));
      await tester.pump();
      await endDrag(tester, g, expand: true);

      expect(h.model.stundeById('stunde-m2'), isNull,
          reason: 'targeted member replaced');
      expect(h.model.stundeById('stunde-m1'), isNotNull,
          reason: 'other member untouched');
      final solo = h.model.stundeById('stunde-solo')!;
      expect((solo.klasseId, solo.day, solo.slot), ('klasse-3a', 1, 3));
      final cell = h.model.cellAt(CellKey('klasse-3a', 1, 3)).value;
      expect(cell.stunden.length, 2, reason: 'still a two-teacher cell');
      await h.assertDbConsistent(tester);
    });

    testWidgets('G2 overlay swap: member ↔ source cell', (tester) async {
      final h = await pump(tester, groupAndSolo());
      final target = klasseCell('klasse-3a', 1, 3);
      final g = await beginDrag(tester, klasseCell('klasse-3c', 1, 1),
          to: target, expand: true);
      await tester.pump(kMemberZoomDwell + const Duration(milliseconds: 50));
      await settleWall(tester);
      await g.moveTo(tester.getCenter(memberZone('swap', 'stunde-m1')));
      await tester.pump();
      await endDrag(tester, g, expand: true);

      final m1 = h.model.stundeById('stunde-m1')!;
      expect((m1.klasseId, m1.day, m1.slot), ('klasse-3c', 1, 1),
          reason: 'swapped-out member lands at the source cell');
      final solo = h.model.stundeById('stunde-solo')!;
      expect((solo.klasseId, solo.slot), ('klasse-3a', 3));
      expect(h.model.stundeById('stunde-m2')!.klasseId, 'klasse-3a');
      await h.assertDbConsistent(tester);
    });

    testWidgets('G3 leaving the zone reintegrates (overlay disappears, no-op)',
        (tester) async {
      final h = await pump(tester, groupAndSolo());
      final target = klasseCell('klasse-3a', 1, 3);
      final g = await beginDrag(tester, klasseCell('klasse-3c', 1, 1),
          to: target, expand: true);
      await tester.pump(kMemberZoomDwell + const Duration(milliseconds: 50));
      await settleWall(tester);
      expect(memberZone('replace', 'stunde-m1'), findsOneWidget);

      // Leave the whole zone → reverse zoom, then removal.
      await g.moveTo(tester.getCenter(klasseCell('klasse-3c', 1, 5)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await settleWall(tester);
      expect(memberZone('replace', 'stunde-m1'), findsNothing,
          reason: 'cards reintegrated after leaving the zone');

      await endDrag(tester, g, expand: true);
      // The drop landed on the empty cell under the pointer = plain move.
      final solo = h.model.stundeById('stunde-solo')!;
      expect((solo.klasseId, solo.slot), ('klasse-3c', 5));
      expect(h.model.stundeById('stunde-m1')!.slot, 3);
      expect(h.model.stundeById('stunde-m2')!.slot, 3);
      await h.assertDbConsistent(tester);
    });

    testWidgets(
        'G4 member whose replace would duplicate a teacher renders blocked',
        (tester) async {
      // Source teacher MU: replacing m2 (SC) would leave m1(MU) + solo(MU).
      // So m2's card is blocked; m1's card (the MU member itself) is active.
      final h = await pump(tester, groupAndSolo(soloTeacher: 'lehrer-mu'));
      final target = klasseCell('klasse-3a', 1, 3);
      final g = await beginDrag(tester, klasseCell('klasse-3c', 1, 1),
          to: target, expand: true);
      await tester.pump(kMemberZoomDwell + const Duration(milliseconds: 50));
      await settleWall(tester);
      expect(memberZone('replace', 'stunde-m1'), findsOneWidget);
      expect(memberZone('replace', 'stunde-m2'), findsNothing,
          reason: 'blocked member renders no zones');

      await g.moveTo(tester.getCenter(memberZone('replace', 'stunde-m1')));
      await tester.pump();
      await endDrag(tester, g, expand: true);
      expect(h.model.stundeById('stunde-m1'), isNull);
      final solo = h.model.stundeById('stunde-solo')!;
      expect((solo.klasseId, solo.slot), ('klasse-3a', 3));
      expect(h.model.stundeById('stunde-m2')!.klasseId, 'klasse-3a');
      await h.assertDbConsistent(tester);
    });

    testWidgets(
        'G6 moving the drag BETWEEN cards (across the gap) keeps the overlay',
        (tester) async {
      // Regression: crossing a card boundary changes the avatar's entered-
      // target list, which makes Flutter re-fire didLeave on the backdrop —
      // an onLeave-based dismissal closed the overlay while the user was
      // still choosing a member. The overlay must survive zone → gap → zone.
      final h = await pump(tester, groupAndSolo());
      final target = klasseCell('klasse-3a', 1, 3);
      final g = await beginDrag(tester, klasseCell('klasse-3c', 1, 1),
          to: target, expand: true);
      await tester.pump(kMemberZoomDwell + const Duration(milliseconds: 50));
      await settleWall(tester);

      // Enter the first card's zone…
      await g.moveTo(tester.getCenter(memberZone('replace', 'stunde-m1')));
      await tester.pump();
      // …cross the gap between the cards in small steps…
      final from = tester.getCenter(memberZone('replace', 'stunde-m1'));
      final to = tester.getCenter(memberZone('swap', 'stunde-m2'));
      const steps = 6;
      for (var i = 1; i <= steps; i++) {
        await g.moveTo(Offset.lerp(from, to, i / steps)!);
        await tester.pump();
      }
      await settleWall(tester);
      expect(memberZone('swap', 'stunde-m2'), findsOneWidget,
          reason: 'overlay must survive moving between the cards');

      // …and commit on the second card.
      await g.moveTo(tester.getCenter(memberZone('replace', 'stunde-m2')));
      await tester.pump();
      await endDrag(tester, g, expand: true);
      expect(h.model.stundeById('stunde-m2'), isNull);
      expect(h.model.stundeById('stunde-m1'), isNotNull);
      final solo = h.model.stundeById('stunde-solo')!;
      expect((solo.klasseId, solo.slot), ('klasse-3a', 3));
      await h.assertDbConsistent(tester);
    });

    testWidgets(
        'G7 sidebar drag: overlay opens too, cards show replace-only zones',
        (tester) async {
      final h = await pump(tester, [
        st('stunde-m1', 'klasse-3a', 3, 'lehrer-mu'),
        st('stunde-m2', 'klasse-3a', 3, 'lehrer-sc'),
      ]);
      await tapToolbar(tester, 'Lehrkräfte-Seitenleiste');
      final target = klasseCell('klasse-3a', 1, 3);
      final g = await beginDrag(tester, find.text('Weber'),
          to: target, expand: true);
      await tester.pump(kMemberZoomDwell + const Duration(milliseconds: 50));
      await settleWall(tester);
      expect(memberZone('replace', 'stunde-m1'), findsOneWidget);
      expect(memberZone('replace', 'stunde-m2'), findsOneWidget);
      expect(memberZone('swap', 'stunde-m1'), findsNothing,
          reason: 'sidebar has no source cell to swap with');

      await g.moveTo(tester.getCenter(memberZone('replace', 'stunde-m2')));
      await tester.pump();
      await endDrag(tester, g, expand: true);

      expect(h.model.stundeById('stunde-m2'), isNull);
      final cell = h.model.cellAt(CellKey('klasse-3a', 1, 3)).value.stunden;
      expect(cell, hasLength(2));
      expect(
        cell.map((s) => s.teacherId),
        containsAll(['lehrer-mu', 'lehrer-we']),
      );
      await h.assertDbConsistent(tester);
    });

    testWidgets('G5 without split mode: no overlay after dwell',
        (tester) async {
      await pump(tester, groupAndSolo());
      final target = klasseCell('klasse-3a', 1, 3);
      final g = await beginDrag(tester, klasseCell('klasse-3c', 1, 1),
          to: target); // no expand
      await tester.pump(kMemberZoomDwell + const Duration(milliseconds: 50));
      await settleWall(tester);
      expect(memberZone('replace', 'stunde-m1'), findsNothing);
      await endDrag(tester, g);
    });
  });
}
