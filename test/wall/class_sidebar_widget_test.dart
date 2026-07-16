import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/wall/cell_key.dart';
import 'package:stundenplanner/widgets/class_sidebar.dart';

import 'test_log.dart';
import 'wall_harness.dart';

void main() {
  logProcessStart('class_sidebar_widget_test');
  enableTestLogging();
  List<Klasse> klassen({double faktor = 1.0}) => [
        Klasse(id: 'k1', name: '10a', color: 0xFF90CAF9, lehrerStundenFaktor: faktor),
        Klasse(id: 'k2', name: '10b', color: 0xFFA5D6A7),
      ];
  List<Lehrer> lehrer() => [
        Lehrer(id: 'L1', name: 'Müller', shortName: 'MU', color: 0xFFEF9A9A, weeklyHours: 24),
      ];
  List<Fach> faecher() => [Fach(id: 'f1', name: 'Mathe', shortName: 'M')];

  // The sidebar defaults to "Alle off" (only rows still needing placement).
  // Tests that assert on fully-placed or virtual (planned 0) rows flip it on.
  // "Alle" is the first Switch in the header; "Gewichte" is the second.
  Future<void> showAllRows(WidgetTester tester) async {
    await tester.tap(find
        .descendant(of: find.byType(ClassSidebar), matching: find.byType(Switch))
        .first);
    await settleWall(tester);
  }

  loggedTestWidgets('tapping a klasse header opens the ClassSidebar; X closes it',
      (tester) async {
    await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: lehrer(),
      faecher: faecher(),
      stunden: [Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'L1', fachId: 'f1')],
    );

    expect(find.byType(ClassSidebar), findsNothing);

    // The klasse name renders in the column header only (cells show teacher).
    await tester.tap(find.text('10a'));
    await settleWall(tester);

    expect(find.byType(ClassSidebar), findsOneWidget);
    expect(find.text('Vorplanung'), findsOneWidget);

    // Close via the X button.
    await tester.tap(find.byTooltip('Schließen'));
    await settleWall(tester);
    expect(find.byType(ClassSidebar), findsNothing);
  });

  loggedTestWidgets('placed stunde with no blueprint shows as a virtual row (0 / 1)',
      (tester) async {
    await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: lehrer(),
      faecher: faecher(),
      stunden: [Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'L1', fachId: 'f1')],
    );
    await tester.tap(find.text('10a'));
    await settleWall(tester);
    await showAllRows(tester); // virtual row (planned 0) is hidden by default

    final sidebar = find.byType(ClassSidebar);
    // Member chip shows teacher · fach.
    expect(find.descendant(of: sidebar, matching: find.textContaining('MU')),
        findsWidgets);
    // Planned 0 (virtual) and Ist 1.
    expect(find.descendant(of: sidebar, matching: find.text('0')), findsOneWidget);
    expect(find.descendant(of: sidebar, matching: find.text('1')), findsOneWidget);
  });

  loggedTestWidgets('a matching blueprint shows its planned count', (tester) async {
    await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: lehrer(),
      faecher: faecher(),
      stunden: [Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'L1', fachId: 'f1')],
      blueprints: [
        PreplanBlueprint(
          id: 'bp', klasseId: 'k1', kind: BlueprintKind.single, count: 3,
          members: [BlueprintMember(teacherId: 'L1', klasseId: 'k1', fachId: 'f1')],
        ),
      ],
    );
    await tester.tap(find.text('10a'));
    await settleWall(tester);

    final sidebar = find.byType(ClassSidebar);
    // Single covered row: planned 3, Ist 1. No separate virtual row.
    expect(find.descendant(of: sidebar, matching: find.text('3')), findsOneWidget);
    expect(find.descendant(of: sidebar, matching: find.text('1')), findsOneWidget);
  });

  loggedTestWidgets('+ on a virtual row materialises a blueprint (actions appear)',
      (tester) async {
    await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: lehrer(),
      faecher: faecher(),
      stunden: [Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'L1', fachId: 'f1')],
    );
    await tester.tap(find.text('10a'));
    await settleWall(tester);
    await showAllRows(tester); // virtual row hidden by default

    final sidebar = find.byType(ClassSidebar);
    // Virtual row → no actions (⋮) affordance yet.
    expect(find.descendant(of: sidebar, matching: find.byTooltip('Aktionen')),
        findsNothing);

    // tapAsync: the '+' handler writes (createBlueprint → _db.put); a plain
    // tap would leave that write pending and hang teardown's server.dispose().
    await tapAsync(tester, find.descendant(of: sidebar, matching: find.byTooltip('Mehr')));
    await settleWall(tester);

    // Now a real blueprint → actions (⋮) button present.
    expect(find.descendant(of: sidebar, matching: find.byTooltip('Aktionen')),
        findsOneWidget);
  });

  loggedTestWidgets('delete button confirms and removes the blueprint', (tester) async {
    await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: lehrer(),
      faecher: faecher(),
      blueprints: [
        PreplanBlueprint(
          id: 'bp', klasseId: 'k1', kind: BlueprintKind.single, count: 2,
          members: [BlueprintMember(teacherId: 'L1', klasseId: 'k1', fachId: 'f1')],
        ),
      ],
    );
    await tester.tap(find.text('10a'));
    await settleWall(tester);

    final sidebar = find.byType(ClassSidebar);
    // Open the ⋮ actions menu (real blueprint, count 2 > real 0 → visible by
    // default). Inside runAsync so the `await showMenu` continuation binds to
    // the real zone.
    await tester.runAsync(
        () => tester.tap(find.descendant(of: sidebar, matching: find.byTooltip('Aktionen'))));
    await settleWall(tester, frames: 24); // menu open-animation
    // Pick "Aus Vorplanung löschen" → opens the confirm dialog.
    await tester.runAsync(() async {
      await tester.tap(find.text('Aus Vorplanung löschen'));
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await tester.pump(); // build the dialog
    expect(find.text('Aus Vorplanung löschen?'), findsOneWidget);
    // Confirm → Navigator.pop resolves showDialog (real zone) → deleteBlueprint
    // → _db.remove, completing within tapAsync's runAsync window.
    await tapAsync(tester, find.widgetWithText(FilledButton, 'Löschen'));

    // No blueprint, no wall content → empty-state hint.
    expect(find.textContaining('Noch keine Vorplanung'), findsOneWidget);
  });

  loggedTestWidgets('+ Lehrkraft adds a single blueprint via the teacher picker',
      (tester) async {
    await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: [
        Lehrer(id: 'L1', name: 'Müller', shortName: 'MU', color: 0xFFEF9A9A, weeklyHours: 24, fachIds: ['f1']),
      ],
      faecher: faecher(),
    );
    await tester.tap(find.text('10a'));
    await settleWall(tester);

    final sidebar = find.byType(ClassSidebar);
    expect(find.textContaining('Noch keine Vorplanung'), findsOneWidget);

    // Open the picker INSIDE runAsync so the addSingleBlueprint → _db.put that
    // runs after picking binds to and drains on the real zone.
    await tester.runAsync(() => tester.tap(
        find.descendant(of: sidebar, matching: find.text('Lehrkraft hinzufügen'))));
    await tester.pump();
    expect(find.text('Zuweisen'), findsOneWidget);

    // Pick teacher MU → its fach M. ('MU' appears twice in the row — avatar +
    // title — so take .first to disambiguate the single ListTile.)
    await tester.tap(find.widgetWithText(ListTile, 'MU').first);
    await tester.pump();
    await tester.tap(find.widgetWithText(ListTile, 'M').first);
    // _finish → pop → addSingleBlueprint → _db.put; give the real loop time.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await settleWall(tester);

    // A real blueprint row now exists (⋮ actions present) and the empty-state
    // hint is gone.
    expect(find.descendant(of: sidebar, matching: find.byTooltip('Aktionen')),
        findsOneWidget);
    expect(find.textContaining('Noch keine Vorplanung'), findsNothing);
  });

  loggedTestWidgets('dragging a single blueprint to the wall creates a stunde',
      (tester) async {
    final h = await pumpWall(
      tester,
      klassen: [
        Klasse(id: 'klasse-aa', name: '10a', color: 0xFF90CAF9),
        Klasse(id: 'klasse-bb', name: '10b', color: 0xFFA5D6A7),
      ],
      lehrer: [
        Lehrer(id: 'lehrer-mu', name: 'Müller', shortName: 'MU', color: 0xFFEF9A9A, weeklyHours: 24, fachIds: ['fach-mat']),
      ],
      faecher: [Fach(id: 'fach-mat', name: 'Mathe', shortName: 'M')],
      raeume: [Raum(id: 'raum-101', name: 'R101')],
      blueprints: [
        PreplanBlueprint(
          id: 'bp-single', klasseId: 'klasse-aa', kind: BlueprintKind.single, count: 1,
          members: [BlueprintMember(teacherId: 'lehrer-mu', klasseId: 'klasse-aa', fachId: 'fach-mat', raumId: 'raum-101')],
        ),
      ],
    );
    await tester.tap(find.text('10a'));
    await settleWall(tester);

    // Grab the chip itself (a painted child) — the Draggable hit-tests
    // deferToChild, so its empty right-hand area wouldn't start a drag.
    final handle = find.descendant(
        of: find.byType(ClassSidebar), matching: find.textContaining('MU'));
    expect(handle, findsOneWidget);

    await dragPlaettchen(tester, handle, to: klasseCell('klasse-aa', 1, 1));

    final cell = h.model.cellAt(CellKey('klasse-aa', 1, 1)).value;
    expect(cell.stunden, hasLength(1));
    final s = cell.stunden.single;
    expect(s.teacherId, 'lehrer-mu');
    expect(s.fachId, 'fach-mat');
    expect(s.raumId, 'raum-101');
  });

  loggedTestWidgets('dragging a combined blueprint creates a multi-teacher slot',
      (tester) async {
    final h = await pumpWall(
      tester,
      klassen: [
        Klasse(id: 'klasse-aa', name: '10a', color: 0xFF90CAF9),
        Klasse(id: 'klasse-bb', name: '10b', color: 0xFFA5D6A7),
      ],
      lehrer: [
        Lehrer(id: 'lehrer-mu', name: 'Müller', shortName: 'MU', color: 0xFFEF9A9A, weeklyHours: 24, fachIds: ['fach-mat']),
        Lehrer(id: 'lehrer-sc', name: 'Schmidt', shortName: 'SC', color: 0xFFCE93D8, weeklyHours: 24, fachIds: ['fach-mat']),
      ],
      faecher: [Fach(id: 'fach-mat', name: 'Mathe', shortName: 'M')],
      blueprints: [
        PreplanBlueprint(
          id: 'bp-comb', klasseId: 'klasse-aa', kind: BlueprintKind.combined, count: 1,
          members: [
            BlueprintMember(teacherId: 'lehrer-mu', klasseId: 'klasse-aa', fachId: 'fach-mat'),
            BlueprintMember(teacherId: 'lehrer-sc', klasseId: 'klasse-aa', fachId: 'fach-mat'),
          ],
        ),
      ],
    );
    await tester.tap(find.text('10a'));
    await settleWall(tester);

    // Grab the first member's chip; the whole combined preview is the handle.
    final handle = find.descendant(
        of: find.byType(ClassSidebar), matching: find.textContaining('MU'));
    expect(handle, findsOneWidget);

    await dragPlaettchen(tester, handle, to: klasseCell('klasse-aa', 1, 1));

    final cell = h.model.cellAt(CellKey('klasse-aa', 1, 1)).value;
    expect(cell.stunden, hasLength(2));
    expect(cell.stunden.map((s) => s.teacherId).toSet(), {'lehrer-mu', 'lehrer-sc'});
  });

  loggedTestWidgets('dragging a paired blueprint creates a coupled cross-class group',
      (tester) async {
    final h = await pumpWall(
      tester,
      klassen: [
        Klasse(id: 'klasse-aa', name: '10a', color: 0xFF90CAF9),
        Klasse(id: 'klasse-bb', name: '10b', color: 0xFFA5D6A7),
      ],
      lehrer: [
        Lehrer(id: 'lehrer-mu', name: 'Müller', shortName: 'MU', color: 0xFFEF9A9A, weeklyHours: 24, fachIds: ['fach-mat']),
        Lehrer(id: 'lehrer-sc', name: 'Schmidt', shortName: 'SC', color: 0xFFCE93D8, weeklyHours: 24, fachIds: ['fach-mat']),
      ],
      faecher: [Fach(id: 'fach-mat', name: 'Mathe', shortName: 'M')],
      blueprints: [
        PreplanBlueprint(
          id: 'bp-pair', klasseId: 'klasse-aa', kind: BlueprintKind.paired, count: 1,
          members: [
            BlueprintMember(teacherId: 'lehrer-mu', klasseId: 'klasse-aa', fachId: 'fach-mat'),
            BlueprintMember(teacherId: 'lehrer-sc', klasseId: 'klasse-bb', fachId: 'fach-mat'),
          ],
        ),
      ],
    );
    await tester.tap(find.text('10a'));
    await settleWall(tester);

    // The paired row's own-class chip ('MU · M', no class suffix); the SC chip
    // carries the partner-class suffix '(10b)'.
    final handle = find.descendant(
        of: find.byType(ClassSidebar), matching: find.textContaining('MU'));
    expect(handle, findsOneWidget);

    await dragPlaettchen(tester, handle, to: klasseCell('klasse-aa', 1, 1));

    final a = h.model.cellAt(CellKey('klasse-aa', 1, 1)).value.stunden;
    final b = h.model.cellAt(CellKey('klasse-bb', 1, 1)).value.stunden;
    expect(a, hasLength(1));
    expect(b, hasLength(1));
    expect(a.single.teacherId, 'lehrer-mu');
    expect(b.single.teacherId, 'lehrer-sc');
    expect(a.single.couplingGroupId, isNotNull);
    expect(a.single.couplingGroupId, b.single.couplingGroupId);
  });

  // ── Combine / pair gestures + context menu (slice e) ────────────────────────

  // Two teachers in one class, sharing a fach.
  List<Lehrer> twoTeachers() => [
        Lehrer(id: 'lehrer-mu', name: 'Müller', shortName: 'MU', color: 0xFFEF9A9A, weeklyHours: 24, fachIds: ['fach-mat']),
        Lehrer(id: 'lehrer-sc', name: 'Schmidt', shortName: 'SC', color: 0xFFCE93D8, weeklyHours: 24, fachIds: ['fach-mat']),
      ];

  loggedTestWidgets('dragging one blueprint chip onto another combines them',
      (tester) async {
    final h = await pumpWall(
      tester,
      klassen: [Klasse(id: 'klasse-aa', name: '10a', color: 0xFF90CAF9)],
      lehrer: twoTeachers(),
      faecher: [Fach(id: 'fach-mat', name: 'Mathe', shortName: 'M')],
      blueprints: [
        PreplanBlueprint(
          id: 'bp-mu', klasseId: 'klasse-aa', kind: BlueprintKind.single, count: 1,
          members: [BlueprintMember(teacherId: 'lehrer-mu', klasseId: 'klasse-aa', fachId: 'fach-mat')],
        ),
        PreplanBlueprint(
          id: 'bp-sc', klasseId: 'klasse-aa', kind: BlueprintKind.single, count: 1,
          members: [BlueprintMember(teacherId: 'lehrer-sc', klasseId: 'klasse-aa', fachId: 'fach-mat')],
        ),
      ],
    );
    await tester.tap(find.text('10a'));
    await settleWall(tester);

    final sidebar = find.byType(ClassSidebar);
    final muChip = find.descendant(of: sidebar, matching: find.textContaining('MU'));
    final scChip = find.descendant(of: sidebar, matching: find.textContaining('SC'));
    expect(muChip, findsOneWidget);
    expect(scChip, findsOneWidget);

    await dragPlaettchen(tester, muChip, toLocation: tester.getCenter(scChip));

    final combined =
        h.preplan.allBlueprints.where((b) => b.kind == BlueprintKind.combined);
    expect(combined, hasLength(1));
    expect(combined.single.members.map((m) => m.teacherId).toSet(),
        {'lehrer-mu', 'lehrer-sc'});
    // Both count-1 sources consumed.
    expect(h.preplan.allBlueprints.where((b) => b.kind == BlueprintKind.single),
        isEmpty);
  });

  loggedTestWidgets('context-menu "Gekoppelten Partner" pairs across classes',
      (tester) async {
    final h = await pumpWall(
      tester,
      klassen: [
        Klasse(id: 'klasse-aa', name: '10a', color: 0xFF90CAF9),
        Klasse(id: 'klasse-bb', name: '10b', color: 0xFFA5D6A7),
      ],
      lehrer: twoTeachers(),
      faecher: [Fach(id: 'fach-mat', name: 'Mathe', shortName: 'M')],
      blueprints: [
        PreplanBlueprint(
          id: 'bp-mu', klasseId: 'klasse-aa', kind: BlueprintKind.single, count: 1,
          members: [BlueprintMember(teacherId: 'lehrer-mu', klasseId: 'klasse-aa', fachId: 'fach-mat')],
        ),
      ],
    );
    // Open 10b's sidebar and create an SC single there via "+ Lehrkraft" is
    // overkill; instead seed it directly by opening 10a, where only MU shows.
    // We need a partner in 10b — seed it as a second blueprint.
    await tester.runAsync(() => h.preplan.addSingleBlueprint(
        klasseId: 'klasse-bb', teacherId: 'lehrer-sc', fachId: 'fach-mat'));
    await tester.tap(find.text('10a'));
    await settleWall(tester);

    // 10a sidebar shows only MU (own class) — it can't see SC (other class),
    // so exercise the context-menu pair path from MU. Open the menu inside
    // runAsync so the `await showMenu` continuation (which runs the staged
    // coupling flow after the pick) binds to the real zone.
    final sidebar = find.byType(ClassSidebar);
    final muChip = find.descendant(of: sidebar, matching: find.textContaining('MU'));
    await tester.runAsync(() => tester.tap(muChip, buttons: kSecondaryButton));
    await settleWall(tester, frames: 24); // finish the menu open-animation
    expect(find.text('Gekoppelten Partner…'), findsOneWidget);
    // Tap the menu item inside runAsync so the continuation (→ _pairWithPicker
    // → staged showDialogs) runs on the real loop, then settle the animation.
    await tester.runAsync(() async {
      await tester.tap(find.text('Gekoppelten Partner…'));
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await settleWall(tester, frames: 24);
    // Stage 1 — partner-class picker (10a excluded, 10b offered).
    expect(find.text('Partner-Klasse'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(SimpleDialogOption, '10b'));
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await settleWall(tester, frames: 24);
    // Stage 2 — blueprint picker lists the SC single in 10b. count = 1 → the
    // count step is skipped, so this pick couples immediately.
    expect(find.textContaining('Koppeln mit'), findsOneWidget);
    await tapAsync(tester, find.textContaining('SC').last);

    final paired =
        h.preplan.allBlueprints.where((b) => b.kind == BlueprintKind.paired);
    expect(paired, hasLength(1));
    expect(paired.single.members.map((m) => m.klasseId).toSet(),
        {'klasse-aa', 'klasse-bb'});
  });

  loggedTestWidgets(
      'staged "Gekoppelten Partner" couples N at once with an existing partner',
      (tester) async {
    final h = await pumpWall(
      tester,
      klassen: [
        Klasse(id: 'klasse-aa', name: '10a', color: 0xFF90CAF9),
        Klasse(id: 'klasse-bb', name: '10b', color: 0xFFA5D6A7),
      ],
      lehrer: twoTeachers(),
      faecher: [Fach(id: 'fach-mat', name: 'Mathe', shortName: 'M')],
      blueprints: [
        PreplanBlueprint(
          id: 'bp-mu', klasseId: 'klasse-aa', kind: BlueprintKind.single, count: 3,
          members: [BlueprintMember(teacherId: 'lehrer-mu', klasseId: 'klasse-aa', fachId: 'fach-mat')],
        ),
        PreplanBlueprint(
          id: 'bp-sc', klasseId: 'klasse-bb', kind: BlueprintKind.single, count: 3,
          members: [BlueprintMember(teacherId: 'lehrer-sc', klasseId: 'klasse-bb', fachId: 'fach-mat')],
        ),
      ],
    );
    await tester.tap(find.text('10a'));
    await settleWall(tester);

    final sidebar = find.byType(ClassSidebar);
    final muChip = find.descendant(of: sidebar, matching: find.textContaining('MU'));
    await tester.runAsync(() => tester.tap(muChip, buttons: kSecondaryButton));
    await settleWall(tester, frames: 24);
    await tester.runAsync(() async {
      await tester.tap(find.text('Gekoppelten Partner…'));
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await settleWall(tester, frames: 24);
    // Stage 1 — class.
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(SimpleDialogOption, '10b'));
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await settleWall(tester, frames: 24);
    // Stage 2 — the SC blueprint.
    await tester.runAsync(() async {
      await tester.tap(find.textContaining('SC').last);
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await settleWall(tester, frames: 24);
    // Stage 3 — count stepper (max = min(3,3) = 3). Bump to 2, then couple.
    // Scope the '+' to the dialog — the sidebar has its own add/stepper icons.
    expect(find.text('Wie viele Stunden koppeln?'), findsOneWidget);
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.byIcon(Icons.add))); // 1 → 2
    await tester.pump();
    await tapAsync(tester, find.widgetWithText(FilledButton, 'Koppeln'));
    await settleWall(tester);

    final paired =
        h.preplan.allBlueprints.firstWhere((b) => b.kind == BlueprintKind.paired);
    expect(paired.count, 2);
    // Both sources decremented by 2 (3 → 1).
    expect(h.preplan.allBlueprints.firstWhere((b) => b.id == 'bp-mu').count, 1);
    expect(h.preplan.allBlueprints.firstWhere((b) => b.id == 'bp-sc').count, 1);
  });

  loggedTestWidgets('right-click → Auflösen splits a combined blueprint',
      (tester) async {
    final h = await pumpWall(
      tester,
      klassen: [Klasse(id: 'klasse-aa', name: '10a', color: 0xFF90CAF9)],
      lehrer: twoTeachers(),
      faecher: [Fach(id: 'fach-mat', name: 'Mathe', shortName: 'M')],
      blueprints: [
        PreplanBlueprint(
          id: 'bp-comb', klasseId: 'klasse-aa', kind: BlueprintKind.combined, count: 1,
          members: [
            BlueprintMember(teacherId: 'lehrer-mu', klasseId: 'klasse-aa', fachId: 'fach-mat'),
            BlueprintMember(teacherId: 'lehrer-sc', klasseId: 'klasse-aa', fachId: 'fach-mat'),
          ],
        ),
      ],
    );
    await tester.tap(find.text('10a'));
    await settleWall(tester);

    final sidebar = find.byType(ClassSidebar);
    final chip = find.descendant(of: sidebar, matching: find.textContaining('MU'));
    // Open the menu INSIDE runAsync so `_showRowMenu`'s `await showMenu`
    // continuation (which runs dissolveBlueprint → _db writes after the pick)
    // binds to the real zone — same discipline as the delete-confirm test.
    await tester.runAsync(() => tester.tap(chip, buttons: kSecondaryButton));
    await settleWall(tester, frames: 24); // finish the menu open-animation
    expect(find.text('Auflösen'), findsOneWidget);
    await tapAsync(tester, find.text('Auflösen'));
    await settleWall(tester);

    expect(h.preplan.allBlueprints.where((b) => b.kind == BlueprintKind.combined),
        isEmpty);
    expect(h.preplan.allBlueprints.where((b) => b.kind == BlueprintKind.single),
        hasLength(2));
  });

  loggedTestWidgets('opening a class sidebar outlines its wall column',
      (tester) async {
    await pumpWall(tester, klassen: klassen(), lehrer: lehrer(), faecher: faecher());

    bool hasKlasseBorder() =>
        tester.widgetList<DecoratedBox>(find.byType(DecoratedBox)).any((d) {
          final dec = d.decoration;
          if (dec is! BoxDecoration) return false;
          final b = dec.border;
          return b is Border &&
              b.left.width == 3 &&
              b.left.color == const Color(0xFF90CAF9).withValues(alpha: 0.8);
        });

    expect(hasKlasseBorder(), isFalse);
    await tester.tap(find.text('10a'));
    await settleWall(tester);
    expect(hasKlasseBorder(), isTrue);
  });

  loggedTestWidgets('tapping the Gewicht property opens its editor', (tester) async {
    await pumpWall(tester, klassen: klassen(), lehrer: lehrer(), faecher: faecher());
    await tester.tap(find.text('10a'));
    await settleWall(tester);

    final sidebar = find.byType(ClassSidebar);
    await tester.tap(
        find.descendant(of: sidebar, matching: find.widgetWithText(InkWell, 'Gewicht')));
    await tester.pump();
    expect(find.text('Gewicht (Lehrer-Faktor)'), findsOneWidget);

    // Cancel → no write, clean teardown.
    await tester.tap(find.widgetWithText(TextButton, 'Abbrechen'));
    await settleWall(tester);
    expect(find.text('Gewicht (Lehrer-Faktor)'), findsNothing);
  });

  loggedTestWidgets('Gewichte toggle switches the Ist column to weighted hours',
      (tester) async {
    // faktor 1.0 + an attribute factor 0.5 → weighted Ist = 0.50 (distinct
    // from the Gewicht property which shows the faktor 1.00).
    await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: lehrer(),
      faecher: faecher(),
      attributeCategories: [AttributeCategory(id: 'c', name: 'Halbjahr', order: 1)],
      attributes: [Attribute(id: 'half', categoryId: 'c', name: '1.Hj', factor: 0.5, order: 1)],
      stunden: [
        Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'L1', fachId: 'f1', attributeIds: ['half']),
      ],
    );
    await tester.tap(find.text('10a'));
    await settleWall(tester);
    await showAllRows(tester); // virtual row (planned 0) hidden by default

    final sidebar = find.byType(ClassSidebar);
    expect(find.descendant(of: sidebar, matching: find.text('1')), findsOneWidget);
    expect(find.descendant(of: sidebar, matching: find.text('0.50')), findsNothing);

    // Gewichte is the second switch ("Alle" is first).
    await tester.tap(find
        .descendant(of: sidebar, matching: find.byType(Switch))
        .last);
    await settleWall(tester);

    expect(find.descendant(of: sidebar, matching: find.text('0.50')), findsOneWidget);
  });

  loggedTestWidgets('"Alle" off hides fully-placed rows; on reveals them',
      (tester) async {
    await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: lehrer(),
      faecher: faecher(),
      stunden: [Stunde(id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'L1', fachId: 'f1')],
      blueprints: [
        PreplanBlueprint(
          id: 'bp', klasseId: 'k1', kind: BlueprintKind.single, count: 1,
          members: [BlueprintMember(teacherId: 'L1', klasseId: 'k1', fachId: 'f1')],
        ),
      ],
    );
    await tester.tap(find.text('10a'));
    await settleWall(tester);

    final sidebar = find.byType(ClassSidebar);
    // planned 1 == real 1 → nothing left to place → hidden by default.
    expect(find.descendant(of: sidebar, matching: find.byTooltip('Aktionen')),
        findsNothing);
    expect(find.descendant(of: sidebar, matching: find.textContaining('platziert')),
        findsOneWidget);

    await showAllRows(tester);
    expect(find.descendant(of: sidebar, matching: find.byTooltip('Aktionen')),
        findsOneWidget);
  });

  loggedTestWidgets('⋮ menu offers Attribute… for a single row', (tester) async {
    await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: lehrer(),
      faecher: faecher(),
      blueprints: [
        PreplanBlueprint(
          id: 'bp', klasseId: 'k1', kind: BlueprintKind.single, count: 1,
          members: [BlueprintMember(teacherId: 'L1', klasseId: 'k1', fachId: 'f1')],
        ),
      ],
    );
    await tester.tap(find.text('10a'));
    await settleWall(tester);

    // Open the ⋮ menu (count 1 > real 0 → visible by default).
    final sidebar = find.byType(ClassSidebar);
    await tester.runAsync(() => tester.tap(
        find.descendant(of: sidebar, matching: find.byTooltip('Aktionen'))));
    await settleWall(tester, frames: 24);
    expect(find.text('Attribute…'), findsOneWidget);

    // Dismiss the menu so teardown is clean.
    await tester.tapAt(const Offset(4, 4));
    await settleWall(tester);
  });
}
