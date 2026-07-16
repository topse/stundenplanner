import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/widgets/class_sidebar.dart';
import 'package:stundenplanner/widgets/preplan_matrix_dialog.dart';
import 'package:stundenplanner/widgets/wall_viewport.dart';

import 'test_log.dart';
import 'wall_harness.dart';

void main() {
  logProcessStart('preplan_matrix_widget_test');
  enableTestLogging();

  List<Klasse> klassen() => [
        Klasse(id: 'klasse-aa', name: '10a', color: 0xFF90CAF9),
        Klasse(id: 'klasse-bb', name: '10b', color: 0xFFA5D6A7),
      ];
  List<Lehrer> lehrer() => [
        Lehrer(id: 'lehrer-mu', name: 'Müller', shortName: 'MU', color: 0xFFEF9A9A, weeklyHours: 24, fachIds: ['fach-mat']),
      ];
  List<Fach> faecher() => [Fach(id: 'fach-mat', name: 'Mathe', shortName: 'M')];

  PreplanBlueprint single(String klasse, String teacher, int count) =>
      PreplanBlueprint(
        id: 'bp-$klasse-$teacher', klasseId: klasse, kind: BlueprintKind.single,
        count: count,
        members: [BlueprintMember(teacherId: teacher, klasseId: klasse, fachId: 'fach-mat')],
      );

  Future<void> openMatrix(WidgetTester tester) async {
    await openPreplanMatrix(tester); // via the WallShell-menu portal
  }

  Finder inMatrix(Finder f) =>
      find.descendant(of: find.byType(PreplanMatrixDialog), matching: f);

  loggedTestWidgets('matrix lists classes + teachers and a planned cell',
      (tester) async {
    await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: lehrer(),
      faecher: faecher(),
      blueprints: [single('klasse-aa', 'lehrer-mu', 2)],
    );
    await openMatrix(tester);

    expect(find.byType(PreplanMatrixDialog), findsOneWidget);
    // Teacher header (rotated) + both class rows render inside the matrix.
    expect(inMatrix(find.text('MU')), findsOneWidget);
    expect(inMatrix(find.text('10a')), findsOneWidget);
    expect(inMatrix(find.text('10b')), findsOneWidget);
    // Planned 2 for MU in 10a (Ist toggle off → bare count).
    expect(inMatrix(find.text('2')), findsOneWidget);
  });

  loggedTestWidgets('tapping a cell edits the planned count via setPlanned',
      (tester) async {
    final h = await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: lehrer(),
      faecher: faecher(),
      blueprints: [single('klasse-aa', 'lehrer-mu', 2)],
    );
    await openMatrix(tester);

    // Open the editor INSIDE runAsync so `_editCell`'s `await showDialog`
    // continuation (which runs setPlanned → _db writes after OK) binds to the
    // real zone.
    await tester.runAsync(() => tester.tap(inMatrix(find.text('2'))));
    await settleWall(tester, frames: 12);
    expect(find.text('MU in 10a'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.add)); // 2 → 3 (local setState)
    await tester.pump();
    await tapAsync(tester, find.widgetWithText(FilledButton, 'OK'));
    await settleWall(tester);

    expect(h.preplan.plannedFor('klasse-aa', 'lehrer-mu'), 3);
    expect(inMatrix(find.text('3')), findsOneWidget);
  });

  loggedTestWidgets('tapping a class name docks the detail ClassSidebar',
      (tester) async {
    await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: lehrer(),
      faecher: faecher(),
      blueprints: [single('klasse-aa', 'lehrer-mu', 1)],
    );
    await openMatrix(tester);

    expect(inMatrix(find.byType(ClassSidebar)), findsNothing);
    await tester.tap(inMatrix(find.text('10a')));
    await settleWall(tester);
    expect(inMatrix(find.byType(ClassSidebar)), findsOneWidget);
    // The docked sidebar shows the Vorplanung table header.
    expect(inMatrix(find.text('Vorplanung')), findsOneWidget);
  });

  loggedTestWidgets('Ist-Wert toggle shows/hides planned / real',
      (tester) async {
    await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: lehrer(),
      faecher: faecher(),
      // planned 2, but no wall stunden → real 0 → mismatch |Δ|=2 (red).
      blueprints: [single('klasse-aa', 'lehrer-mu', 2)],
    );
    await openMatrix(tester);

    // "Ist Matrix" is on by default: the cell renders "2 / 0" → a ' / '
    // separator Text is present.
    expect(inMatrix(find.text(' / ')), findsWidgets);
    // Four switches, grouped Gewichte[Matrix,Summen] then Ist-Werte[Matrix,
    // Summen]: [0]=Gew Matrix, [1]=Gew Summen, [2]=Ist Matrix, [3]=Ist Summen.
    // Turning Ist Matrix off collapses the cell to a bare '2'.
    await tester.tap(inMatrix(find.byType(Checkbox)).at(2));
    await settleWall(tester);
    expect(inMatrix(find.text(' / ')), findsNothing);
  });

  loggedTestWidgets('matrix shows per-teacher (vs soll) and per-class totals',
      (tester) async {
    await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: lehrer(), // MU weeklyHours 24
      faecher: faecher(),
      blueprints: [single('klasse-aa', 'lehrer-mu', 2)],
    );
    await openMatrix(tester);

    // Teacher column total vs soll. Gewichte Summen is on by default → the
    // total is weighted (2 × faktor 1.0 = 2.0).
    expect(inMatrix(find.text('2.0/24')), findsOneWidget);
    // Class row totals: 10a has Σ2, 10b has Σ0.
    expect(inMatrix(find.text('Σ2')), findsOneWidget);
    expect(inMatrix(find.text('Σ0')), findsOneWidget);
    // The grid is hosted in the shared pan/zoom WallViewport.
    expect(inMatrix(find.byType(WallViewport)), findsOneWidget);
  });

  loggedTestWidgets('Ist (Summen) checkbox toggles the placed-total header line',
      (tester) async {
    await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: lehrer(),
      faecher: faecher(),
      blueprints: [single('klasse-aa', 'lehrer-mu', 2)],
      // one placed stunde → Ist total 1 for MU.
      stunden: [
        Stunde(id: 's1', klasseId: 'klasse-aa', day: 1, slot: 1, teacherId: 'lehrer-mu', fachId: 'fach-mat'),
      ],
    );
    await openMatrix(tester);

    // Ist Summen is ON by default; Gewichte Summen too → 'Ist: 1.0' (weighted).
    expect(inMatrix(find.text('Ist: 1.0')), findsOneWidget);
    // Fourth checkbox = Ist-Werte Summen ([0]=Gew Matrix, [1]=Gew Summen,
    // [2]=Ist Matrix, [3]=Ist Summen). Turning it off drops the header line.
    await tester.tap(inMatrix(find.byType(Checkbox)).at(3));
    await settleWall(tester);
    expect(inMatrix(find.text('Ist: 1.0')), findsNothing);
  });

  loggedTestWidgets('Gewichte Matrix and Gewichte Summen weight independently',
      (tester) async {
    // klasse-aa faktor 0.5 → weighted differs from raw. planned count 2:
    // raw = 2, weighted = 2 × 0.5 = 1.0.
    await pumpWall(
      tester,
      klassen: [
        Klasse(id: 'klasse-aa', name: '10a', color: 0xFF90CAF9, lehrerStundenFaktor: 0.5),
        Klasse(id: 'klasse-bb', name: '10b', color: 0xFFA5D6A7),
      ],
      lehrer: lehrer(),
      faecher: faecher(),
      blueprints: [single('klasse-aa', 'lehrer-mu', 2)],
    );
    await openMatrix(tester);

    // Defaults: Gewichte Summen on → header weighted (2 × 0.5 = 1.0); Gewichte
    // Matrix off → cell raw '2'. That default state already shows the two are
    // independent.
    expect(inMatrix(find.text('1.0/24')), findsOneWidget);
    expect(inMatrix(find.text('2')), findsOneWidget);

    // Turning Gewichte Summen ([1]) off makes the header raw '2/24' — the cell
    // is unaffected.
    await tester.tap(inMatrix(find.byType(Checkbox)).at(1));
    await settleWall(tester);
    expect(inMatrix(find.text('2/24')), findsOneWidget);
    expect(inMatrix(find.text('1.0/24')), findsNothing);
    expect(inMatrix(find.text('2')), findsOneWidget);

    // Turning Gewichte Matrix ([0]) on weights the cell too → planned part '1.0'.
    await tester.tap(inMatrix(find.byType(Checkbox)).at(0));
    await settleWall(tester);
    expect(inMatrix(find.text('2')), findsNothing);
    expect(inMatrix(find.text('1.0')), findsOneWidget);
  });

  loggedTestWidgets('a combined blueprint marks the class Σ with * + merge detail',
      (tester) async {
    await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: [
        Lehrer(id: 'lehrer-mu', name: 'Müller', shortName: 'MU', color: 0xFFEF9A9A, weeklyHours: 24, fachIds: ['fach-mat']),
        Lehrer(id: 'lehrer-sc', name: 'Schmidt', shortName: 'SC', color: 0xFFCE93D8, weeklyHours: 24, fachIds: ['fach-mat']),
      ],
      faecher: faecher(),
      blueprints: [
        PreplanBlueprint(
          id: 'bp-comb', klasseId: 'klasse-aa', kind: BlueprintKind.combined, count: 2,
          members: [
            BlueprintMember(teacherId: 'lehrer-mu', klasseId: 'klasse-aa', fachId: 'fach-mat'),
            BlueprintMember(teacherId: 'lehrer-sc', klasseId: 'klasse-aa', fachId: 'fach-mat'),
          ],
        ),
      ],
    );
    await openMatrix(tester);

    // 10a: 2 slots, combined → asterisk. 10b: 0, no asterisk.
    expect(inMatrix(find.text('Σ2*')), findsOneWidget);
    expect(inMatrix(find.text('Σ0')), findsOneWidget);

    // Tapping the marked Σ pins the merge-detail card (rendered in the root
    // overlay, so it is not scoped to the matrix subtree).
    await tester.tap(inMatrix(find.text('Σ2*')));
    await tester.pump();
    expect(find.text('Gemeinsam gezählte Slots'), findsOneWidget);
    expect(find.textContaining('MU + SC'), findsOneWidget);
  });

  loggedTestWidgets('class weight chip opens the shared faktor dialog',
      (tester) async {
    // Persistence itself is covered by the model test
    // ('setKlasseFaktor persists the weight to the db'); here we only verify
    // the chip renders and is wired to the shared 0.05-step dialog.
    await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: lehrer(),
      faecher: faecher(),
      blueprints: [single('klasse-aa', 'lehrer-mu', 1)],
    );
    await openMatrix(tester);

    // Two classes → two default weight chips.
    expect(inMatrix(find.text('×1.00')), findsNWidgets(2));

    // Tapping the first chip opens the shared faktor dialog (not the class
    // detail sidebar — the chip absorbs the tap).
    await tester.tap(inMatrix(find.text('×1.00')).first);
    await settleWall(tester);
    expect(find.text('Gewicht (Lehrer-Faktor)'), findsOneWidget);
    // The dialog is the shared 0.05 stepper (± buttons around the field).
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.byIcon(Icons.add)),
        findsOneWidget);

    // Cancel → no write, clean teardown. Extra frames let the dialog's
    // fade-out over the fullscreen matrix route complete before asserting.
    await tester.tap(find.widgetWithText(TextButton, 'Abbrechen'));
    await settleWall(tester, frames: 24);
    expect(find.text('Gewicht (Lehrer-Faktor)'), findsNothing);
  });

  loggedTestWidgets(
      'Ctrl+= zooms: frozen header + first column scale in step; cell tap still '
      'opens the editor', (tester) async {
    await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: lehrer(),
      faecher: faecher(),
      blueprints: [single('klasse-aa', 'lehrer-mu', 2)],
    );
    await openMatrix(tester);

    // A cell tap opens the editor — the WallViewport's pan/zoom Listener does
    // not swallow the left-click tap.
    await tester.runAsync(() => tester.tap(inMatrix(find.text('2'))));
    await settleWall(tester, frames: 12);
    expect(find.text('MU in 10a'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Abbrechen'));
    await settleWall(tester);

    // Painted size of the frozen first-column label (10a) and the frozen
    // teacher header (MU) before zoom.
    final classBefore = tester.getRect(inMatrix(find.text('10a')));
    final teacherBefore = tester.getRect(inMatrix(find.text('MU')));

    // Ctrl+'=' steps the zoom in (the wall's zoom-in chord).
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleWall(tester);

    final classAfter = tester.getRect(inMatrix(find.text('10a')));
    final teacherAfter = tester.getRect(inMatrix(find.text('MU')));

    // Both frozen panes grew (scale in step with the zoomed body).
    expect(classAfter.width, greaterThan(classBefore.width));
    expect(teacherAfter.height, greaterThan(teacherBefore.height));
  });
}
