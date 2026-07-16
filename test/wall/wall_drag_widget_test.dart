import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/wall/cell_key.dart';

import 'wall_harness.dart';

// Stripe icons (see `_DropStripes` / `_CollapsedDropStripes`).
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
        Lehrer(id: 'lehrer-mu', name: 'Müller', shortName: 'MU', color: 0xFFEF9A9A, weeklyHours: 24, fachIds: ['fach-mathe', 'fach-deu']),
        Lehrer(id: 'lehrer-sc', name: 'Schmidt', shortName: 'SC', color: 0xFFCE93D8, weeklyHours: 24, fachIds: ['fach-mathe', 'fach-deu']),
        Lehrer(id: 'lehrer-we', name: 'Weber', shortName: 'WE', color: 0xFF80CBC4, weeklyHours: 24, fachIds: ['fach-mathe']),
      ];
  List<Fach> faecher() => [
        Fach(id: 'fach-mathe', name: 'Mathe', shortName: 'M'),
        Fach(id: 'fach-deu', name: 'Deutsch', shortName: 'D'),
      ];
  List<Raum> raeume() => [
        Raum(id: 'raum-r101', name: 'R101'),
        Raum(id: 'raum-r102', name: 'R102'),
      ];

  Stunde stunde(
    String id, {
    required String klasseId,
    required int day,
    required int slot,
    required String teacherId,
    String? fachId = 'fach-mathe',
    String? raumId,
    String? couplingGroupId,
  }) =>
      Stunde(
        id: id,
        klasseId: klasseId,
        day: day,
        slot: slot,
        teacherId: teacherId,
        fachId: fachId,
        raumId: raumId,
        couplingGroupId: couplingGroupId,
      );

  group('A. Solo drag', () {
    testWidgets('A1 → empty Klasse cell = move', (tester) async {
      final h = await pumpWall(
        tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [stunde('stunde-01', klasseId: 'klasse-3a', day: 1, slot: 1, teacherId: 'lehrer-mu')],
      );
      await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 1),
          to: klasseCell('klasse-3a', 1, 2));
      final s = h.model.stundeById('stunde-01')!;
      expect((s.klasseId, s.day, s.slot, s.teacherId),
          ('klasse-3a', 1, 2, 'lehrer-mu'));
      await h.assertDbConsistent(tester);
    });

    testWidgets('A2 → empty Klasse cell + CTRL = copy', (tester) async {
      final h = await pumpWall(
        tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [stunde('stunde-01', klasseId: 'klasse-3a', day: 1, slot: 1, teacherId: 'lehrer-mu')],
      );
      await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 1),
          to: klasseCell('klasse-3a', 1, 2), copy: true);
      // Source stays.
      final src = h.model.stundeById('stunde-01')!;
      expect((src.day, src.slot), (1, 1));
      // A new stunde was created at the target with the same teacher.
      final dst = h.model.cellAt(CellKey('klasse-3a', 1, 2)).value.stunden;
      expect(dst, hasLength(1));
      expect(dst.first.id, isNot('stunde-01'));
      expect(dst.first.teacherId, 'lehrer-mu');
      await h.assertDbConsistent(tester);
    });

    testWidgets('A3 → occupied Klasse cell shows replace/swap/als 2. stripes',
        (tester) async {
      await pumpWall(
        tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [
          stunde('stunde-01', klasseId: 'klasse-3a', day: 1, slot: 1, teacherId: 'lehrer-mu'),
          stunde('stunde-02', klasseId: 'klasse-3a', day: 1, slot: 2, teacherId: 'lehrer-sc'),
        ],
      );
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 1),
          to: klasseCell('klasse-3a', 1, 2));
      expect(find.byIcon(_swapIcon), findsOneWidget);
      expect(find.byIcon(_replaceIcon), findsOneWidget);
      expect(find.byIcon(_pairIcon), findsOneWidget);
      await endDrag(tester, g);
    });

    testWidgets('A4 → occupied, pick replace → occupant deleted, source moved',
        (tester) async {
      final h = await pumpWall(
        tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [
          stunde('stunde-01', klasseId: 'klasse-3a', day: 1, slot: 1, teacherId: 'lehrer-mu'),
          stunde('stunde-02', klasseId: 'klasse-3a', day: 1, slot: 2, teacherId: 'lehrer-sc'),
        ],
      );
      final target = klasseCell('klasse-3a', 1, 2);
      // Stripe order [swap, replace, pair] → replace = index 1 of 3.
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 1),
          toLocation: stripeCenter(tester, target, 1, 3));
      await endDrag(tester, g);
      expect(h.model.stundeById('stunde-02'), isNull, reason: 'occupant deleted');
      final s = h.model.stundeById('stunde-01')!;
      expect((s.day, s.slot), (1, 2), reason: 'source moved onto target');
      expect(h.model.cellAt(CellKey('klasse-3a', 1, 1)).value.isEmpty, isTrue);
      await h.assertDbConsistent(tester);
    });

    testWidgets('A5 → occupied, pick swap → contents exchanged', (tester) async {
      final h = await pumpWall(
        tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [
          stunde('stunde-01', klasseId: 'klasse-3a', day: 1, slot: 1, teacherId: 'lehrer-mu'),
          stunde('stunde-02', klasseId: 'klasse-3a', day: 1, slot: 2, teacherId: 'lehrer-sc'),
        ],
      );
      final target = klasseCell('klasse-3a', 1, 2);
      // swap = index 0 of 3.
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 1),
          toLocation: stripeCenter(tester, target, 0, 3));
      await endDrag(tester, g);
      final s1 = h.model.stundeById('stunde-01')!;
      final s2 = h.model.stundeById('stunde-02')!;
      expect((s1.day, s1.slot), (1, 2));
      expect((s2.day, s2.slot), (1, 1));
      await h.assertDbConsistent(tester);
    });

    testWidgets('A6 → occupied, pick als 2. → source appended as 2nd teacher',
        (tester) async {
      final h = await pumpWall(
        tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [
          stunde('stunde-01', klasseId: 'klasse-3a', day: 1, slot: 1, teacherId: 'lehrer-mu'),
          stunde('stunde-02', klasseId: 'klasse-3a', day: 1, slot: 2, teacherId: 'lehrer-sc'),
        ],
      );
      final target = klasseCell('klasse-3a', 1, 2);
      // pair (als 2.) = index 2 of 3.
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 1),
          toLocation: stripeCenter(tester, target, 2, 3));
      await endDrag(tester, g);
      final cell = h.model.cellAt(CellKey('klasse-3a', 1, 2)).value.stunden;
      expect(cell, hasLength(2), reason: 'multi-teacher cell');
      expect(cell.map((s) => s.teacherId).toSet(), {'lehrer-mu', 'lehrer-sc'});
      expect(h.model.cellAt(CellKey('klasse-3a', 1, 1)).value.isEmpty, isTrue);
      await h.assertDbConsistent(tester);
    });

    testWidgets('A7 → occupied + CTRL: replace+als 2. shown, swap hidden',
        (tester) async {
      await pumpWall(
        tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [
          stunde('stunde-01', klasseId: 'klasse-3a', day: 1, slot: 1, teacherId: 'lehrer-mu'),
          stunde('stunde-02', klasseId: 'klasse-3a', day: 1, slot: 2, teacherId: 'lehrer-sc'),
        ],
      );
      final target = klasseCell('klasse-3a', 1, 2);
      // copy → [replace, pair] (no swap). Hover index 0 of 2 to reveal strip.
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 1),
          toLocation: stripeCenter(tester, target, 0, 2), copy: true);
      expect(find.byIcon(_swapIcon), findsNothing, reason: 'no swap in copy mode');
      expect(find.byIcon(_replaceIcon), findsOneWidget);
      expect(find.byIcon(_pairIcon), findsOneWidget);
      await endDrag(tester, g, copy: true);
    });

    testWidgets('A8 → empty Lehrer cell = uniform rule (teacherId set)',
        (tester) async {
      final h = await pumpWall(
        tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [stunde('stunde-01', klasseId: 'klasse-3a', day: 1, slot: 1, teacherId: 'lehrer-mu')],
      );
      await tapToolbar(tester, 'Lehrer-Ansicht');
      // s1 sits in the lehrer-mu column at (1,1); drop on empty lehrer-sc (1,1).
      await dragPlaettchen(tester, lehrerCell('lehrer-mu', 1, 1),
          to: lehrerCell('lehrer-sc', 1, 1));
      final s = h.model.stundeById('stunde-01')!;
      expect(s.teacherId, 'lehrer-sc', reason: 'teacherId re-anchored');
      expect(s.klasseId, 'klasse-3a', reason: 'klasse unchanged');
      expect((s.day, s.slot), (1, 1));
      await h.assertDbConsistent(tester);
    });

    testWidgets('A9 → empty Raum cell = uniform rule (raumId set)',
        (tester) async {
      final h = await pumpWall(
        tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        raeume: raeume(),
        stunden: [stunde('stunde-01', klasseId: 'klasse-3a', day: 1, slot: 1, teacherId: 'lehrer-mu', raumId: 'raum-r101')],
      );
      await tapToolbar(tester, 'Räume-Ansicht');
      await dragPlaettchen(tester, raumCell('raum-r101', 1, 1),
          to: raumCell('raum-r102', 1, 1));
      final s = h.model.stundeById('stunde-01')!;
      expect(s.raumId, 'raum-r102', reason: 'raumId re-anchored');
      expect(s.klasseId, 'klasse-3a');
      expect(s.teacherId, 'lehrer-mu');
      await h.assertDbConsistent(tester);
    });

    testWidgets('A10 → occupied Lehrer cell = replace/swap only (no als 2.)',
        (tester) async {
      await pumpWall(
        tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [
          stunde('stunde-01', klasseId: 'klasse-3a', day: 1, slot: 1, teacherId: 'lehrer-mu'),
          stunde('stunde-02', klasseId: 'klasse-3b', day: 1, slot: 1, teacherId: 'lehrer-sc'),
        ],
      );
      await tapToolbar(tester, 'Lehrer-Ansicht');
      final g = await beginDrag(tester, lehrerCell('lehrer-mu', 1, 1),
          to: lehrerCell('lehrer-sc', 1, 1));
      expect(find.byIcon(_replaceIcon), findsOneWidget);
      expect(find.byIcon(_swapIcon), findsOneWidget);
      expect(find.byIcon(_pairIcon), findsNothing, reason: 'no als 2. on Lehrer cell');
      await endDrag(tester, g);
    });

    testWidgets('A11 → own source cell = rejected (no-op)', (tester) async {
      final h = await pumpWall(
        tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [stunde('stunde-01', klasseId: 'klasse-3a', day: 1, slot: 1, teacherId: 'lehrer-mu')],
      );
      await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 1),
          to: klasseCell('klasse-3a', 1, 1));
      final s = h.model.stundeById('stunde-01')!;
      expect((s.day, s.slot), (1, 1), reason: 'unchanged');
      await h.assertDbConsistent(tester);
    });

    testWidgets('A12 → trash (whitespace) = deleted', (tester) async {
      final h = await pumpWall(
        tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [stunde('stunde-01', klasseId: 'klasse-3a', day: 1, slot: 1, teacherId: 'lehrer-mu')],
      );
      await dragPlaettchen(tester, klasseCell('klasse-3a', 1, 1),
          toLocation: h.outsidePoint);
      expect(h.model.stundeById('stunde-01'), isNull, reason: 'deleted on outside drop');
      await h.assertDbConsistent(tester);
    });

    testWidgets('A14 → cell that would teacher-conflict = kind icon + drop allowed',
        (tester) async {
      final h = await pumpWall(
        tester,
        klassen: klassen(),
        lehrer: lehrer(),
        faecher: faecher(),
        stunden: [
          stunde('stunde-01', klasseId: 'klasse-3a', day: 1, slot: 1, teacherId: 'lehrer-mu'),
          // lehrer-mu already booked in another klasse at (day1, slot3).
          stunde('stunde-02', klasseId: 'klasse-3b', day: 1, slot: 3, teacherId: 'lehrer-mu'),
        ],
      );
      final g = await beginDrag(tester, klasseCell('klasse-3a', 1, 1),
          to: klasseCell('klasse-3a', 1, 3));
      // Conflict drop zone surfaces the teacher kind icon.
      expect(find.byIcon(Icons.person), findsWidgets);
      await endDrag(tester, g);
      // Drop is allowed and now flagged as a conflict.
      final s = h.model.stundeById('stunde-01')!;
      expect((s.day, s.slot), (1, 3), reason: 'drop allowed despite conflict');
      expect(h.model.stundeHasTeacherConflict('stunde-01').value, isTrue);
      expect(h.model.stundeHasTeacherConflict('stunde-02').value, isTrue);
      await h.assertDbConsistent(tester);
    });
  });
}
