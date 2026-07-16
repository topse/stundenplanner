import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/wall/cell_key.dart';

import 'test_log.dart';
import 'wall_harness.dart';

/// Slice (h): the wall plättchen context menu's "Gekoppelten Partner…" entry —
/// start a cross-class coupling from an existing solo Stunde.
void main() {
  logProcessStart('wall_couple_partner_widget_test');
  enableTestLogging();

  List<Klasse> klassen() => [
        Klasse(id: 'klasse-aa', name: '10a', color: 0xFF90CAF9),
        Klasse(id: 'klasse-bb', name: '10b', color: 0xFFA5D6A7),
      ];
  List<Lehrer> lehrer() => [
        Lehrer(id: 'lehrer-mu', name: 'Müller', shortName: 'MU', color: 0xFFEF9A9A, weeklyHours: 24, fachIds: ['fach-mat']),
        Lehrer(id: 'lehrer-sc', name: 'Schmidt', shortName: 'SC', color: 0xFFCE93D8, weeklyHours: 24, fachIds: ['fach-mat']),
      ];
  List<Fach> faecher() => [Fach(id: 'fach-mat', name: 'Mathe', shortName: 'M')];

  Stunde solo(String id, String klasse, String teacher, {String? cg}) => Stunde(
      id: id, klasseId: klasse, day: 1, slot: 1, teacherId: teacher,
      fachId: 'fach-mat', couplingGroupId: cg);

  loggedTestWidgets('solo klasse cell offers "Gekoppelten Partner…"',
      (tester) async {
    await pumpWall(tester,
        klassen: klassen(), lehrer: lehrer(), faecher: faecher(),
        stunden: [solo('stunde-01', 'klasse-aa', 'lehrer-mu')]);
    await tester.tap(plaettchenFinder('stunde-01'));
    await settleWall(tester);
    expect(find.text('Gekoppelten Partner…'), findsOneWidget);
  });

  loggedTestWidgets('a coupled cell does not offer "Gekoppelten Partner…"',
      (tester) async {
    await pumpWall(tester,
        klassen: klassen(), lehrer: lehrer(), faecher: faecher(),
        stunden: [
          solo('stunde-ca', 'klasse-aa', 'lehrer-mu', cg: 'couple-01'),
          solo('stunde-cb', 'klasse-bb', 'lehrer-sc', cg: 'couple-01'),
        ]);
    await tester.tap(plaettchenFinder('stunde-ca'));
    await settleWall(tester);
    expect(find.text('Gekoppelten Partner…'), findsNothing);
    expect(find.text('Entkoppeln'), findsOneWidget); // coupled menu, sanity
  });

  loggedTestWidgets('a multi-teacher cell does not offer "Gekoppelten Partner…"',
      (tester) async {
    await pumpWall(tester,
        klassen: klassen(), lehrer: lehrer(), faecher: faecher(),
        stunden: [
          solo('stunde-m1', 'klasse-aa', 'lehrer-mu'),
          solo('stunde-m2', 'klasse-aa', 'lehrer-sc'),
        ]);
    await tester.tap(plaettchenFinder('stunde-m1'));
    await settleWall(tester);
    expect(find.text('Gekoppelten Partner…'), findsNothing);
  });

  loggedTestWidgets('picking a partner class + teacher creates a coupled group',
      (tester) async {
    final h = await pumpWall(tester,
        klassen: klassen(), lehrer: lehrer(), faecher: faecher(),
        stunden: [solo('stunde-01', 'klasse-aa', 'lehrer-mu')]);

    // Open the touch menu INSIDE runAsync so the `await showMenu` continuation
    // (and the downstream create+couple writes) bind to the real zone.
    await tester.runAsync(() => tester.tap(plaettchenFinder('stunde-01')));
    await settleWall(tester, frames: 20);
    expect(find.text('Gekoppelten Partner…'), findsOneWidget);

    // → Partner-class picker.
    await tester.runAsync(() async {
      await tester.tap(find.text('Gekoppelten Partner…'));
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await settleWall(tester, frames: 20);
    expect(find.text('Partner-Klasse'), findsOneWidget);

    // Pick 10b (the dialog option, not the wall header) → teacher picker.
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(SimpleDialogOption, '10b'));
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await settleWall(tester, frames: 20);
    expect(find.text('Zuweisen'), findsOneWidget);

    // Pick teacher SC → its fach M (→ create + couple).
    await tester.tap(find.widgetWithText(ListTile, 'SC').first);
    await tester.pump();
    await tapAsync(tester, find.widgetWithText(ListTile, 'M').first);
    await settleWall(tester);

    final a = h.model.cellAt(CellKey('klasse-aa', 1, 1)).value.stunden;
    final b = h.model.cellAt(CellKey('klasse-bb', 1, 1)).value.stunden;
    expect(a, hasLength(1));
    expect(b, hasLength(1));
    expect(a.single.couplingGroupId, isNotNull);
    expect(a.single.couplingGroupId, b.single.couplingGroupId);
    expect(b.single.teacherId, 'lehrer-sc');
    await h.assertDbConsistent(tester);
  });
}
