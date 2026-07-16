import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/planner/solver/plan_constraints.dart';
import 'package:stundenplanner/planner/solver/soft_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';
import 'package:stundenplanner/planner/solver/timetable_solver.dart';

// ── Builders ────────────────────────────────────────────────────────────────

PlacementUnit single(String id, String klasse, String teacher, {String? room}) =>
    PlacementUnit(id: id, members: [
      UnitMember(klasseId: klasse, teacherId: teacher, roomId: room),
    ]);

PlacementUnit combined(String id, String klasse, List<String> teachers,
        {String? room}) =>
    PlacementUnit(id: id, members: [
      for (final t in teachers)
        UnitMember(klasseId: klasse, teacherId: t, roomId: room),
    ]);

PlacementUnit paired(String id, Map<String, String> klasseToTeacher,
        {String? room}) =>
    PlacementUnit(id: id, members: [
      for (final e in klasseToTeacher.entries)
        UnitMember(klasseId: e.key, teacherId: e.value, roomId: room),
    ]);

/// Assert a feasible result actually satisfies every hard constraint (§3.2).
/// This is the real safety net: it would catch a solver that returns a
/// "plausible but invalid" placement — the exact failure the plan exists to
/// prevent.
void assertValid(SolverInput input, SolverResult result) {
  expect(result.feasible, isTrue, reason: 'expected a feasible plan');
  final placements = result.placements;
  final unitsById = {for (final u in input.units) u.id: u};

  expect(placements.length, input.units.length,
      reason: 'every unit must be placed exactly once');

  // Domain ranges.
  for (final coord in placements.values) {
    expect(coord.day, inInclusiveRange(0, input.numDays - 1));
    expect(coord.slot, inInclusiveRange(0, input.numSlots - 1));
  }

  // Per-slot resource occupancy, including obstacles, must be collision-free.
  final teacherAt = <SlotCoord, Set<String>>{};
  final klasseAt = <SlotCoord, Set<String>>{};
  final roomAt = <SlotCoord, Set<String>>{};

  void occupy(SlotCoord c, String? teacher, String klasse, String? room) {
    if (teacher != null) {
      final set = teacherAt[c] ??= {};
      expect(set.add(teacher), isTrue,
          reason: 'teacher $teacher double-booked at $c');
    }
    final ks = klasseAt[c] ??= {};
    // A combined unit puts ≥2 members in one class at one slot — that is one
    // unit, so we record the class once per unit, not per member.
    ks.add(klasse);
    if (room != null) {
      final rs = roomAt[c] ??= {};
      expect(rs.add(room), isTrue,
          reason: 'room $room cross-class double-booked at $c');
    }
  }

  for (final o in input.obstacles) {
    occupy(o.coord, o.teacherId, o.klasseId, o.roomId);
  }
  for (final entry in placements.entries) {
    final u = unitsById[entry.key]!;
    final c = entry.value;
    // Class occupancy: a class may appear at most once per slot across units.
    for (final k in u.klasseIds) {
      final ks = klasseAt[c] ??= {};
      expect(ks.add(k), isTrue, reason: 'class $k in two units at $c');
    }
    for (final m in u.members) {
      occupy(c, m.teacherId, m.klasseId, m.roomId);
    }
  }
}

