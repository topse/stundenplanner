import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/planner/solver/plan_constraints.dart';
import 'package:stundenplanner/planner/solver/soft_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';
import 'package:stundenplanner/planner/solver/timetable_solver.dart';

PlacementUnit single(String id, String klasse, String teacher, {String? room}) =>
    PlacementUnit(id: id, members: [
      UnitMember(klasseId: klasse, teacherId: teacher, roomId: room),
    ]);

Map<String, SlotCoord>? solve(SolverInput input) {
  final r = TimetableSolver().solve(input);
  return r.feasible ? r.placements : null;
}

void main() {
  group('OnlyDays', () {
    test('keeps a teacher on the allowed days only', () {
      final input = SolverInput(
        numDays: 3,
        numSlots: 1,
        units: [single('a', 'K1', 'T1')],
        constraints: const [OnlyDays(resourceId: 'T1', days: {2}, label: 'x')],
      );
      expect(solve(input)!['a']!.day, 2);
    });

    test('infeasible when no allowed day has room', () {
      final input = SolverInput(
        numDays: 2,
        numSlots: 1,
        // Two same-teacher units, but only one allowed day → can't both fit.
        units: [single('a', 'K1', 'T1'), single('b', 'K2', 'T1')],
        constraints: const [OnlyDays(resourceId: 'T1', days: {0}, label: 'x')],
      );
      expect(solve(input), isNull);
    });
  });

  group('LatestSlot', () {
    test('forbids slots after the latest (all days)', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 4,
        units: [single('a', 'K1', 'T1')],
        constraints: const [LatestSlot(resourceId: 'T1', latestSlot: 1, label: 'x')],
      );
      expect(solve(input)!['a']!.slot, lessThanOrEqualTo(1));
    });

    test('scoped to a day leaves other days unrestricted', () {
      final input = SolverInput(
        numDays: 2,
        numSlots: 3,
        units: [single('a', 'K1', 'T1')],
        // Only Tuesday (day 1) is capped; placing on day 0 slot 2 stays legal.
        constraints: const [
          LatestSlot(resourceId: 'T1', latestSlot: 0, days: {1}, label: 'x'),
        ],
      );
      // Domain still includes (0,2); pick any — just assert feasible + cap holds.
      final p = solve(input)!['a']!;
      if (p.day == 1) expect(p.slot, 0);
    });
  });

  group('EarliestSlot', () {
    test('forbids slots before the earliest (all days)', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 4,
        units: [single('a', 'K1', 'T1')],
        constraints: const [
          EarliestSlot(resourceId: 'T1', earliestSlot: 2, label: 'x'),
        ],
      );
      expect(solve(input)!['a']!.slot, greaterThanOrEqualTo(2));
    });

    test('scoped to a day leaves other days unrestricted', () {
      final input = SolverInput(
        numDays: 2,
        numSlots: 3,
        units: [single('a', 'K1', 'T1')],
        // Only Tuesday (day 1) has a floor; day 0 slot 0 stays legal.
        constraints: const [
          EarliestSlot(resourceId: 'T1', earliestSlot: 2, days: {1}, label: 'x'),
        ],
      );
      final p = solve(input)!['a']!;
      if (p.day == 1) expect(p.slot, 2);
    });
  });

  group('LatestSlot/EarliestSlot whole-school (null resourceId)', () {
    test('LatestSlot with no resource caps every unit', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 4,
        units: [single('a', 'K1', 'T1'), single('b', 'K2', 'T2')],
        constraints: const [LatestSlot(latestSlot: 1, label: 'x')],
      );
      final p = solve(input)!;
      expect(p['a']!.slot, lessThanOrEqualTo(1));
      expect(p['b']!.slot, lessThanOrEqualTo(1));
    });

    test('EarliestSlot with no resource floors every unit', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 4,
        units: [single('a', 'K1', 'T1'), single('b', 'K2', 'T2')],
        constraints: const [EarliestSlot(earliestSlot: 2, label: 'x')],
      );
      final p = solve(input)!;
      expect(p['a']!.slot, greaterThanOrEqualTo(2));
      expect(p['b']!.slot, greaterThanOrEqualTo(2));
    });

    test('infeasible when the whole-school window is too narrow', () {
      // 3 same-slot-incompatible units (distinct teachers/classes, so they can
      // share a slot) squeezed into a 1-slot window via both boundaries.
      final input = SolverInput(
        numDays: 1,
        numSlots: 4,
        units: [single('a', 'K1', 'T1'), single('b', 'K1', 'T2')],
        constraints: const [
          EarliestSlot(earliestSlot: 2, label: 'e'),
          LatestSlot(latestSlot: 1, label: 'l'),
        ],
      );
      expect(solve(input), isNull);
    });
  });

  group('RoomAvailability', () {
    test('confines a room-using unit to the allowed coords', () {
      final input = SolverInput(
        numDays: 2,
        numSlots: 2,
        units: [single('a', 'K1', 'T1', room: 'R1')],
        constraints: [
          RoomAvailability(
              roomId: 'R1', allowed: {const SlotCoord(1, 0)}, label: 'x'),
        ],
      );
      expect(solve(input)!['a'], const SlotCoord(1, 0));
    });

    test('does not constrain units that do not use the room', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 1,
        units: [single('a', 'K1', 'T1', room: 'R2')],
        constraints: const [
          RoomAvailability(roomId: 'R1', allowed: {}, label: 'x'),
        ],
      );
      expect(solve(input)!['a'], const SlotCoord(0, 0));
    });
  });

  group('MinPerDay', () {
    test('bundles a class\'s lessons so no used day falls below min', () {
      // 4 lessons, min 4, 2 days × 4 slots: any split leaves a day < 4, so
      // every lesson must land on the same day.
      final input = SolverInput(
        numDays: 2,
        numSlots: 4,
        units: [
          single('a', 'K1', 'T1'),
          single('b', 'K1', 'T2'),
          single('c', 'K1', 'T3'),
          single('d', 'K1', 'T4'),
        ],
        constraints: const [MinPerDay(min: 4, label: 'x')],
      );
      final p = solve(input)!;
      expect({for (final c in p.values) c.day}.length, 1,
          reason: 'all on one day');
    });

    test('effective min caps at the class total (small classes stay solvable)',
        () {
      // 2 lessons, min 4 → effective min 2: both on one day is fine, a 1+1
      // split is not.
      final input = SolverInput(
        numDays: 2,
        numSlots: 2,
        units: [single('a', 'K1', 'T1'), single('b', 'K1', 'T2')],
        constraints: const [MinPerDay(min: 4, label: 'x')],
      );
      final p = solve(input)!;
      expect(p['a']!.day, p['b']!.day);
    });

    test('infeasible when the remainder cannot reach the minimum', () {
      // 5 lessons, max 4 per day (numSlots), min 4 → forced 4+1 split → the
      // 1-lesson day violates. No arrangement works.
      final input = SolverInput(
        numDays: 2,
        numSlots: 4,
        units: [for (var i = 0; i < 5; i++) single('u$i', 'K1', 'T$i')],
        constraints: const [MinPerDay(min: 4, label: 'x')],
      );
      expect(solve(input), isNull);
    });

    test('scoped to one class leaves other classes free', () {
      final input = SolverInput(
        numDays: 2,
        numSlots: 2,
        units: [single('a', 'K1', 'T1'), single('b', 'K1', 'T2'),
                single('c', 'K2', 'T3')],
        constraints: const [MinPerDay(classId: 'K1', min: 2, label: 'x')],
      );
      final p = solve(input)!;
      expect(p['a']!.day, p['b']!.day, reason: 'K1 bundled');
      // K2's single lesson is legal anywhere — feasibility alone proves it.
    });

    test('partial assignment prunes once the deficit exceeds unplaced units', () {
      const c = MinPerDay(min: 4, label: 'x');
      final units = {
        for (var i = 0; i < 6; i++) 'u$i': single('u$i', 'K1', 'T$i'),
      };
      // Days 0 and 1 hold 1 lesson each (deficit 3+3=6); only 4 units are
      // still unplaced → 6 > 4, dead branch.
      expect(
        c.permits(
          {'u0': const SlotCoord(0, 0), 'u1': const SlotCoord(1, 0)},
          units,
        ),
        isFalse,
      );
      // One placed lesson, 5 unplaced → deficit 3 ≤ 5, still repairable.
      expect(
        c.permits({'u0': const SlotCoord(0, 0)}, units),
        isTrue,
      );
    });
  });

  group('MaxGapsPerDay', () {
    // Three same-class lessons on one day with only 3 slots must be contiguous
    // (0 gaps); with 4 slots a 0-gap arrangement still exists. We assert the
    // constraint rejects a forced gap and accepts a contiguous block.
    test('rejects a day with more gaps than allowed (single teacher)', () {
      // One teacher, 2 lessons, 3 slots, 1 day → must be placed; with maxGaps 0
      // they must be adjacent (slots {0,1} or {1,2}), never {0,2}.
      final input = SolverInput(
        numDays: 1,
        numSlots: 3,
        units: [single('a', 'K1', 'T1'), single('b', 'K2', 'T1')],
        constraints: const [MaxGapsPerDay(resourceId: 'T1', maxGaps: 0, label: 'x')],
      );
      final p = solve(input)!;
      final slots = [p['a']!.slot, p['b']!.slot]..sort();
      expect(slots[1] - slots[0], 1, reason: 'adjacent, no gap');
    });

    test('all-teachers form (null resource) caps every teacher', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 3,
        units: [single('a', 'K1', 'T1'), single('b', 'K2', 'T1')],
        constraints: const [MaxGapsPerDay(maxGaps: 0, label: 'x')],
      );
      final p = solve(input)!;
      final slots = [p['a']!.slot, p['b']!.slot]..sort();
      expect(slots[1] - slots[0], 1);
    });

    test('partial assignment is pruned once the gaps can no longer be repaired',
        () {
      // Each still-unplaced unit fills at most one hole, so a day whose gap
      // count already exceeds maxGaps + unplaced is dead — permits must say so
      // *before* the resource is fully placed (judging only complete resources
      // pruned nothing and let the search exhaust its step budget).
      const c = MaxGapsPerDay(resourceId: 'T1', maxGaps: 2, label: 'x');
      final units = {
        'a': single('a', 'K1', 'T1'),
        'b': single('b', 'K2', 'T1'),
        'c': single('c', 'K3', 'T1'),
      };
      // Slots 0 and 7 → 6 gaps; 1 unplaced unit repairs at most 1 → ≥5 > 2.
      expect(
        c.permits(
            {'a': const SlotCoord(0, 0), 'b': const SlotCoord(0, 7)}, units),
        isFalse,
      );
      // Slots 0 and 4 → 3 gaps; 1 unplaced could reduce to 2 → still viable.
      expect(
        c.permits(
            {'a': const SlotCoord(0, 0), 'b': const SlotCoord(0, 4)}, units),
        isTrue,
      );
    });
  });

  group('NoGaps all-classes (null classId)', () {
    test('each class judged independently, contiguous per day', () {
      // K1 has 3 lessons (T1), K2 has 2 (T2); 1 day, 5 slots. With NoGaps(all),
      // each class must be contiguous. Different teachers/classes → can overlap
      // slots. Feasible; assert each class is a contiguous block.
      final input = SolverInput(
        numDays: 1,
        numSlots: 5,
        units: [
          single('a1', 'K1', 'T1'),
          single('a2', 'K1', 'T1'),
          single('a3', 'K1', 'T1'),
          single('b1', 'K2', 'T2'),
          single('b2', 'K2', 'T2'),
        ],
        constraints: const [NoGaps(label: 'x')], // null classId = all
      );
      final p = solve(input)!;
      List<int> daySlots(List<String> ids) =>
          [for (final id in ids) p[id]!.slot]..sort();
      final k1 = daySlots(['a1', 'a2', 'a3']);
      final k2 = daySlots(['b1', 'b2']);
      expect(k1.last - k1.first + 1, k1.length);
      expect(k2.last - k2.first + 1, k2.length);
    });
  });

  group('Soft (Weich) variant steers but never forbids', () {
    test('SoftForbidSlot avoids the slot when an alternative exists', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 2,
        units: [single('a', 'K1', 'T1')],
        softConstraints: const [
          SoftForbidSlot(resourceId: 'T1', slots: {0}, label: 'x'),
        ],
      );
      expect(solve(input)!['a']!.slot, 1, reason: 'steered off slot 0');
    });

    test('SoftForbidSlot still allows the slot when it is the only option', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 1,
        units: [single('a', 'K1', 'T1')],
        softConstraints: const [
          SoftForbidSlot(resourceId: 'T1', slots: {0}, label: 'x'),
        ],
      );
      expect(solve(input)!['a'], const SlotCoord(0, 0), reason: 'soft never forbids');
    });
  });

  group('StartsAtFirstSlot all-classes with exception', () {
    test('excepted class may start later', () {
      // K1 in scope (must start at slot 0), K2 excepted. 1 day, 2 slots,
      // both same teacher T1 → they cannot share a slot, so one is at 0 and the
      // other at 1. The excepted K2 may take slot 1; K1 must be 0.
      final input = SolverInput(
        numDays: 1,
        numSlots: 2,
        units: [single('a', 'K1', 'T1'), single('b', 'K2', 'T1')],
        constraints: const [
          StartsAtFirstSlot(exceptClassIds: {'K2'}, label: 'x'),
        ],
      );
      final p = solve(input)!;
      expect(p['a']!.slot, 0, reason: 'K1 in scope → first slot');
      expect(p['b']!.slot, 1);
    });
  });
}
