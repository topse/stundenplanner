import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/models/models.dart';

import '../golden_tolerance.dart';
import 'wall_harness.dart';

// GLD1: one golden over a representative multi-column wall — a coupled pair, a
// multi-teacher cell, a collapsed pair, and a cross-klasse conflict — as a
// cheap guard against layout/visual regressions. Regenerate intentional
// changes with `flutter test --update-goldens test/wall/wall_golden_test.dart`.
//
// Compared through [useAntiAliasTolerantGoldens]: a Flutter/engine upgrade
// re-blends boundary pixels without moving anything, which used to fail this
// test on every toolchain bump. Structural differences still fail — see
// test/golden_tolerance.dart for why this isn't a plain percentage tolerance.
void main() {
  setUpAll(() {
    SanityChecker.enabled = true;
    useAntiAliasTolerantGoldens(
      Uri.parse('${Directory.current.path}/test/wall/wall_golden_test.dart'),
    );
  });

  testWidgets('GLD1 seeded wall golden', (tester) async {
    await pumpWall(
      tester,
      slotsPerDay: 4,
      klassen: [
        Klasse(id: 'klasse-3a', name: '3a', color: 0xFF90CAF9),
        Klasse(id: 'klasse-3b', name: '3b', color: 0xFFA5D6A7),
        Klasse(id: 'klasse-3c', name: '3c', color: 0xFFFFCC80),
      ],
      lehrer: [
        Lehrer(id: 'lehrer-mu', name: 'Müller', shortName: 'MU', color: 0xFFEF9A9A, weeklyHours: 24),
        Lehrer(id: 'lehrer-sc', name: 'Schmidt', shortName: 'SC', color: 0xFFCE93D8, weeklyHours: 24),
        Lehrer(id: 'lehrer-we', name: 'Weber', shortName: 'WE', color: 0xFF80CBC4, weeklyHours: 24),
      ],
      faecher: [Fach(id: 'fach-mathe', name: 'Mathe', shortName: 'M')],
      stunden: [
        // Collapsed pair in k1 (slots 1+2, identical content).
        Stunde(id: 'stunde-p1', klasseId: 'klasse-3a', day: 1, slot: 1, teacherId: 'lehrer-mu', fachId: 'fach-mathe'),
        Stunde(id: 'stunde-p2', klasseId: 'klasse-3a', day: 1, slot: 2, teacherId: 'lehrer-mu', fachId: 'fach-mathe'),
        // Multi-teacher cell in k2 (slot 1: MU + SC).
        Stunde(id: 'stunde-m1', klasseId: 'klasse-3b', day: 1, slot: 1, teacherId: 'lehrer-mu', fachId: 'fach-mathe'),
        Stunde(id: 'stunde-m2', klasseId: 'klasse-3b', day: 1, slot: 1, teacherId: 'lehrer-sc', fachId: 'fach-mathe'),
        // Coupled pair across k1/k3 at slot 3.
        Stunde(id: 'stunde-ca', klasseId: 'klasse-3a', day: 1, slot: 3, teacherId: 'lehrer-sc', fachId: 'fach-mathe', couplingGroupId: 'couple-01'),
        Stunde(id: 'stunde-cb', klasseId: 'klasse-3c', day: 1, slot: 3, teacherId: 'lehrer-we', fachId: 'fach-mathe', couplingGroupId: 'couple-01'),
        // Cross-klasse conflict: WE booked in both k1 and k3 at slot 4.
        Stunde(id: 'stunde-x1', klasseId: 'klasse-3a', day: 1, slot: 4, teacherId: 'lehrer-we', fachId: 'fach-mathe'),
        Stunde(id: 'stunde-x2', klasseId: 'klasse-3c', day: 1, slot: 4, teacherId: 'lehrer-we', fachId: 'fach-mathe'),
      ],
    );
    // Settle the 140 ms conflict-border / hover AnimatedContainers (no
    // continuous animation runs at rest, so a bounded pump is enough).
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/wall.png'),
    );
  });
}
