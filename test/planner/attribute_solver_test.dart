import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/planner/blueprint_solver_adapter.dart';
import 'package:stundenplanner/planner/llm/constraint_spec.dart';
import 'package:stundenplanner/planner/plan_generation_service.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';
import 'package:stundenplanner/planner/solver/timetable_solver.dart';

/// Solver-side attribute time-disjointness (THEMENSPEICHER "Attribute need to
/// be considered", solver follow-up): two lessons whose attribute footprints
/// are disjoint in a shared category (e.g. 1. vs 2. Halbjahr) never co-occur
/// in the executed plan, so the solver may place them at the **same slot**
/// sharing a teacher or a room — mirroring the wall's
/// `attributesTimeDisjoint`. Class-slot occupancy stays hard (one unit per
/// class-slot) regardless of attributes.
void main() {
  // attributeId → categoryId lookup used by the adapter tests.
  const cats = {
    'hj1': 'catHj',
    'hj2': 'catHj',
    'woA': 'catWo',
    'woB': 'catWo',
  };

  // Footprints (category → attribute ids) used by the pure solver tests.
  const AttributeFootprint hj1 = {'catHj': {'hj1'}};
  const AttributeFootprint hj2 = {'catHj': {'hj2'}};
  const AttributeFootprint woA = {'catWo': {'woA'}};
  const AttributeFootprint none = {};

  group('footprintsTimeDisjoint', () {
    test('semantics over categories', () {
      expect(footprintsTimeDisjoint(hj1, hj2), isTrue);
      expect(footprintsTimeDisjoint(hj1, hj1), isFalse);
      expect(footprintsTimeDisjoint(hj1, woA), isFalse);
      expect(footprintsTimeDisjoint(none, hj1), isFalse);
      expect(footprintsTimeDisjoint(none, none), isFalse);
      // Spanning both halves overlaps either single half.
      expect(
        footprintsTimeDisjoint(const {'catHj': {'hj1', 'hj2'}}, hj1),
        isFalse,
      );
      // One disjoint category wins even when another overlaps.
      expect(
        footprintsTimeDisjoint(
          const {'catHj': {'hj1'}, 'catWo': {'woA'}},
          const {'catHj': {'hj2'}, 'catWo': {'woA'}},
        ),
        isTrue,
      );
      // Symmetry.
      expect(footprintsTimeDisjoint(hj2, hj1), isTrue);
    });

    test('attributeFootprintOf resolves categories, skips unknown ids', () {
      expect(attributeFootprintOf(const ['hj1', 'woA'], cats), {
        'catHj': {'hj1'},
        'catWo': {'woA'},
      });
      expect(attributeFootprintOf(const ['ghost'], cats), isEmpty);
      expect(attributeFootprintOf(const [], cats), isEmpty);
    });
  });

  group('PlacementUnit.conflictsWith', () {
    PlacementUnit unit(String id, String klasse, String teacher,
            {String? room, AttributeFootprint footprint = const {}}) =>
        PlacementUnit(id: id, members: [
          UnitMember(
              klasseId: klasse,
              teacherId: teacher,
              roomId: room,
              footprint: footprint),
        ]);

    test('shared teacher, disjoint footprints → no conflict', () {
      final a = unit('a', 'K1', 'T1', footprint: hj1);
      final b = unit('b', 'K2', 'T1', footprint: hj2);
      expect(a.conflictsWith(b), isFalse);
      expect(b.conflictsWith(a), isFalse);
    });

    test('shared teacher, overlapping / missing footprints → conflict', () {
      final a = unit('a', 'K1', 'T1', footprint: hj1);
      expect(a.conflictsWith(unit('b', 'K2', 'T1', footprint: hj1)), isTrue);
      expect(a.conflictsWith(unit('b', 'K2', 'T1')), isTrue);
      expect(a.conflictsWith(unit('b', 'K2', 'T1', footprint: woA)), isTrue);
    });

    test('shared room, disjoint footprints → no conflict', () {
      final a = unit('a', 'K1', 'T1', room: 'R1', footprint: hj1);
      final b = unit('b', 'K2', 'T2', room: 'R1', footprint: hj2);
      expect(a.conflictsWith(b), isFalse);
      expect(
        a.conflictsWith(unit('c', 'K2', 'T2', room: 'R1', footprint: hj1)),
        isTrue,
      );
    });

    test('shared class stays a conflict regardless of attributes', () {
      final a = unit('a', 'K1', 'T1', footprint: hj1);
      final b = unit('b', 'K1', 'T2', footprint: hj2);
      expect(a.conflictsWith(b), isTrue);
    });
  });

  group('TimetableSolver with footprints', () {
    test('same teacher shares the only slot when disjoint', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 1,
        units: [
          PlacementUnit(id: 'a', members: const [
            UnitMember(klasseId: 'K1', teacherId: 'T1', footprint: hj1),
          ]),
          PlacementUnit(id: 'b', members: const [
            UnitMember(klasseId: 'K2', teacherId: 'T1', footprint: hj2),
          ]),
        ],
      );
      final result = TimetableSolver().solve(input);
      expect(result.feasible, isTrue);
      expect(result.placements['a'], const SlotCoord(0, 0));
      expect(result.placements['b'], const SlotCoord(0, 0));
    });

    test('same teacher, overlapping footprints → infeasible on one slot', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 1,
        units: [
          PlacementUnit(id: 'a', members: const [
            UnitMember(klasseId: 'K1', teacherId: 'T1', footprint: hj1),
          ]),
          PlacementUnit(id: 'b', members: const [
            UnitMember(klasseId: 'K2', teacherId: 'T1', footprint: hj1),
          ]),
        ],
      );
      expect(TimetableSolver().solve(input).feasible, isFalse);
    });

    test('same room shares the only slot when disjoint', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 1,
        units: [
          PlacementUnit(id: 'a', members: const [
            UnitMember(
                klasseId: 'K1', teacherId: 'T1', roomId: 'R1', footprint: hj1),
          ]),
          PlacementUnit(id: 'b', members: const [
            UnitMember(
                klasseId: 'K2', teacherId: 'T2', roomId: 'R1', footprint: hj2),
          ]),
        ],
      );
      expect(TimetableSolver().solve(input).feasible, isTrue);
    });

    test('same class never shares a slot, even disjoint', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 1,
        units: [
          PlacementUnit(id: 'a', members: const [
            UnitMember(klasseId: 'K1', teacherId: 'T1', footprint: hj1),
          ]),
          PlacementUnit(id: 'b', members: const [
            UnitMember(klasseId: 'K1', teacherId: 'T2', footprint: hj2),
          ]),
        ],
      );
      expect(TimetableSolver().solve(input).feasible, isFalse);
    });

    test('disjoint unit may use a slot blocked by a teacher obstacle', () {
      SolverInput inputWith(AttributeFootprint unitFp) => SolverInput(
            numDays: 1,
            numSlots: 1,
            units: [
              PlacementUnit(id: 'a', members: [
                UnitMember(klasseId: 'K1', teacherId: 'T1', footprint: unitFp),
              ]),
            ],
            obstacles: const [
              FixedAssignment(
                klasseId: 'K2',
                teacherId: 'T1',
                coord: SlotCoord(0, 0),
                footprint: hj1,
              ),
            ],
          );
      expect(TimetableSolver().solve(inputWith(hj2)).feasible, isTrue);
      expect(TimetableSolver().solve(inputWith(hj1)).feasible, isFalse);
      expect(TimetableSolver().solve(inputWith(none)).feasible, isFalse);
    });

    test('disjoint unit may use a slot blocked by a room obstacle', () {
      SolverInput inputWith(AttributeFootprint unitFp) => SolverInput(
            numDays: 1,
            numSlots: 1,
            units: [
              PlacementUnit(id: 'a', members: [
                UnitMember(
                    klasseId: 'K1',
                    teacherId: 'T1',
                    roomId: 'R1',
                    footprint: unitFp),
              ]),
            ],
            obstacles: const [
              FixedAssignment(
                klasseId: 'K2',
                teacherId: 'T2',
                roomId: 'R1',
                coord: SlotCoord(0, 0),
                footprint: hj1,
              ),
            ],
          );
      expect(TimetableSolver().solve(inputWith(hj2)).feasible, isTrue);
      expect(TimetableSolver().solve(inputWith(hj1)).feasible, isFalse);
    });

    test('obstacle klasse blocks its slot regardless of attributes', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 1,
        units: [
          PlacementUnit(id: 'a', members: const [
            UnitMember(klasseId: 'K1', teacherId: 'T1', footprint: hj2),
          ]),
        ],
        obstacles: const [
          FixedAssignment(
            klasseId: 'K1',
            teacherId: 'T9',
            coord: SlotCoord(0, 0),
            footprint: hj1,
          ),
        ],
      );
      expect(TimetableSolver().solve(input).feasible, isFalse);
    });
  });

  group('adapter footprint threading', () {
    const adapter = BlueprintSolverAdapter();

    PreplanBlueprint bp(String id, String klasse, String teacher,
            {List<String> attrs = const []}) =>
        PreplanBlueprint(
          id: id,
          klasseId: klasse,
          kind: BlueprintKind.single,
          count: 1,
          members: [
            BlueprintMember(
                teacherId: teacher, klasseId: klasse, attributeIds: attrs),
          ],
        );

    test('buildInput resolves member and obstacle footprints', () {
      final input = adapter.buildInput(
        blueprints: [bp('b', 'K1', 'T1', attrs: ['hj1'])],
        klassenRaum: const {},
        numDays: 1,
        numSlots: 1,
        obstacles: [
          Stunde(
              klasseId: 'K2',
              day: 1,
              slot: 1,
              teacherId: 'T1',
              attributeIds: const ['hj2']),
        ],
        attributeCategories: cats,
      );
      expect(input.units.single.members.single.footprint, hj1);
      expect(input.obstacles.single.footprint, hj2);
      // End-to-end: the only slot is obstacle-blocked for T1, but the
      // blueprint's 1. Halbjahr is disjoint from the obstacle's 2. Halbjahr.
      expect(TimetableSolver().solve(input).feasible, isTrue);
    });

    test('unitsFromStunden resolves footprints', () {
      final placed = adapter.unitsFromStunden(
        [
          Stunde(
              id: 's1',
              klasseId: 'K1',
              day: 1,
              slot: 1,
              teacherId: 'T1',
              attributeIds: const ['hj1', 'ghost']),
        ],
        const {},
        attributeCategories: cats,
      );
      expect(placed.single.unit.members.single.footprint, hj1);
    });
  });

  group('capacityInfeasibility soundness', () {
    test('over-subscribed teacher without attributes is still diagnosed', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 1,
        units: [
          PlacementUnit(id: 'a', members: const [
            UnitMember(klasseId: 'K1', teacherId: 'T1'),
          ]),
          PlacementUnit(id: 'b', members: const [
            UnitMember(klasseId: 'K2', teacherId: 'T1'),
          ]),
        ],
      );
      final diag = capacityInfeasibility(input, const EntityCatalog());
      expect(diag, isNotNull);
      expect(diag!.reason, contains('Lehrkraft'));
    });

    test('disjoint pair suppresses the pigeonhole (no false "unlösbar")', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 1,
        units: [
          PlacementUnit(id: 'a', members: const [
            UnitMember(klasseId: 'K1', teacherId: 'T1', footprint: hj1),
          ]),
          PlacementUnit(id: 'b', members: const [
            UnitMember(klasseId: 'K2', teacherId: 'T1', footprint: hj2),
          ]),
        ],
      );
      // The instance is actually solvable (both lessons share the slot) —
      // the capacity check must not report it as over-subscribed.
      expect(TimetableSolver().solve(input).feasible, isTrue);
      expect(capacityInfeasibility(input, const EntityCatalog()), isNull);
    });

    test('disjoint unit/obstacle pair suppresses the pigeonhole', () {
      final input = SolverInput(
        numDays: 1,
        numSlots: 1,
        units: [
          PlacementUnit(id: 'a', members: const [
            UnitMember(klasseId: 'K1', teacherId: 'T1', footprint: hj2),
          ]),
        ],
        obstacles: const [
          FixedAssignment(
            klasseId: 'K2',
            teacherId: 'T1',
            coord: SlotCoord(0, 0),
            footprint: hj1,
          ),
        ],
      );
      expect(TimetableSolver().solve(input).feasible, isTrue);
      expect(capacityInfeasibility(input, const EntityCatalog()), isNull);
    });
  });
}
