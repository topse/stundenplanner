import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/wall/cell_key.dart';

import 'wall_harness.dart';

// Regression tests for the unguarded `id.substring(0, 8)` truncation in the
// wall's diagnostic logging (THEMENSPEICHER "Crash: unguarded substring").
// Production ids are CouchDB UUIDs (≥8 chars) so the bare substring was
// normally silent — but any shorter id (demo datasets like klasseId '5c',
// hand-picked import ids, test fixtures) threw an uncaught RangeError from
// the drag/drop hot paths, silently aborting the gesture (and, mid-loop in
// `movePartnersBy`, potentially leaving a multi-partner move half-applied).
//
// Every id here is deliberately SHORT (< 8 chars). Other wall widget tests
// historically used ≥8-char ids specifically to dodge this crash; these tests
// pin the fix so that workaround stays unnecessary.

void main() {
  setUpAll(() => SanityChecker.enabled = true);

  List<Klasse> klassen() => [
        Klasse(id: '5c', name: '5c', color: 0xFF90CAF9),
        Klasse(id: '5d', name: '5d', color: 0xFFA5D6A7),
      ];
  List<Lehrer> lehrer() => [
        Lehrer(id: 'mu', name: 'Müller', shortName: 'MU', color: 0xFFEF9A9A, weeklyHours: 24),
        Lehrer(id: 'sc', name: 'Schmidt', shortName: 'SC', color: 0xFFCE93D8, weeklyHours: 24),
      ];
  List<Fach> faecher() => [Fach(id: 'm', name: 'Mathe', shortName: 'M')];

  Stunde st(String id, String k, int slot, String t) => Stunde(
        id: id,
        klasseId: k,
        day: 1,
        slot: slot,
        teacherId: t,
        fachId: 'm',
      );

  testWidgets('solo move with short ids does not crash the drop log path',
      (tester) async {
    final h = await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: lehrer(),
      faecher: faecher(),
      stunden: [st('s1', '5c', 1, 'mu')],
    );
    // `acceptDrop` logs `target.klasseId.substring(0, 8)` before the write —
    // with klasseId '5c' this threw a RangeError and the move never happened.
    await dragPlaettchen(tester, klasseCell('5c', 1, 1),
        to: klasseCell('5d', 1, 3));
    final s = h.model.stundeById('s1')!;
    expect((s.klasseId, s.day, s.slot), ('5d', 1, 3),
        reason: 'drop must commit despite short ids in the debug log');
    await h.assertDbConsistent(tester);
  });

  testWidgets(
      'solo onto collapsed pair via "als 2." with short ids (original crash)',
      (tester) async {
    // The THEMENSPEICHER trigger: dropping a solo stunde onto an occupied
    // Doppelstunde via the "als 2." stripe → `_CollapsedPairDropHandler.pair`
    // logged `run.klasseId.substring(0, 8)` with run.klasseId '5c'.
    final h = await pumpWall(
      tester,
      klassen: klassen(),
      lehrer: lehrer(),
      faecher: faecher(),
      stunden: [
        // Identical content at odd-start slots 1+2 → one collapsed run in 5c.
        st('s1', '5c', 1, 'mu'),
        st('s2', '5c', 2, 'mu'),
        // Solo source in 5d, dragged onto the run.
        st('s3', '5d', 1, 'sc'),
      ],
    );
    final target = klasseCell('5c', 1, 1);
    // Solo source → stripes = [ersetzen, als 2.]; pick als 2. (index 1 of 2).
    final g = await beginDrag(tester, klasseCell('5d', 1, 1),
        toLocation: stripeCenter(tester, target, 1, 2));
    await endDrag(tester, g);
    // "als 2." appends the source teacher to BOTH covered slots.
    for (final slot in [1, 2]) {
      final cell = h.model.cellAt(CellKey('5c', 1, slot)).value.stunden;
      expect(cell.map((s) => s.teacherId).toSet(), {'mu', 'sc'},
          reason: 'slot $slot must hold both teachers after "als 2."');
    }
    expect(h.model.cellAt(CellKey('5d', 1, 1)).value.isEmpty, isTrue,
        reason: 'source moved away');
    await h.assertDbConsistent(tester);
  });
}