void main() {
  final solver = TimetableSolver();

  group('feasible instances', () {
    test('trivial single unit places somewhere in range', () {
      final input = SolverInput(
        numDays: 5,
        numSlots: 8,
        units: [single('a', 'K1', 'T1')],
      );
      assertValid(input, solver.solve(input));
    });

    test('two units sharing a teacher land in different slots', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 2,
        units: [single('a', 'K1', 'T1'), single('b', 'K2', 'T1')],
      );
      final r = solver.solve(input);
      assertValid(input, r);
      expect(r.placements['a'], isNot(r.placements['b']));
    });

    test('combined unit (multi-teacher, one class) places as one slot', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 1,
        units: [combined('a', 'K1', ['T1', 'T2'])],
      );
      assertValid(input, solver.solve(input));
    });

    test('paired unit occupies one slot across two classes', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 1,
        units: [
          paired('a', {'K1': 'T1', 'K2': 'T2'}),
        ],
      );
      assertValid(input, solver.solve(input));
    });

    test('same room, different classes forced into different slots', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 2,
        units: [
          single('a', 'K1', 'T1', room: 'R1'),
          single('b', 'K2', 'T2', room: 'R1'),
        ],
      );
      final r = solver.solve(input);
      assertValid(input, r);
      expect(r.placements['a'], isNot(r.placements['b']));
    });

    test('tightly packed: one teacher, all slots used exactly', () {
      // 5 lessons, same teacher, exactly 5 slots → forced bijection.
      final input = SolverInput(
        numDays: 1,
        numSlots: 5,
        units: [for (var i = 0; i < 5; i++) single('u$i', 'K$i', 'T1')],
      );
      final r = solver.solve(input);
      assertValid(input, r);
      expect(r.placements.values.toSet().length, 5, reason: 'all distinct slots');
    });

    test('places around fixed obstacles', () {
      // T1 is occupied at (0,0) by an unselected class; our unit must avoid it.
      final input = SolverInput(
        numDays: 1,
        numSlots: 2,
        units: [single('a', 'K1', 'T1')],
        obstacles: const [
          FixedAssignment(klasseId: 'K9', teacherId: 'T1', coord: SlotCoord(0, 0)),
        ],
      );
      final r = solver.solve(input);
      assertValid(input, r);
      expect(r.placements['a'], const SlotCoord(0, 1));
    });

    test('larger realistic-ish instance stays feasible and valid', () {
      // 3 teachers, 6 classes, 24 lessons on a 5×8 grid.
      final units = <PlacementUnit>[];
      var n = 0;
      for (var k = 0; k < 6; k++) {
        for (var i = 0; i < 4; i++) {
          units.add(single('u${n++}', 'K$k', 'T${i % 3}'));
        }
      }
      final input = SolverInput(numDays: 5, numSlots: 8, units: units);
      assertValid(input, solver.solve(input));
    });
  });

  group('infeasible instances', () {
    test('more same-teacher lessons than slots', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 2,
        units: [
          single('a', 'K1', 'T1'),
          single('b', 'K2', 'T1'),
          single('c', 'K3', 'T1'),
        ],
      );
      expect(solver.solve(input).feasible, isFalse);
    });

    test('obstacle blocks the only slot', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 1,
        units: [single('a', 'K1', 'T1')],
        obstacles: const [
          FixedAssignment(klasseId: 'K9', teacherId: 'T1', coord: SlotCoord(0, 0)),
        ],
      );
      expect(solver.solve(input).feasible, isFalse);
    });

    test('room contention exceeds slot count', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 1,
        units: [
          single('a', 'K1', 'T1', room: 'R1'),
          single('b', 'K2', 'T2', room: 'R1'),
        ],
      );
      expect(solver.solve(input).feasible, isFalse);
    });

    test('paired unit conflicts with single on a shared class', () {
      // K1 needs both the paired lesson and the single, but only one slot.
      final input = SolverInput(
        numDays: 1,
        numSlots: 1,
        units: [
          paired('p', {'K1': 'T1', 'K2': 'T2'}),
          single('s', 'K1', 'T3'),
        ],
      );
      expect(solver.solve(input).feasible, isFalse);
    });
  });

  group('feasibility-first seeding under an objective', () {
    test('tight step budget returns the seeded plan instead of "no plan"', () {
      // 5 same-class lessons on one 8-slot day must form a contiguous block
      // (NoGaps, completion-checked). The soft cost makes exactly the middle
      // slots expensive, so branch-and-bound's cheapest-first ordering chases
      // scattered — always infeasible — placements first and cannot complete
      // a single plan within the tiny budget. Only the feasibility seed can:
      // without it the solver reported this trivially solvable instance as
      // infeasible (the failure mode behind the testdata replan bug).
      final input = SolverInput(
        numDays: 1,
        numSlots: 8,
        units: [for (var i = 0; i < 5; i++) single('u$i', 'K1', 'T1')],
        constraints: const [NoGaps(classId: 'K1', label: 'zusammen')],
        softConstraints: const [
          SoftForbidSlot(
              resourceId: 'T1', slots: {1, 2, 3}, weight: 10, label: 'teuer'),
        ],
      );
      var incumbents = 0;
      final tight = TimetableSolver(
        maxSteps: 60,
        onIncumbent: (_, _) => incumbents++,
      );
      final result = tight.solve(input);
      expect(result.feasible, isTrue,
          reason: 'the seed must stand in as the incumbent when the '
              'optimisation pass runs out of budget');
      expect(incumbents, greaterThanOrEqualTo(1),
          reason: 'the seed is delivered through onIncumbent so anytime '
              'callers can use it');
      final slots = [for (final c in result.placements.values) c.slot]..sort();
      expect(slots.last - slots.first + 1, slots.length,
          reason: 'the seeded plan still satisfies every hard constraint');
    });
  });
}
