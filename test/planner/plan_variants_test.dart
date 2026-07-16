import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/planner/plan_generation_service.dart';

/// [PlanProposal] variant semantics: the default single variant, and
/// [PlanProposal.withPlanned] swapping `planned` for the apply step while
/// `replacing` (mode-dependent, not solution-dependent) stays shared.
void main() {
  Stunde stunde(String id, int day) =>
      Stunde(id: id, klasseId: 'K1', day: day, slot: 1, teacherId: 'T1');

  test('a feasible proposal without explicit variants carries itself as one',
      () {
    final p = PlanProposal(
      feasible: true,
      nothingToPlan: false,
      planned: [stunde('a', 1)],
      replacing: const [],
    );
    expect(p.variants, hasLength(1));
    expect(p.variants.single.planned.single.id, 'a');
    expect(p.variants.single.cost, isNull);
  });

  test('an infeasible proposal has no variants', () {
    final p = PlanProposal(
      feasible: false,
      nothingToPlan: false,
      planned: const [],
      replacing: const [],
    );
    expect(p.variants, isEmpty);
  });

  test('withPlanned swaps planned to the chosen solution, keeps replacing',
      () {
    final replacing = [stunde('old', 5)];
    final p = PlanProposal(
      feasible: true,
      nothingToPlan: false,
      planned: [stunde('best', 1)],
      replacing: replacing,
      variants: [
        PlanVariant(planned: [stunde('best', 1)], cost: 3),
        PlanVariant(planned: [stunde('alt', 2)], cost: 8),
      ],
    );
    final chosen = p.withPlanned(p.variants[1].planned);
    expect(chosen.planned.single.id, 'alt');
    expect(chosen.replacing, same(replacing));
    expect(chosen.variants, same(p.variants));
    expect(p.planned.single.id, 'best', reason: 'original untouched');
  });
}
