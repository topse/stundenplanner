import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/planner/solver/plan_constraints.dart';
import 'package:stundenplanner/planner/solver/soft_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';
import 'package:stundenplanner/planner/solver/timetable_solver.dart';

PlacementUnit u(String id, String klasse, String teacher) =>
    PlacementUnit(id: id, members: [UnitMember(klasseId: klasse, teacherId: teacher)]);

/// The chat-to-edit core (§7): re-solve with an explicit [PinSlot] move +
/// [KeepAtSlot] on every other unit, so the branch-and-bound objective moves as
/// few lessons as possible. Proves the engine before the reverse-adapter / chat
/// translator / diff UI layer that drives it.
void main() {
  test('a pinned move displaces only the lessons it has to', () {
    // Current plan (one day, three same-teacher lessons → distinct slots):
    //   a@0, b@1, c@2.
    // The user pins a to slot 2 (where c sits). c must yield; the cheapest
    // valid re-solve leaves b untouched and slides c into a's freed slot 0.
    final result = TimetableSolver().solve(SolverInput(
      numDays: 1,
      numSlots: 3,
      units: [u('a', 'K1', 'T1'), u('b', 'K2', 'T1'), u('c', 'K3', 'T1')],
      constraints: const [
        PinSlot(unitId: 'a', coord: SlotCoord(0, 2), label: 'a → 3. Stunde'),
      ],
      // Keep the *unpinned* lessons where they are.
      softConstraints: const [
        KeepAtSlot(unitId: 'b', coord: SlotCoord(0, 1), label: 'b bleibt'),
        KeepAtSlot(unitId: 'c', coord: SlotCoord(0, 2), label: 'c bleibt'),
      ],
    ));

    expect(result.feasible, isTrue);
    expect(result.placements['a'], const SlotCoord(0, 2), reason: 'pinned');
    expect(result.placements['b'], const SlotCoord(0, 1),
        reason: 'untouched lesson stays put');
    expect(result.placements['c'], const SlotCoord(0, 0),
        reason: 'forced out of slot 2, slides into the only freed slot');
  });

  test('an unaffected independent lesson never moves', () {
    // d uses a different teacher, so the pinned move of a can never force it.
    final result = TimetableSolver().solve(SolverInput(
      numDays: 1,
      numSlots: 3,
      units: [u('a', 'K1', 'T1'), u('d', 'K9', 'T9')],
      constraints: const [
        PinSlot(unitId: 'a', coord: SlotCoord(0, 1), label: 'a → 2.'),
      ],
      softConstraints: const [
        KeepAtSlot(unitId: 'd', coord: SlotCoord(0, 0), label: 'd bleibt'),
      ],
    ));
    expect(result.feasible, isTrue);
    expect(result.placements['a'], const SlotCoord(0, 1));
    expect(result.placements['d'], const SlotCoord(0, 0), reason: 'unaffected');
  });

  test('a pin to an impossible slot is infeasible (hard, not a preference)', () {
    // Two same-teacher lessons both pinned to the same slot → no valid plan.
    final result = TimetableSolver().solve(SolverInput(
      numDays: 1,
      numSlots: 3,
      units: [u('a', 'K1', 'T1'), u('b', 'K2', 'T1')],
      constraints: const [
        PinSlot(unitId: 'a', coord: SlotCoord(0, 0), label: 'a → 1.'),
        PinSlot(unitId: 'b', coord: SlotCoord(0, 0), label: 'b → 1.'),
      ],
    ));
    expect(result.feasible, isFalse);
  });
}
