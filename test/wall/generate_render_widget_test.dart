import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/models/models.dart';

import 'wall_harness.dart';

/// Regression for the GUI question: does `applyGeneratedPlan` make the placed
/// lessons *visible on the wall* (not just present in the model)? Pumps an empty
/// wall, applies a one-lesson "generated plan" live, and asserts the Plättchen
/// (teacher shortName) renders.
void main() {
  setUpAll(() => SanityChecker.enabled = true);

  testWidgets('applyGeneratedPlan renders the placed Plättchen live',
      (tester) async {
    final h = await pumpWall(
      tester,
      klassen: [Klasse(id: 'klasse-3a', name: '3a', color: 0xFF90CAF9)],
      lehrer: [
        Lehrer(id: 'lehrer-mu', name: 'Müller', shortName: 'MU', color: 0xFFEF9A9A, weeklyHours: 24),
      ],
    );
    expect(find.text('MU'), findsNothing, reason: 'wall starts empty');

    await tester.runAsync(() => h.model.applyGeneratedPlan(planned: [
          Stunde(id: 's1', klasseId: 'klasse-3a', day: 1, slot: 1, teacherId: 'lehrer-mu'),
        ]));
    await settleWall(tester);

    expect(h.model.allStunden.length, 1);
    expect(find.text('MU'), findsOneWidget,
        reason: 'generated lesson is visible on the wall');
  });
}
