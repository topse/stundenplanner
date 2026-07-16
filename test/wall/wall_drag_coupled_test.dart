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

  // A 2-member couple A(k1,slot3) / B(k2,slot3). Returns the seed list, plus
  // [extra] appended.
  List<Stunde> couple({List<Stunde> extra = const []}) => [
        st('stunde-ca', 'klasse-3a', 3, 'lehrer-mu', cg: 'couple-01'),
        st('stunde-cb', 'klasse-3b', 3, 'lehrer-sc', cg: 'couple-01'),
        ...extra,
      ];

  Future<WallHarness> pump(WidgetTester tester, List<Stunde> stunden) => pumpWall(
        tester,
        klassen: klassen(),
        lehrer: lehrer(),
        stunden: stunden,
        slotsPerDay: 6,
      );

  group('B. Coupled (full) drag', () {
    testWidgets('B1 → all destinations empty = move (both shift, same slot)',
        (tester) async {
      final h = await pump(tester, couple());
      await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 3),
          to: klasseCell('klasse-3a', 1, 5));
      final a = h.model.stundeById('stunde-ca')!;
      final b = h.model.stundeById('stunde-cb')!;
      expect((a.klasseId, a.slot), ('klasse-3a', 5));
      expect((b.klasseId, b.slot), ('klasse-3b', 5), reason: 'partner shifted too');
      expect(a.couplingGroupId, 'couple-01');
      expect(b.couplingGroupId, 'couple-01');
      await h.assertDbConsistent(tester);
    });

    testWidgets('B2 → ≥1 destination occupied = replace/swap stripes (no als 2.)',
        (tester) async {
      await pump(tester, couple(extra: [st('stunde-x1', 'klasse-3a', 5, 'lehrer-we')]));
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 3),
          to: klasseCell('klasse-3a', 1, 5));
      expect(find.byIcon(_swapIcon), findsOneWidget);
      expect(find.byIcon(_replaceIcon), findsOneWidget);
      expect(find.byIcon(_pairIcon), findsNothing, reason: 'no als 2. for coupled');
      await endDrag(tester, g);
    });

    testWidgets('B3 → replace → every dest cleared, couple moved', (tester) async {
      final h = await pump(tester, couple(extra: [
        st('stunde-x1', 'klasse-3a', 5, 'lehrer-we'),
        st('stunde-y1', 'klasse-3b', 5, 'lehrer-ba'),
      ]));
      final target = klasseCell('klasse-3a', 1, 5);
      // _CoupledDropStripes order [tauschen, ersetzen] → replace = index 1/2.
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 3),
          toLocation: stripeCenter(tester, target, 1, 2));
      await endDrag(tester, g);
      expect(h.model.stundeById('stunde-x1'), isNull);
      expect(h.model.stundeById('stunde-y1'), isNull);
      expect(h.model.stundeById('stunde-ca')!.slot, 5);
      expect(h.model.stundeById('stunde-cb')!.slot, 5);
      await h.assertDbConsistent(tester);
    });

    testWidgets('B4 → swap → each dest content sent to couple old slots',
        (tester) async {
      final h = await pump(tester, couple(extra: [
        st('stunde-x1', 'klasse-3a', 5, 'lehrer-we'),
        st('stunde-y1', 'klasse-3b', 5, 'lehrer-ba'),
      ]));
      final target = klasseCell('klasse-3a', 1, 5);
      // swap = index 0/2.
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 3),
          toLocation: stripeCenter(tester, target, 0, 2));
      await endDrag(tester, g);
      expect(h.model.stundeById('stunde-ca')!.slot, 5);
      expect(h.model.stundeById('stunde-cb')!.slot, 5);
      expect(h.model.stundeById('stunde-x1')!.slot, 3, reason: 'displaced to old slot');
      expect(h.model.stundeById('stunde-y1')!.slot, 3);
      await h.assertDbConsistent(tester);
    });

    testWidgets('B5 → dest holds fully-contained foreign couple = clean swap',
        (tester) async {
      final h = await pump(tester, couple(extra: [
        st('stunde-x1', 'klasse-3a', 5, 'lehrer-we', cg: 'couple-02'),
        st('stunde-y1', 'klasse-3b', 5, 'lehrer-ba', cg: 'couple-02'),
      ]));
      final target = klasseCell('klasse-3a', 1, 5);
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 3),
          toLocation: stripeCenter(tester, target, 0, 2)); // swap
      await endDrag(tester, g);
      expect(h.model.stundeById('stunde-ca')!.slot, 5);
      expect(h.model.stundeById('stunde-cb')!.slot, 5);
      expect(h.model.stundeById('stunde-x1')!.slot, 3);
      expect(h.model.stundeById('stunde-y1')!.slot, 3);
      // Both couples still well-formed.
      expect(h.model.couplingPartnersOf('stunde-ca'), {'stunde-ca', 'stunde-cb'});
      expect(h.model.couplingPartnersOf('stunde-x1'), {'stunde-x1', 'stunde-y1'});
      await h.assertDbConsistent(tester);
    });

    testWidgets('B6 → foreign couple escapes to another klasse = blocked',
        (tester) async {
      final h = await pump(tester, couple(extra: [
        st('stunde-x1', 'klasse-3a', 5, 'lehrer-we', cg: 'couple-02'),
        st('stunde-z1', 'klasse-3c', 5, 'lehrer-ba', cg: 'couple-02'),
      ]));
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 3),
          to: klasseCell('klasse-3a', 1, 5));
      expectGreyed(tester, klasseCell('klasse-3a', 1, 5));
      await endDrag(tester, g);
      // Blocked → couple unchanged, foreign couple unchanged.
      expect(h.model.stundeById('stunde-ca')!.slot, 3, reason: 'no-op');
      expect(h.model.stundeById('stunde-x1')!.slot, 5);
      await h.assertDbConsistent(tester);
    });

    testWidgets('B7 → different klasse target = blocked', (tester) async {
      final h = await pump(tester, couple());
      // Drop the k1 member onto a k3 cell — coupled move can't change klasse.
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 3),
          to: klasseCell('klasse-3c', 1, 5));
      expectGreyed(tester, klasseCell('klasse-3c', 1, 5));
      await endDrag(tester, g);
      expect(h.model.stundeById('stunde-ca')!.klasseId, 'klasse-3a',
          reason: 'klasse unchanged (no-op)');
      expect(h.model.stundeById('stunde-ca')!.slot, 3);
      await h.assertDbConsistent(tester);
    });

    // B8 (out of grid) has no on-wall drop target to aim at — slot+1 beyond
    // numSlots renders no cell — so it's exercised by the model unit test
    // `coupledDropModeAt: out of grid → invalid` (timetable_data_model_test).

    testWidgets('B9 → als 2. never offered for a coupled source', (tester) async {
      // Occupied destination so stripes show; assert no pair stripe.
      await pump(tester, couple(extra: [st('stunde-x1', 'klasse-3a', 5, 'lehrer-we')]));
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 3),
          to: klasseCell('klasse-3a', 1, 5));
      expect(find.byIcon(_pairIcon), findsNothing);
      await endDrag(tester, g);
    });

    testWidgets('B10 → Lehrer target = rejected', (tester) async {
      final h = await pump(tester, couple());
      await tapToolbar(tester, 'Lehrer-Ansicht');
      // The k1 member sits in the lehrer-mu column at (1,3); try to drop it on
      // an occupied lehrer cell (partner B) — coupled on non-klasse is rejected.
      final g = await beginDrag(tester, lehrerCell('lehrer-mu', 1, 3),
          to: lehrerCell('lehrer-sc', 1, 3));
      expectGreyed(tester, lehrerCell('lehrer-sc', 1, 3));
      await endDrag(tester, g);
      expect(h.model.stundeById('stunde-ca')!.teacherId, 'lehrer-mu',
          reason: 'no-op on non-klasse target');
      await h.assertDbConsistent(tester);
    });

    testWidgets('B11 → trash = whole group deleted', (tester) async {
      final h = await pump(tester, couple());
      await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 3),
          toLocation: h.outsidePoint);
      expect(h.model.stundeById('stunde-ca'), isNull);
      expect(h.model.stundeById('stunde-cb'), isNull, reason: 'partner deleted too');
      await h.assertDbConsistent(tester);
    });

    // B12 (feedback shows both partner cards at their class columns) is a
    // pure-visual overlay assertion on private `_DragFeedback` cards in the
    // Overlay; covered structurally by the coupled-move tests above (which
    // require both partners to travel). Not re-asserted at the pixel level.

    testWidgets(
        'B13 → full coupled drag dims every column outside the couple',
        (tester) async {
      final h = await pump(tester, couple());

      double dimOpacity(String klasseId) => tester
          .widget<AnimatedOpacity>(find.byKey(ValueKey('columnDim:$klasseId')))
          .opacity;

      // Settled wall: no column is dimmed.
      for (final k in ['klasse-3a', 'klasse-3b', 'klasse-3c']) {
        expect(dimOpacity(k), 0.0, reason: 'no dim without a drag ($k)');
      }

      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 3),
          to: klasseCell('klasse-3a', 1, 5));
      // The couple's own klassen stay alive; the uninvolved column greys.
      expect(dimOpacity('klasse-3a'), 0.0, reason: 'source klasse stays live');
      expect(dimOpacity('klasse-3b'), 0.0, reason: 'partner klasse stays live');
      expect(dimOpacity('klasse-3c'), 1.0, reason: 'uninvolved column dims');
      await endDrag(tester, g);

      // Drag end clears the dim; the move itself still committed.
      expect(dimOpacity('klasse-3c'), 0.0);
      expect(h.model.stundeById('stunde-ca')!.slot, 5);
      await h.assertDbConsistent(tester);
    });

    testWidgets('B13b → split drag ("Paare öffnen") keeps the wall live',
        (tester) async {
      await pump(tester, couple());
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 3),
          to: klasseCell('klasse-3c', 1, 3), expand: true);
      final dim = tester.widget<AnimatedOpacity>(
          find.byKey(const ValueKey('columnDim:klasse-3c')));
      expect(dim.opacity, 0.0,
          reason: 'split moves horizontally — other klassen must stay live');
      await endDrag(tester, g, expand: true);
    });
  });

  group('C. Coupled split drag (Paare öffnen)', () {
    testWidgets('C1 → empty other-klasse same-slot = one member moves, stays valid',
        (tester) async {
      final h = await pump(tester, couple());
      await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 3),
          to: klasseCell('klasse-3c', 1, 3), expand: true);
      final a = h.model.stundeById('stunde-ca')!;
      expect(a.klasseId, 'klasse-3c', reason: 'only this member changed klasse');
      expect(a.slot, 3, reason: 'split never changes slot');
      expect(a.couplingGroupId, 'couple-01', reason: 'still coupled');
      expect(h.model.stundeById('stunde-cb')!.klasseId, 'klasse-3b',
          reason: 'partner untouched');
      await h.assertDbConsistent(tester);
    });

    testWidgets('C2 → different slot = blocked', (tester) async {
      final h = await pump(tester, couple());
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 3),
          to: klasseCell('klasse-3c', 1, 5), expand: true);
      expectGreyed(tester, klasseCell('klasse-3c', 1, 5));
      await endDrag(tester, g, expand: true);
      expect(h.model.stundeById('stunde-ca')!.klasseId, 'klasse-3a',
          reason: 'no-op');
      await h.assertDbConsistent(tester);
    });

    testWidgets('C3 → target klasse already a group member = blocked',
        (tester) async {
      final h = await pump(tester, couple());
      // k2 hosts the partner (member of the same group) at slot 3.
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 3),
          to: klasseCell('klasse-3b', 1, 3), expand: true);
      expectGreyed(tester, klasseCell('klasse-3b', 1, 3));
      await endDrag(tester, g, expand: true);
      expect(h.model.stundeById('stunde-ca')!.klasseId, 'klasse-3a',
          reason: 'no-op');
      await h.assertDbConsistent(tester);
    });

    testWidgets('C4 → occupied target = blocked (split lands on empty only)',
        (tester) async {
      final h = await pump(tester, couple(extra: [st('stunde-o1', 'klasse-3c', 3, 'lehrer-we')]));
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 3),
          to: klasseCell('klasse-3c', 1, 3), expand: true);
      expectGreyed(tester, klasseCell('klasse-3c', 1, 3));
      await endDrag(tester, g, expand: true);
      expect(h.model.stundeById('stunde-ca')!.klasseId, 'klasse-3a',
          reason: 'no-op (target occupied)');
      await h.assertDbConsistent(tester);
    });

    testWidgets('C5 → split + CTRL copy = adds a 3rd member', (tester) async {
      final h = await pump(tester, couple());
      await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 3),
          to: klasseCell('klasse-3c', 1, 3), expand: true, copy: true);
      // Original two stay; a new member was created at k3, same group.
      expect(h.model.stundeById('stunde-ca')!.klasseId, 'klasse-3a');
      final k3 = h.model.cellAt(CellKey('klasse-3c', 1, 3)).value.stunden;
      expect(k3, hasLength(1));
      expect(k3.first.couplingGroupId, 'couple-01');
      expect(h.model.couplingPartnersOf('stunde-ca'), hasLength(3));
      await h.assertDbConsistent(tester);
    });

    testWidgets('C6 → trash: deletes only that member, lone survivor uncoupled',
        (tester) async {
      final h = await pump(tester, couple());
      await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 3),
          toLocation: h.outsidePoint, expand: true);
      expect(h.model.stundeById('stunde-ca'), isNull, reason: 'only this member');
      final b = h.model.stundeById('stunde-cb')!;
      expect(b.couplingGroupId, isNull, reason: 'lone survivor uncoupled');
      await h.assertDbConsistent(tester);
    });

    testWidgets('C6b → trash on a 3-way: remaining two stay coupled',
        (tester) async {
      final h = await pump(tester, couple(extra: [
        st('stunde-cc', 'klasse-3c', 3, 'lehrer-we', cg: 'couple-01'),
      ]));
      await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 3),
          toLocation: h.outsidePoint, expand: true);
      expect(h.model.stundeById('stunde-ca'), isNull);
      expect(h.model.stundeById('stunde-cb')!.couplingGroupId, 'couple-01');
      expect(h.model.stundeById('stunde-cc')!.couplingGroupId, 'couple-01');
      await h.assertDbConsistent(tester);
    });

    // C7 (feedback shows a single card) is a pure-visual overlay assertion;
    // the single-member travel is verified by C1/C5/C6 above.
  });

  group('F. Coupled run (double-height)', () {
    // Symmetric coupled pairs in consecutive slots 1+2 across 3a + 3b → each
    // column collapses to a double-height run (one coupling group per slot).
    List<Stunde> coupledRun({List<Stunde> extra = const []}) => [
          st('ra1', 'klasse-3a', 1, 'lehrer-mu', cg: 'cr-1'),
          st('rb1', 'klasse-3b', 1, 'lehrer-sc', cg: 'cr-1'),
          st('ra2', 'klasse-3a', 2, 'lehrer-mu', cg: 'cr-2'),
          st('rb2', 'klasse-3b', 2, 'lehrer-sc', cg: 'cr-2'),
          ...extra,
        ];

    testWidgets('F1 → move shifts all 4 members; both groups survive',
        (tester) async {
      final h = await pump(tester, coupledRun());
      // Drag the run (anchored at slot 1) down to slot 3 — all empty → move.
      // That this moves ra2/rb2 too (not just group cr-1) proves the slots
      // collapsed into one coupled run drag.
      await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 1),
          to: klasseCell('klasse-3a', 1, 3));
      expect(h.model.stundeById('ra1')!.slot, 3);
      expect(h.model.stundeById('rb1')!.slot, 3);
      expect(h.model.stundeById('ra2')!.slot, 4);
      expect(h.model.stundeById('rb2')!.slot, 4);
      expect(h.model.stundeById('ra1')!.couplingGroupId, 'cr-1');
      expect(h.model.stundeById('ra2')!.couplingGroupId, 'cr-2');
      expect(h.model.stundeById('ra1')!.klasseId, 'klasse-3a');
      await h.assertDbConsistent(tester);
    });

    testWidgets('F2 → occupied destination shows replace/swap (no als 2.)',
        (tester) async {
      // Occupy 3a slot 3 so dropping the run at slot 3 has an occupied dest →
      // replaceSwap stripes on the (single, occupied) landing cell.
      await pump(tester,
          coupledRun(extra: [st('occ', 'klasse-3a', 3, 'lehrer-we')]));
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 1),
          to: klasseCell('klasse-3a', 1, 3));
      expect(find.byIcon(_swapIcon), findsOneWidget);
      expect(find.byIcon(_replaceIcon), findsOneWidget);
      expect(find.byIcon(_pairIcon), findsNothing,
          reason: 'als 2. is never offered for a coupled drag');
      await endDrag(tester, g);
    });
  });
}
