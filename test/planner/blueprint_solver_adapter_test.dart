import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/planner/blueprint_solver_adapter.dart';
import 'package:stundenplanner/planner/solver/timetable_solver.dart';

PreplanBlueprint single(String id, String klasse, String teacher,
        {String? raum, int count = 1}) =>
    PreplanBlueprint(
      id: id,
      klasseId: klasse,
      kind: BlueprintKind.single,
      count: count,
      members: [BlueprintMember(teacherId: teacher, klasseId: klasse, raumId: raum)],
    );

PreplanBlueprint pairedBp(String id, Map<String, String> klasseToTeacher) =>
    PreplanBlueprint(
      id: id,
      klasseId: (klasseToTeacher.keys.toList()..sort()).first,
      kind: BlueprintKind.paired,
      count: 1,
      members: [
        for (final e in klasseToTeacher.entries)
          BlueprintMember(teacherId: e.value, klasseId: e.key),
      ],
    );

void main() {
  const adapter = BlueprintSolverAdapter();

  test('count = n expands to n units with stable ids', () {
    final input = adapter.buildInput(
      blueprints: [single('bp', 'K1', 'T1', count: 3)],
      klassenRaum: const {},
      numDays: 5,
      numSlots: 8,
    );
    expect(input.units.map((u) => u.id), ['bp#0', 'bp#1', 'bp#2']);
  });

  test('effective room = member.raumId ?? klassenRaum', () {
    final input = adapter.buildInput(
      blueprints: [
        single('a', 'K1', 'T1'), // inherits
        single('b', 'K2', 'T2', raum: 'Explicit'),
      ],
      klassenRaum: const {'K1': 'Inherited', 'K2': 'Inherited'},
      numDays: 5,
      numSlots: 8,
    );
    expect(input.units[0].members.single.roomId, 'Inherited');
    expect(input.units[1].members.single.roomId, 'Explicit');
  });

  test('paired blueprint becomes a single multi-class unit', () {
    final input = adapter.buildInput(
      blueprints: [pairedBp('p', {'K1': 'T1', 'K2': 'T2'})],
      klassenRaum: const {},
      numDays: 5,
      numSlots: 8,
    );
    expect(input.units.length, 1);
    expect(input.units.single.klasseIds, {'K1', 'K2'});
  });

  test('obstacles carry resolved effective room', () {
    final input = adapter.buildInput(
      blueprints: const [],
      klassenRaum: const {'K9': 'RoomA'},
      numDays: 5,
      numSlots: 8,
      obstacles: [
        Stunde(klasseId: 'K9', day: 1, slot: 2, teacherId: 'T9'),
      ],
    );
    final o = input.obstacles.single;
    expect(o.roomId, 'RoomA');
    // 1-based doc (day 1, slot 2) → 0-based solver coord (0, 1).
    expect(o.coord.day, 0);
    expect(o.coord.slot, 1);
  });

  test('parseUnitId round-trips', () {
    final parsed = adapter.parseUnitId('bp-123#2');
    expect(parsed?.blueprintId, 'bp-123');
    expect(parsed?.occurrence, 2);
    expect(adapter.parseUnitId('no-hash'), isNull);
  });

  group('resultToStunden mapping', () {
    test('single/combined produce uncoupled stunden at the placed slot', () {
      final blueprints = [
        single('math', 'K1', 'T1'),
        PreplanBlueprint(
          id: 'combo',
          klasseId: 'K1',
          kind: BlueprintKind.combined,
          members: [
            BlueprintMember(teacherId: 'T2', klasseId: 'K1'),
            BlueprintMember(teacherId: 'T3', klasseId: 'K1'),
          ],
        ),
      ];
      final input = adapter.buildInput(
        blueprints: blueprints,
        klassenRaum: const {},
        numDays: 1,
        numSlots: 8,
      );
      final result = TimetableSolver().solve(input);
      var n = 0;
      final stunden = adapter.resultToStunden(
        result: result,
        blueprintsById: {for (final b in blueprints) b.id!: b},
        newStundeId: () => 's${n++}',
        newCouplingGroupId: () => fail('no coupling expected'),
      );
      // 1 (math) + 2 (combined members) = 3 docs, none coupled.
      expect(stunden.length, 3);
      expect(stunden.every((s) => s.couplingGroupId == null), isTrue);
      // The two combined members share one slot.
      final combo = stunden.where((s) => s.teacherId != 'T1').toList();
      expect(combo[0].day, combo[1].day);
      expect(combo[0].slot, combo[1].slot);
    });

    test('paired unit yields members sharing one fresh couplingGroupId', () {
      final bp = pairedBp('sport', {'K1': 'T1', 'K2': 'T2'});
      final input = adapter.buildInput(
        blueprints: [bp],
        klassenRaum: const {},
        numDays: 1,
        numSlots: 8,
      );
      final result = TimetableSolver().solve(input);
      final stunden = adapter.resultToStunden(
        result: result,
        blueprintsById: {bp.id!: bp},
        newStundeId: () => 'irrelevant',
        newCouplingGroupId: () => 'GRP',
      );
      expect(stunden.length, 2);
      expect(stunden.map((s) => s.couplingGroupId), ['GRP', 'GRP']);
      expect(stunden.map((s) => s.klasseId).toSet(), {'K1', 'K2'});
      expect(stunden[0].day, stunden[1].day);
      expect(stunden[0].slot, stunden[1].slot);
    });

    test('inherited room stays null on the doc (not the resolved room)', () {
      final bp = single('a', 'K1', 'T1'); // no explicit raum
      final input = adapter.buildInput(
        blueprints: [bp],
        klassenRaum: const {'K1': 'InheritedRoom'},
        numDays: 1,
        numSlots: 8,
      );
      final result = TimetableSolver().solve(input);
      final stunden = adapter.resultToStunden(
        result: result,
        blueprintsById: {bp.id!: bp},
        newStundeId: () => 's',
        newCouplingGroupId: () => 'g',
      );
      expect(stunden.single.raumId, isNull,
          reason: 'doc keeps inheriting; effective room resolved at render');
    });

    test('explicit room is preserved on the doc', () {
      final bp = single('a', 'K1', 'T1', raum: 'Lab');
      final input = adapter.buildInput(
        blueprints: [bp],
        klassenRaum: const {'K1': 'InheritedRoom'},
        numDays: 1,
        numSlots: 8,
      );
      final result = TimetableSolver().solve(input);
      final stunden = adapter.resultToStunden(
        result: result,
        blueprintsById: {bp.id!: bp},
        newStundeId: () => 's',
        newCouplingGroupId: () => 'g',
      );
      expect(stunden.single.raumId, 'Lab');
    });

    test('count = n yields n distinct coupling groups for paired', () {
      final bp = PreplanBlueprint(
        id: 'p',
        klasseId: 'K1',
        kind: BlueprintKind.paired,
        count: 2,
        members: [
          BlueprintMember(teacherId: 'T1', klasseId: 'K1'),
          BlueprintMember(teacherId: 'T2', klasseId: 'K2'),
        ],
      );
      final input = adapter.buildInput(
        blueprints: [bp],
        klassenRaum: const {},
        numDays: 1,
        numSlots: 8,
      );
      final result = TimetableSolver().solve(input);
      var g = 0;
      final stunden = adapter.resultToStunden(
        result: result,
        blueprintsById: {bp.id!: bp},
        newStundeId: () => 'irrelevant',
        newCouplingGroupId: () => 'GRP${g++}',
      );
      expect(stunden.length, 4); // 2 occurrences × 2 members
      // Two distinct groups, each with exactly two members.
      final groups = <String, int>{};
      for (final s in stunden) {
        groups[s.couplingGroupId!] = (groups[s.couplingGroupId!] ?? 0) + 1;
      }
      expect(groups, {'GRP0': 2, 'GRP1': 2});
    });
  });

  test('end-to-end: adapter output solves and maps back to blueprints', () {
    final blueprints = [
      single('math', 'K1', 'T1', count: 2),
      single('eng', 'K1', 'T2', count: 2),
      pairedBp('sport', {'K1': 'T3', 'K2': 'T3b'}),
    ];
    final input = adapter.buildInput(
      blueprints: blueprints,
      klassenRaum: const {},
      numDays: 1,
      numSlots: 8,
    );
    final result = TimetableSolver().solve(input);
    expect(result.feasible, isTrue);

    // Every placement maps back to a real blueprint occurrence.
    for (final unitId in result.placements.keys) {
      final parsed = adapter.parseUnitId(unitId)!;
      expect(blueprints.any((b) => b.id == parsed.blueprintId), isTrue);
    }
    // K1 has 5 distinct lessons (2 math + 2 eng + 1 sport) → 5 distinct slots.
    final k1Slots = {
      for (final e in result.placements.entries)
        if (!e.key.startsWith('sport')) e.value,
    };
    expect(k1Slots.length, 4); // the four K1 singles
  });
}
