import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/planner/blueprint_solver_adapter.dart';
import 'package:stundenplanner/planner/solver/plan_constraints.dart';
import 'package:stundenplanner/planner/solver/soft_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';
import 'package:stundenplanner/planner/solver/timetable_solver.dart';

Stunde st(String id, String klasse, int day, int slot, String teacher,
        {String? raum, String? coupling}) =>
    Stunde(
      id: id,
      klasseId: klasse,
      day: day,
      slot: slot,
      teacherId: teacher,
      raumId: raum,
      couplingGroupId: coupling,
    );

/// The chat-to-edit reverse mapping (§7): current `stunde` docs → solver units
/// (grouping multi-teacher cells and coupling groups), and a re-solve's result
/// back to the moved docs.
void main() {
  const adapter = BlueprintSolverAdapter();

  // `Stunde` docs are 1-based; the adapter maps them to 0-based solver coords
  // (doc − 1) and back (coord + 1). Unit ids embed the *doc* coords.
  test('groups stunden into cell / multi-teacher / coupling units', () {
    final units = adapter.unitsFromStunden(
      [
        st('s1', 'K1', 1, 1, 'T1'), // single cell
        st('m1', 'K2', 1, 2, 'T2'), // multi-teacher cell (K2,1,2)
        st('m2', 'K2', 1, 2, 'T3'), //   …same cell, second teacher
        st('c1', 'K3', 2, 3, 'T4', coupling: 'g'), // coupled pair
        st('c2', 'K4', 2, 3, 'T5', coupling: 'g'),
      ],
      const {'K1': 'R1', 'K2': null, 'K3': null, 'K4': null},
    );

    expect(units, hasLength(3));
    final byId = {for (final p in units) p.unit.id: p};

    final single = byId['cell:K1|1|1']!;
    expect(single.coord, const SlotCoord(0, 0));
    expect(single.unit.members.single.roomId, 'R1', reason: 'inherited room');

    final multi = byId['cell:K2|1|2']!;
    expect(multi.unit.teacherIds, {'T2', 'T3'});
    expect(multi.stunden.map((s) => s.id), containsAll(['m1', 'm2']));

    final coupled = byId['coupling:g']!;
    expect(coupled.coord, const SlotCoord(1, 2));
    expect(coupled.unit.klasseIds, {'K3', 'K4'});
  });

  test('movedStundenFromResult emits only changed docs, with new coords', () {
    final units = adapter.unitsFromStunden(
      [st('a', 'K1', 1, 1, 'T1'), st('b', 'K2', 1, 2, 'T2')],
      const {'K1': null, 'K2': null},
    );
    final byId = {for (final p in units) p.unit.id: p};

    // Pretend the solver moved unit a to (0,2) and left b at its 0-based (0,1).
    final result = SolverResult.feasible({
      'cell:K1|1|1': const SlotCoord(0, 2),
      'cell:K2|1|2': const SlotCoord(0, 1),
    });
    final moved = adapter.movedStundenFromResult(result: result, placedById: byId);

    expect(moved, hasLength(1), reason: 'only a moved');
    expect(moved.single.id, 'a');
    // 0-based solver coord (0,2) → 1-based doc (1,3).
    expect((moved.single.day, moved.single.slot), (1, 3));
  });

  test('round-trip: a pinned move re-solves and writes back the minimal set', () {
    // Current plan: three same-teacher singles at 1-based slots 1,2,3.
    final current = [
      st('a', 'K1', 1, 1, 'T1'),
      st('b', 'K2', 1, 2, 'T1'),
      st('c', 'K3', 1, 3, 'T1'),
    ];
    final placed = adapter.unitsFromStunden(current, const {
      'K1': null,
      'K2': null,
      'K3': null,
    });
    final byId = {for (final p in placed.toList()) p.unit.id: p};

    // Pin a to solver slot 2; keep the rest where they are.
    final result = TimetableSolver().solve(SolverInput(
      numDays: 1,
      numSlots: 3,
      units: [for (final p in placed) p.unit],
      constraints: [
        PinSlot(unitId: 'cell:K1|1|1', coord: const SlotCoord(0, 2), label: 'a'),
      ],
      softConstraints: [
        for (final p in placed)
          if (p.unit.id != 'cell:K1|1|1')
            KeepAtSlot(unitId: p.unit.id, coord: p.coord, label: 'keep'),
      ],
    ));
    expect(result.feasible, isTrue);

    final moved = adapter.movedStundenFromResult(result: result, placedById: byId);
    // a→solver slot 2 and c→solver slot 0 move; b stays at 1. Output is 1-based.
    final movedById = {for (final s in moved) s.id: (s.day, s.slot)};
    expect(movedById.keys, unorderedEquals(['a', 'c']));
    expect(movedById['a'], (1, 3));
    expect(movedById['c'], (1, 1));
  });
}
