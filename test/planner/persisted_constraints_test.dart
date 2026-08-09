import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/planner/llm/constraint_compiler.dart';
import 'package:stundenplanner/planner/llm/constraint_spec.dart';
import 'package:stundenplanner/planner/solver/plan_constraints.dart';
import 'package:stundenplanner/planner/solver/soft_constraints.dart';

void main() {
  group('constraintSpecFromJson round-trips every type', () {
    final specs = <ConstraintSpec>[
      const ForbidSlotSpec(resourceId: 'T1', slots: {0, 1}, days: {0}),
      const DayOffSpec(resourceId: 'T1', day: 2),
      const MaxPerDaySpec(resourceId: 'K1', max: 6),
      const NoGapsSpec(), // all classes
      const NoGapsSpec(classId: 'K1'),
      const StartsAtFirstSlotSpec(exceptClassIds: {'K2'}),
      const ConsecutiveSpec(blueprintId: 'b1', count: 3),
      const OnlyDaysSpec(resourceId: 'T1', days: {2}),
      const LatestSlotSpec(resourceId: 'T1', latestSlot: 3, days: {1}),
      const LatestSlotSpec(latestSlot: 5, days: {4}), // whole school
      const EarliestSlotSpec(resourceId: 'T1', earliestSlot: 2, days: {1}),
      const EarliestSlotSpec(earliestSlot: 0, days: {4}), // whole school
      const RoomAvailabilitySpec(roomId: 'R1', days: {1}, slots: {2, 3}),
      const MaxGapsPerDaySpec(maxGaps: 2), // all teachers
      const MaxGapsPerDaySpec(resourceId: 'T1', maxGaps: 1),
      const DoppelstundenSpec(), // all blueprints
      const DoppelstundenSpec(blueprintId: 'b1'),
      const MinPerDaySpec(min: 4), // all classes
      const MinPerDaySpec(classId: 'K1', min: 3),
      const PreferEarlySlotsSpec(classId: 'K1', weight: 2),
      const AvoidDaySpec(resourceId: 'T1', day: 4),
      const SpreadEvenlySpec(),
      // soft variants of the toggleable rules
      const ForbidSlotSpec(resourceId: 'T1', slots: {0}, soft: true, weight: 3),
      const DayOffSpec(resourceId: 'T1', day: 2, soft: true),
      const OnlyDaysSpec(resourceId: 'T1', days: {2}, soft: true),
      const LatestSlotSpec(resourceId: 'T1', latestSlot: 3, soft: true),
      const EarliestSlotSpec(resourceId: 'T1', earliestSlot: 2, soft: true),
      const RoomAvailabilitySpec(roomId: 'R1', days: {1}, slots: {2}, soft: true),
      const MaxPerDaySpec(resourceId: 'K1', max: 6, soft: true),
    ];

    for (final spec in specs) {
      test('${spec.type} survives toJson → constraintSpecFromJson', () {
        final back = constraintSpecFromJson(spec.toJson());
        expect(back, isNotNull, reason: '${spec.type} reconstructed');
        // The reconstructed spec re-serialises identically.
        expect(back!.toJson(), spec.toJson());
      });
    }

    test('unknown type yields null', () {
      expect(constraintSpecFromJson({'type': 'nope'}), isNull);
    });

    test('malformed payload yields null (no slots)', () {
      expect(constraintSpecFromJson({'type': 'forbidSlot', 'resource': 'T1'}),
          isNull);
    });
  });

  group('compiler unions room availability per room', () {
    test('two specs for one room become one constraint over the union', () {
      final compiled = compileConstraintSpecs(
        const [
          RoomAvailabilitySpec(roomId: 'R1', days: {1}, slots: {2, 3}),
          RoomAvailabilitySpec(roomId: 'R1', days: {4}, slots: {5}),
          RoomAvailabilitySpec(roomId: 'R2', days: {0}, slots: {0}),
        ],
        unitIdsByBlueprint: const {},
        catalog: const EntityCatalog(roomNames: {'R1': 'Halle', 'R2': 'R2'}),
      );
      final rooms = compiled.hard.whereType<RoomAvailability>().toList();
      expect(rooms.length, 2, reason: 'one constraint per room');
      final r1 = rooms.firstWhere((r) => r.roomId == 'R1');
      expect(r1.allowed.length, 3, reason: '(1,2),(1,3),(4,5)');
      expect(r1.label, contains('Halle'));
    });
  });

  group('compiler maps the new types', () {
    test('onlyDays/latestSlot/earliestSlot/maxGapsPerDay compile to hard constraints', () {
      final compiled = compileConstraintSpecs(
        const [
          OnlyDaysSpec(resourceId: 'T1', days: {2}),
          LatestSlotSpec(resourceId: 'T1', latestSlot: 3),
          EarliestSlotSpec(resourceId: 'T1', earliestSlot: 1),
          MaxGapsPerDaySpec(maxGaps: 2),
        ],
        unitIdsByBlueprint: const {},
        catalog: const EntityCatalog(),
      );
      expect(compiled.hard.whereType<OnlyDays>().length, 1);
      expect(compiled.hard.whereType<LatestSlot>().length, 1);
      expect(compiled.hard.whereType<EarliestSlot>().length, 1);
      expect(compiled.hard.whereType<MaxGapsPerDay>().length, 1);
    });
  });

  group('per-rule hard/soft routing', () {
    test('soft flag routes the toggleable rules to the soft list', () {
      final compiled = compileConstraintSpecs(
        const [
          ForbidSlotSpec(resourceId: 'T1', slots: {0}, soft: true),
          DayOffSpec(resourceId: 'T1', day: 1, soft: true),
          MaxPerDaySpec(resourceId: 'K1', max: 6, soft: true),
          OnlyDaysSpec(resourceId: 'T1', days: {2}, soft: true),
          LatestSlotSpec(resourceId: 'T1', latestSlot: 3, soft: true),
          EarliestSlotSpec(resourceId: 'T1', earliestSlot: 1, soft: true),
          RoomAvailabilitySpec(roomId: 'R1', days: {1}, slots: {2}, soft: true),
        ],
        unitIdsByBlueprint: const {},
        catalog: const EntityCatalog(),
      );
      expect(compiled.hard, isEmpty, reason: 'all seven are soft');
      expect(compiled.soft.whereType<SoftForbidSlot>().length, 1);
      expect(compiled.soft.whereType<AvoidDay>().length, 1); // soft dayOff
      expect(compiled.soft.whereType<SoftMaxPerDay>().length, 1);
      expect(compiled.soft.whereType<SoftOnlyDays>().length, 1);
      expect(compiled.soft.whereType<SoftLatestSlot>().length, 1);
      expect(compiled.soft.whereType<SoftEarliestSlot>().length, 1);
      expect(compiled.soft.whereType<SoftRoomAvailability>().length, 1);
    });

    test('hard (default) routes the same rules to the hard list', () {
      final compiled = compileConstraintSpecs(
        const [ForbidSlotSpec(resourceId: 'T1', slots: {0})],
        unitIdsByBlueprint: const {},
        catalog: const EntityCatalog(),
      );
      expect(compiled.hard.whereType<ForbidSlot>().length, 1);
      expect(compiled.soft, isEmpty);
    });
  });

  group('Doppelstunden compiles to Consecutive blocks', () {
    List<Consecutive> blocksFor(Map<String, List<String>> units) =>
        compileConstraintSpecs(
          const [DoppelstundenSpec()],
          unitIdsByBlueprint: units,
          catalog: const EntityCatalog(),
        ).hard.whereType<Consecutive>().toList();

    test('even count → pairs', () {
      final b = blocksFor({'x': ['x#0', 'x#1', 'x#2', 'x#3']});
      expect(b.length, 2);
      expect(b.every((c) => c.unitIds.length == 2), isTrue);
    });

    test('odd count → one triple + pairs', () {
      final b = blocksFor({'x': ['x#0', 'x#1', 'x#2', 'x#3', 'x#4']});
      expect(b.length, 2);
      expect(b.map((c) => c.unitIds.length).toList()..sort(), [2, 3]);
    });

    test('count 1 → no block (unavoidable single)', () {
      expect(blocksFor({'x': ['x#0']}), isEmpty);
    });

    test('scoped to one blueprint ignores the others', () {
      final compiled = compileConstraintSpecs(
        const [DoppelstundenSpec(blueprintId: 'x')],
        unitIdsByBlueprint: const {
          'x': ['x#0', 'x#1'],
          'y': ['y#0', 'y#1'],
        },
        catalog: const EntityCatalog(),
      );
      final blocks = compiled.hard.whereType<Consecutive>().toList();
      expect(blocks.length, 1);
      expect(blocks.single.unitIds, ['x#0', 'x#1']);
    });
  });
}
