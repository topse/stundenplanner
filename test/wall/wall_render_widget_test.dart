import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/wall/cell_key.dart';

import 'wall_harness.dart';

// kConflictColor is library-private in wall_screen.dart; mirror the literal
// (red.shade800) used by `_ConflictBadge` / `_ConflictBorder`.
const _conflictColor = Color(0xFFC62828);

void main() {
  setUpAll(() => SanityChecker.enabled = true);

  List<Klasse> klassen({String? raumK1}) => [
        Klasse(id: 'klasse-3a', name: '3a', color: 0xFF90CAF9, klassenRaumId: raumK1),
        Klasse(id: 'klasse-3b', name: '3b', color: 0xFFA5D6A7),
      ];
  List<Lehrer> lehrer() => [
        Lehrer(id: 'lehrer-mu', name: 'Müller', shortName: 'MU', color: 0xFFEF9A9A, weeklyHours: 24),
        Lehrer(id: 'lehrer-sc', name: 'Schmidt', shortName: 'SC', color: 0xFFCE93D8, weeklyHours: 24),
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

  // Finds the room TextSpan and returns its fontStyle (or null).
  FontStyle? roomFontStyle(WidgetTester tester) {
    for (final w in tester.widgetList<Text>(find.byType(Text))) {
      final span = w.textSpan;
      if (span == null) continue;
      if (!span.toPlainText().contains('R101')) continue;
      // Walk the spans for the "R R101" piece.
      FontStyle? found;
      span.visitChildren((s) {
        if (s is TextSpan && (s.text?.contains('R101') ?? false)) {
          found = s.style?.fontStyle;
          return false;
        }
        return true;
      });
      if (found != null) return found;
    }
    return null;
  }

  testWidgets('R1 renders teacher shortName, fach, explicit room', (tester) async {
    await pumpWall(tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        raeume: raeume(),
        stunden: [st('stunde-01', 'klasse-3a', 1, 'lehrer-mu', raum: 'raum-r101')]);
    expect(find.text('MU'), findsOneWidget);
    expect(find.textContaining('R101'), findsWidgets);
    expect(find.textContaining('M'), findsWidgets); // fach short name
    // Explicit room → NOT italic.
    expect(roomFontStyle(tester), FontStyle.normal);
  });

  testWidgets('R1b inherited (Klassenraum) room renders italic', (tester) async {
    await pumpWall(tester,
        klassen: klassen(raumK1: 'raum-r101'),
        lehrer: lehrer(),
        faecher: faecher(),
        raeume: raeume(),
        // No explicit raumId → effective room inherited from Klassenraum.
        stunden: [st('stunde-01', 'klasse-3a', 1, 'lehrer-mu')]);
    expect(find.textContaining('R101'), findsWidgets);
    expect(roomFontStyle(tester), FontStyle.italic);
  });

  testWidgets('R2 conflict border + badge render for a cross-klasse double-booking',
      (tester) async {
    final h = await pumpWall(tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [
          st('stunde-01', 'klasse-3a', 1, 'lehrer-mu'),
          st('stunde-02', 'klasse-3b', 1, 'lehrer-mu'),
        ]);
    expect(h.model.stundeHasTeacherConflict('stunde-01').value, isTrue);
    // The colliding teacher name is wrapped in a red `_ConflictBadge` container.
    final badge = find.byWidgetPredicate((w) =>
        w is Container &&
        w.decoration is BoxDecoration &&
        (w.decoration as BoxDecoration).color == _conflictColor);
    expect(badge, findsWidgets, reason: 'conflict badge rendered');
  });

  testWidgets('R3 coupling badge renders on a coupled cell, not a multi-teacher cell',
      (tester) async {
    await pumpWall(tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [
          // Coupled pair at slot 1.
          st('stunde-ca', 'klasse-3a', 1, 'lehrer-mu', cg: 'couple-01'),
          st('stunde-cb', 'klasse-3b', 1, 'lehrer-sc', cg: 'couple-01'),
          // Multi-teacher cell at slot 3 (no coupling).
          st('stunde-m1', 'klasse-3a', 3, 'lehrer-mu'),
          st('stunde-m2', 'klasse-3a', 3, 'lehrer-sc'),
        ]);
    // K1 badge on the coupled cells.
    expect(find.text('K1'), findsWidgets);
    // The multi-teacher cell at slot 3 carries no coupling badge — assert no
    // K-number is shown for a second group (only K1 exists).
    expect(find.text('K2'), findsNothing);
  });

  testWidgets('R4 empty-wall onboarding shows when no klassen exist',
      (tester) async {
    await pumpWall(tester, lehrer: lehrer(), faecher: faecher());
    expect(find.textContaining('Willkommen'), findsOneWidget);
  });

  testWidgets('R5 Paare-öffnen toggle expands a collapsed pair', (tester) async {
    await pumpWall(tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        slotsPerDay: 4,
        stunden: [
          st('stunde-p1', 'klasse-3a', 1, 'lehrer-mu'),
          st('stunde-p2', 'klasse-3a', 2, 'lehrer-mu'),
        ]);
    // Collapsed: the even cell (slot 2) is folded into the run anchor, so its
    // CellKey isn't rendered.
    expect(cellFinder(CellKey('klasse-3a', 1, 2)), findsNothing);
    await tapToolbar(tester, 'Paare öffnen / Kopplung einzeln ziehen · Leertaste');
    // Expanded: both slot cells render separately.
    expect(cellFinder(CellKey('klasse-3a', 1, 1)), findsOneWidget);
    expect(cellFinder(CellKey('klasse-3a', 1, 2)), findsOneWidget);
  });

  testWidgets('R5b preset buttons swap the layout', (tester) async {
    await pumpWall(tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [st('stunde-01', 'klasse-3a', 1, 'lehrer-mu')]);
    // Klassen preset: klasse cell exists, lehrer cell does not.
    expect(klasseCell('klasse-3a', 1, 1), findsOneWidget);
    expect(lehrerCell('lehrer-mu', 1, 1), findsNothing);
    await tapToolbar(tester, 'Lehrer-Ansicht');
    expect(lehrerCell('lehrer-mu', 1, 1), findsOneWidget);
  });

  testWidgets('R6 tapping an empty cell opens the teacher picker', (tester) async {
    await pumpWall(tester, klassen: klassen(), lehrer: lehrer(), faecher: faecher());
    await tester.tap(klasseCell('klasse-3a', 1, 1));
    await settleWall(tester);
    expect(find.text('Zuweisen'), findsOneWidget);
  });

  testWidgets('R6b touch-tapping a Plättchen opens the context menu',
      (tester) async {
    await pumpWall(tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [st('stunde-01', 'klasse-3a', 1, 'lehrer-mu')]);
    await tester.tap(plaettchenFinder('stunde-01'));
    await settleWall(tester);
    expect(find.text('Raum ändern'), findsOneWidget);
  });

  testWidgets('R7 Delete key removes the selected stunde', (tester) async {
    final h = await pumpWall(tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [st('stunde-01', 'klasse-3a', 1, 'lehrer-mu')]);
    await tapToolbar(tester, 'Auswählen · Shift gedrückt halten');
    await tester.tap(plaettchenFinder('stunde-01'));
    await settleWall(tester);
    await sendKeyAsync(tester, LogicalKeyboardKey.delete);
    expect(h.model.stundeById('stunde-01'), isNull);
    await h.assertDbConsistent(tester);
  });

  testWidgets('R7b Delete on a coupled member removes the whole group',
      (tester) async {
    final h = await pumpWall(tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [
          st('stunde-ca', 'klasse-3a', 1, 'lehrer-mu', cg: 'couple-01'),
          st('stunde-cb', 'klasse-3b', 1, 'lehrer-sc', cg: 'couple-01'),
        ]);
    await tapToolbar(tester, 'Auswählen · Shift gedrückt halten');
    await tester.tap(plaettchenFinder('stunde-ca'));
    await settleWall(tester);
    await sendKeyAsync(tester, LogicalKeyboardKey.delete);
    expect(h.model.stundeById('stunde-ca'), isNull);
    expect(h.model.stundeById('stunde-cb'), isNull, reason: 'group-atomic delete');
    await h.assertDbConsistent(tester);
  });

  testWidgets('R8 touch-menu on a coupled run offers Entkoppeln',
      (tester) async {
    // Touch has no hover affordance, so the context menu is the only uncouple
    // path — it must be reachable on a coupled double-height run too. (The
    // dissolve itself is covered deterministically by the `uncoupleAll` model
    // test; driving the menu *write* through the fake-async test clock is
    // unreliable, so here we only assert the entry is offered.)
    await pumpWall(tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [
          st('runcpl-a1', 'klasse-3a', 1, 'lehrer-mu', cg: 'cr-1'),
          st('runcpl-b1', 'klasse-3b', 1, 'lehrer-sc', cg: 'cr-1'),
          st('runcpl-a2', 'klasse-3a', 2, 'lehrer-mu', cg: 'cr-2'),
          st('runcpl-b2', 'klasse-3b', 2, 'lehrer-sc', cg: 'cr-2'),
        ]);
    await tester.tap(plaettchenFinder('runcpl-a1'));
    await settleWall(tester);
    expect(find.text('Entkoppeln'), findsOneWidget);
    // A coupled run is already coupled / multi-class — never offer add-teacher
    // or pair (coupling ⟂ multi-teacher).
    expect(find.text('Zweite Lehrkraft'), findsNothing);
    expect(find.text('Gekoppelten Partner…'), findsNothing);
  });

  testWidgets('R9 non-coupled double-height run menu offers add-teacher + pair',
      (tester) async {
    // A Doppelstunde (single-teacher run) can gain a 2nd teacher (both slots)
    // or be coupled to a partner class (both slots → a coupled run) — the menu
    // must offer both, matching a single-slot solo cell.
    await pumpWall(tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [
          st('dopp-a1', 'klasse-3a', 1, 'lehrer-mu'),
          st('dopp-a2', 'klasse-3a', 2, 'lehrer-mu'),
        ]);
    await tester.tap(plaettchenFinder('dopp-a1'));
    await settleWall(tester);
    expect(find.text('Zweite Lehrkraft'), findsOneWidget);
    expect(find.text('Gekoppelten Partner…'), findsOneWidget);
    // Not coupled → no uncouple entry.
    expect(find.text('Entkoppeln'), findsNothing);
  });

  testWidgets('R10 multi-teacher run menu offers neither add-teacher nor pair',
      (tester) async {
    // Two teachers in both slots (a multi-teacher Doppelstunde) — coupling ⟂
    // multi-teacher, and "Zweite Lehrkraft" is solo-only, so neither is offered.
    await pumpWall(tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [
          st('mt-a1', 'klasse-3a', 1, 'lehrer-mu'),
          st('mt-b1', 'klasse-3a', 1, 'lehrer-sc'),
          st('mt-a2', 'klasse-3a', 2, 'lehrer-mu'),
          st('mt-b2', 'klasse-3a', 2, 'lehrer-sc'),
        ]);
    await tester.tap(plaettchenFinder('mt-a1'));
    await settleWall(tester);
    expect(find.text('Beide Stunden löschen'), findsOneWidget,
        reason: 'multi-teacher run is group scope');
    expect(find.text('Zweite Lehrkraft'), findsNothing);
    expect(find.text('Gekoppelten Partner…'), findsNothing);
  });
}
