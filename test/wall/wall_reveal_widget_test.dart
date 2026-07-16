import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/models/models.dart';

import 'wall_harness.dart';

/// P1 — transient hidden-column reveal on hover. A full coupled / paired drag
/// over a valid slot temporarily appends the hidden partner klasse columns so
/// the planner can see the whole landing row; the reveal is cosmetic only
/// (the drop commits via the model regardless of which columns are rendered)
/// and collapses again on drop/cancel.
void main() {
  setUpAll(() => SanityChecker.enabled = true);

  List<Klasse> twoKlassen() => [
        Klasse(id: 'klasse-3a', name: '3a', color: 0xFF90CAF9),
        Klasse(id: 'klasse-3b', name: '3b', color: 0xFFA5D6A7),
      ];
  List<Lehrer> twoLehrer() => [
        Lehrer(id: 'lehrer-mu', name: 'Müller', shortName: 'MU', color: 0xFFEF9A9A, weeklyHours: 24),
        Lehrer(id: 'lehrer-sc', name: 'Schmidt', shortName: 'SC', color: 0xFFCE93D8, weeklyHours: 24),
      ];

  /// Hide klasse 3b by setting the Klassen filter to "show only 3a", driving
  /// the real toolbar Filter panel + multi-select dialog.
  Future<void> hide3b(WidgetTester tester) async {
    await tapToolbar(tester, 'Suchen und filtern');
    await tester.tap(find.text('Klassen anzeigen…'));
    await settleWall(tester);
    // Select only 3a inside the dialog (scoped so the wall's own '3a' header
    // doesn't make the finder ambiguous), then confirm.
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('3a')));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Bestätigen'));
    // Settle long enough for the dialog's dismiss transition to finish — its
    // own '3b' checkbox tile lingers a few frames otherwise.
    await settleWall(tester, frames: 24);
    expect(find.byType(AlertDialog), findsNothing);
  }

  testWidgets(
      'full coupled drag reveals the filter-hidden partner column, then '
      'collapses on drop', (tester) async {
    final h = await pumpWall(
      tester,
      klassen: twoKlassen(),
      lehrer: twoLehrer(),
      stunden: [
        Stunde(id: 'stunde-ca', klasseId: 'klasse-3a', day: 1, slot: 3, teacherId: 'lehrer-mu', couplingGroupId: 'couple-01'),
        Stunde(id: 'stunde-cb', klasseId: 'klasse-3b', day: 1, slot: 3, teacherId: 'lehrer-sc', couplingGroupId: 'couple-01'),
      ],
      slotsPerDay: 6,
    );

    // Both columns visible initially.
    expect(find.text('3b'), findsOneWidget);

    await hide3b(tester);
    expect(find.text('3b'), findsNothing, reason: '3b column now filtered out');

    // Begin a full coupled drag in 3a, hovering an empty slot → the hidden
    // partner klasse 3b is revealed as a transient appended column.
    final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 3),
        to: klasseCell('klasse-3a', 1, 5));
    await settleWall(tester);
    expect(find.text('3b'), findsOneWidget,
        reason: 'hidden partner column revealed while hovering a valid slot');

    // Drop commits the coupled move (the partner lands in the still-hidden 3b
    // via the model) and the reveal collapses again.
    await endDrag(tester, g);
    expect(find.text('3b'), findsNothing, reason: 'reveal cleared on drop');
    expect(h.model.stundeById('stunde-ca')!.slot, 5);
    expect(h.model.stundeById('stunde-cb')!.slot, 5,
        reason: 'partner moved despite its column being hidden');
    await h.assertDbConsistent(tester);
  });

  testWidgets(
      'solo drag onto a slot that conflicts with a hidden class reveals it',
      (tester) async {
    final h = await pumpWall(
      tester,
      klassen: twoKlassen(),
      lehrer: twoLehrer(),
      stunden: [
        // A solo plättchen to drag (teacher MU)…
        Stunde(id: 'stunde-drag', klasseId: 'klasse-3a', day: 1, slot: 3, teacherId: 'lehrer-mu'),
        // …and MU already booked in the (soon-hidden) 3b at slot 1, so dropping
        // the drag at 3a/slot 1 cross-klasse-collides on the teacher.
        Stunde(id: 'stunde-conf', klasseId: 'klasse-3b', day: 1, slot: 1, teacherId: 'lehrer-mu'),
      ],
      slotsPerDay: 6,
    );

    await hide3b(tester);
    expect(find.text('3b'), findsNothing);

    // Hover the conflicting slot → the hidden conflict-partner class 3b is
    // revealed so the planner can see what the slot collides with.
    final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 3),
        to: klasseCell('klasse-3a', 1, 1));
    await settleWall(tester);
    expect(find.text('3b'), findsOneWidget,
        reason: 'hidden conflicting class revealed on hover');

    await endDrag(tester, g);
    expect(find.text('3b'), findsNothing, reason: 'reveal cleared on drop');
    expect(h.model.stundeById('stunde-drag')!.slot, 1);
    await h.assertDbConsistent(tester);
  });

  testWidgets('a plain solo drag reveals nothing', (tester) async {
    await pumpWall(
      tester,
      klassen: twoKlassen(),
      lehrer: twoLehrer(),
      stunden: [
        Stunde(id: 'stunde-solo', klasseId: 'klasse-3a', day: 1, slot: 1, teacherId: 'lehrer-mu'),
      ],
      slotsPerDay: 6,
    );

    await hide3b(tester);
    expect(find.text('3b'), findsNothing);

    final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 1),
        to: klasseCell('klasse-3a', 1, 2));
    await settleWall(tester);
    expect(find.text('3b'), findsNothing,
        reason: 'a non-coupled, non-paired drag never reveals a column');
    await endDrag(tester, g);
    expect(find.text('3b'), findsNothing);
  });
}
