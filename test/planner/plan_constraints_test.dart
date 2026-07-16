import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/planner/solver/plan_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';
import 'package:stundenplanner/planner/solver/timetable_solver.dart';

PlacementUnit single(String id, String klasse, String teacher) =>
    PlacementUnit(id: id, members: [
      UnitMember(klasseId: klasse, teacherId: teacher),
    ]);

/// Convenience: solve and return the placement map (or null if infeasible).
Map<String, SlotCoord>? solve(SolverInput input) {
  final r = TimetableSolver().solve(input);
  return r.feasible ? r.placements : null;
}

void main() {
  group('ForbidSlot', () {
    test('keeps a forbidden teacher out of the banned slots', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 3,
        units: [single('a', 'K1', 'T1')],
        constraints: const [
          ForbidSlot(resourceId: 'T1', days: {0}, slots: {0, 1}, label: 'x'),
        ],
      );
      final placed = solve(input)!;
      expect(placed['a'], const SlotCoord(0, 2));
    });

    test('null days bans the slot on every day', () {
      final input = SolverInput(
        numDays: 2,
        numSlots: 2,
        units: [single('a', 'K1', 'T1')],
        constraints: const [
          ForbidSlot(resourceId: 'T1', slots: {0}, label: 'x'),
        ],
      );
      final placed = solve(input)!;
      expect(placed['a']!.slot, 1);
    });

    test('banning every slot for the only unit is infeasible', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 2,
        units: [single('a', 'K1', 'T1')],
        constraints: const [
          ForbidSlot(resourceId: 'T1', slots: {0, 1}, label: 'x'),
        ],
      );
      expect(solve(input), isNull);
    });

    test('does not constrain unrelated units', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 1,
        units: [single('a', 'K1', 'T2')],
        constraints: const [
          ForbidSlot(resourceId: 'T1', slots: {0}, label: 'x'),
        ],
      );
      expect(solve(input)!['a'], const SlotCoord(0, 0));
    });
  });

  group('DayOff', () {
    test('removes a whole day for the resource', () {
      final input = SolverInput(
        numDays: 2,
        numSlots: 1,
        units: [single('a', 'K1', 'T1')],
        constraints: const [DayOff(resourceId: 'T1', day: 0, label: 'x')],
      );
      expect(solve(input)!['a']!.day, 1);
    });
  });

  group('MaxPerDay', () {
    test('forces lessons to spread across days', () {
      // 2 lessons for T1, max 1/day → must use 2 different days.
      final input = SolverInput(
        numDays: 2,
        numSlots: 5,
        units: [single('a', 'K1', 'T1'), single('b', 'K2', 'T1')],
        constraints: const [MaxPerDay(resourceId: 'T1', max: 1, label: 'x')],
      );
      final placed = solve(input)!;
      expect(placed['a']!.day, isNot(placed['b']!.day));
    });

    test('too many lessons for the cap is infeasible', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 5,
        units: [single('a', 'K1', 'T1'), single('b', 'K2', 'T1')],
        constraints: const [MaxPerDay(resourceId: 'T1', max: 1, label: 'x')],
      );
      expect(solve(input), isNull);
    });
  });

  group('NoGaps', () {
    test('class lessons land in a contiguous block', () {
      // 3 lessons for K1 on a 1-day, 5-slot grid → slots 0,1,2 (contiguous).
      final input = SolverInput(
        numDays: 1,
        numSlots: 5,
        units: [
          single('a', 'K1', 'T1'),
          single('b', 'K1', 'T2'),
          single('c', 'K1', 'T3'),
        ],
        constraints: const [NoGaps(classId: 'K1', label: 'x')],
      );
      final placed = solve(input)!;
      final slots = [placed['a']!.slot, placed['b']!.slot, placed['c']!.slot]..sort();
      expect(slots.last - slots.first + 1, slots.length, reason: 'contiguous');
    });

    test('a forced gap makes it infeasible', () {
      // T1 banned from slot 1 on the only day, 2 class lessons, 3 slots →
      // they can sit at 0 and 2, but NoGaps forbids the gap at slot 1.
      final input = SolverInput(
        numDays: 1,
        numSlots: 3,
        units: [
          single('a', 'K1', 'T1'),
          single('b', 'K1', 'T1'),
        ],
        constraints: const [
          ForbidSlot(resourceId: 'T1', slots: {1}, label: 'no mid'),
          NoGaps(classId: 'K1', label: 'x'),
        ],
      );
      // Both lessons need T1, who can't use slot 1 → only slots 0 and 2 remain,
      // which leaves a gap → infeasible under NoGaps.
      expect(solve(input), isNull);
    });
  });

  group('StartsAtFirstSlot', () {
    test('every used day begins at slot 0', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 3,
        units: [single('a', 'K1', 'T1')],
        constraints: const [StartsAtFirstSlot(classId: 'K1', label: 'x')],
      );
      expect(solve(input)!['a']!.slot, 0);
    });
  });

  group('Consecutive', () {
    test('listed units share a day and consecutive slots', () {
      final input = SolverInput(
        numDays: 2,
        numSlots: 5,
        units: [
          single('a', 'K1', 'T1'),
          single('b', 'K1', 'T1'),
        ],
        constraints: const [
          Consecutive(unitIds: ['a', 'b'], label: 'x'),
        ],
      );
      final placed = solve(input)!;
      expect(placed['a']!.day, placed['b']!.day);
      expect((placed['a']!.slot - placed['b']!.slot).abs(), 1);
    });

    test('cannot be consecutive when forced onto different days', () {
      // Both for T1, max 1/day → different days → can't be consecutive.
      final input = SolverInput(
        numDays: 2,
        numSlots: 5,
        units: [
          single('a', 'K1', 'T1'),
          single('b', 'K2', 'T1'),
        ],
        constraints: const [
          MaxPerDay(resourceId: 'T1', max: 1, label: 'spread'),
          Consecutive(unitIds: ['a', 'b'], label: 'x'),
        ],
      );
      expect(solve(input), isNull);
    });
  });

  test('hard constraints still hold alongside prompt constraints', () {
    // Two units share a teacher (hard all-different) plus a NoGaps rule.
    final input = SolverInput(
      numDays: 1,
      numSlots: 4,
      units: [single('a', 'K1', 'T1'), single('b', 'K1', 'T1')],
      constraints: const [NoGaps(classId: 'K1', label: 'x')],
    );
    final placed = solve(input)!;
    expect(placed['a'], isNot(placed['b']), reason: 'teacher all-different');
  });
}
