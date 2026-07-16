import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/models/models.dart';

import 'wall_harness.dart';

// §10c — widget-level undo/redo wiring (keys reach the handler, toolbar
// button enabled-state, cross-preset repaint). Replay semantics themselves
// are proven at the model layer (undo_redo_test / undo_redo_extra_test).

/// Fire Ctrl+Z (or Ctrl+Shift+Z) through the test binding. The undo/redo it
/// triggers is a real write, so the keyZ-down (which the wall's global
/// `_handleEditingKey` acts on) is sent inside `runAsync`.
Future<void> ctrlZ(WidgetTester tester, {bool shift = false}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.runAsync(() async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyZ);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyZ);
  });
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await settleWall(tester);
}

void main() {
  setUpAll(() => SanityChecker.enabled = true);

  List<Klasse> klassen() => [
        Klasse(id: 'klasse-3a', name: '3a', color: 0xFF90CAF9),
        Klasse(id: 'klasse-3b', name: '3b', color: 0xFFA5D6A7),
      ];
  List<Lehrer> lehrer() => [
        Lehrer(id: 'lehrer-mu', name: 'Müller', shortName: 'MU', color: 0xFFEF9A9A, weeklyHours: 24),
      ];
  List<Fach> faecher() => [Fach(id: 'fach-mathe', name: 'Mathe', shortName: 'M')];
  Stunde solo() => Stunde(
      id: 'stunde-01', klasseId: 'klasse-3a', day: 1, slot: 1, teacherId: 'lehrer-mu', fachId: 'fach-mathe');

  Future<WallHarness> pump(WidgetTester tester) => pumpWall(
        tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [solo()],
      );

  testWidgets('UR-W1 Ctrl+Z reverts the last drag; Ctrl+Shift+Z re-applies it',
      (tester) async {
    final h = await pump(tester);
    await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 1),
        to: klasseCell('klasse-3a', 1, 2));
    expect(h.model.stundeById('stunde-01')!.slot, 2);

    await ctrlZ(tester);
    expect(h.model.stundeById('stunde-01')!.slot, 1, reason: 'Ctrl+Z undoes');

    await ctrlZ(tester, shift: true);
    expect(h.model.stundeById('stunde-01')!.slot, 2, reason: 'Ctrl+Shift+Z redoes');
    await h.assertDbConsistent(tester);
  });

  testWidgets('UR-W2 Ctrl+Z is a no-op while a text field is focused',
      (tester) async {
    final h = await pump(tester);
    await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 1),
        to: klasseCell('klasse-3a', 1, 2));
    expect(h.model.stundeById('stunde-01')!.slot, 2);

    // Focus the Lehrer-sidebar search field (an EditableText).
    await tapToolbar(tester, 'Lehrkräfte-Seitenleiste');
    await tester.tap(find.byType(TextField).first);
    await settleWall(tester);
    expect(find.byType(EditableText), findsWidgets, reason: 'a text field is mounted');

    await ctrlZ(tester);
    expect(h.model.stundeById('stunde-01')!.slot, 2,
        reason: 'text-field focus → wall undo suppressed');
    await h.assertDbConsistent(tester);
  });

  testWidgets('UR-W3 toolbar undo/redo track canUndo/canRedo and work',
      (tester) async {
    final h = await pump(tester);
    // Empty history → both disabled.
    expect(h.model.canUndo.value, isFalse);
    expect(h.model.canRedo.value, isFalse);

    await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 1),
        to: klasseCell('klasse-3a', 1, 2));
    expect(h.model.canUndo.value, isTrue, reason: 'enabled after an edit');

    // Tap the undo toolbar button.
    await tapAsync(tester, find.byTooltip('Rückgängig · Strg+Z'));
    expect(h.model.stundeById('stunde-01')!.slot, 1, reason: 'button undoes');
    expect(h.model.canRedo.value, isTrue);

    // Tap the redo toolbar button.
    await tapAsync(tester, find.byTooltip('Wiederholen · Strg+Umschalt+Z'));
    expect(h.model.stundeById('stunde-01')!.slot, 2, reason: 'button redoes');
    await h.assertDbConsistent(tester);
  });

  testWidgets('UR-W4 after undo the revert is reflected in another preset',
      (tester) async {
    final h = await pump(tester);
    await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 1),
        to: klasseCell('klasse-3a', 1, 2));
    await ctrlZ(tester);
    expect(h.model.stundeById('stunde-01')!.slot, 1);

    await tapToolbar(tester, 'Lehrer-Ansicht');
    // The reverted stunde renders at the lehrer column's slot 1, not slot 2.
    expect(
      find.descendant(
        of: lehrerCell('lehrer-mu', 1, 1),
        matching: plaettchenFinder('stunde-01'),
      ),
      findsOneWidget,
      reason: 'revert reflected in Lehrer preset',
    );
    expect(
      find.descendant(
        of: lehrerCell('lehrer-mu', 1, 2),
        matching: plaettchenFinder('stunde-01'),
      ),
      findsNothing,
    );
    await h.assertDbConsistent(tester);
  });
}
