import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/planner/llm/constraint_compiler.dart';
import 'package:stundenplanner/planner/llm/constraint_parser.dart';
import 'package:stundenplanner/planner/llm/constraint_spec.dart';
import 'package:stundenplanner/planner/plan_generation_service.dart';
import 'package:stundenplanner/planner/plan_request.dart';
import 'package:stundenplanner/planner/solver/plan_constraints.dart';
import 'package:stundenplanner/planner/solver/soft_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';
import 'package:stundenplanner/planner/solver/timetable_solver.dart';

// The `block` rule (THEMENSPEICHER "Stunden als Block") — parser, compiler,
// preflight, label mapping, round-trip, and one end-to-end solve.

const catalog = EntityCatalog(
  classNames: {'k-ebt': 'EBT', 'k-eit': 'EIT'},
  teacherNames: {'t-meier': 'Meier', 't-schulze': 'Schulze'},
  fachNames: {'f-eng': 'Englisch', 'f-ft': 'Fachtheorie'},
  numDays: 5,
  slotsPerDay: 8,
);

BlueprintScope sc({
  Set<String> k = const {},
  Set<String> t = const {},
  Set<String> f = const {},
}) =>
    (klasseIds: k, teacherIds: t, fachIds: f);

/// Compile [spec] and return the emitted `Consecutive` runs (unit-id lists).
List<List<String>> runs(
  BlockSpec spec, {
  required Map<String, List<String>> units,
  required Map<String, BlueprintScope> scopes,
}) =>
    compileConstraintSpecs(
      [spec],
      unitIdsByBlueprint: units,
      catalog: catalog,
      blueprintScopes: scopes,
    ).hard.whereType<Consecutive>().map((c) => c.unitIds).toList();

void main() {
  group('parser', () {
    test('teacher+class, all mode', () {
      final r = parseConstraintSpecs([
        {'type': 'block', 'class': 'k-ebt', 'teachers': ['t-meier'], 'mode': 'all'},
      ], catalog);
      final s = r.specs.single as BlockSpec;
      expect(s.mode, BlockMode.all);
      expect(s.classId, 'k-ebt');
      expect(s.teacherIds, {'t-meier'});
      expect(s.fachId, isNull);
      expect(s.count, isNull);
      expect(r.hasRejections, isFalse);
    });

    test('count mode carries the count', () {
      final s = parseConstraintSpecs([
        {'type': 'block', 'class': 'k-ebt', 'teachers': ['t-meier'], 'mode': 'count', 'count': 4},
      ], catalog).specs.single as BlockSpec;
      expect(s.mode, BlockMode.count);
      expect(s.count, 4);
    });

    test('blocks mode carries the block size', () {
      final s = parseConstraintSpecs([
        {'type': 'block', 'class': 'k-ebt', 'mode': 'blocks', 'count': 4},
      ], catalog).specs.single as BlockSpec;
      expect(s.mode, BlockMode.blocks);
      expect(s.count, 4);
    });

    test('fach scope without a class (no-class rule)', () {
      final s = parseConstraintSpecs([
        {'type': 'block', 'teachers': ['t-meier'], 'fach': 'f-ft', 'mode': 'all'},
      ], catalog).specs.single as BlockSpec;
      expect(s.classId, isNull);
      expect(s.teacherIds, {'t-meier'});
      expect(s.fachId, 'f-ft');
    });

    test('two teachers → both required', () {
      final s = parseConstraintSpecs([
        {
          'type': 'block',
          'class': 'k-ebt',
          'teachers': ['t-meier', 't-schulze'],
          'mode': 'all',
        },
      ], catalog).specs.single as BlockSpec;
      expect(s.teacherIds, {'t-meier', 't-schulze'});
    });

    test('empty scope → unsupported, no spec', () {
      final r = parseConstraintSpecs([
        {'type': 'block', 'mode': 'all'},
      ], catalog);
      expect(r.specs, isEmpty);
      expect(r.unsupported, isNotEmpty);
    });

    test('count/blocks below 2 → unsupported', () {
      final r = parseConstraintSpecs([
        {'type': 'block', 'class': 'k-ebt', 'mode': 'count', 'count': 1},
      ], catalog);
      expect(r.specs, isEmpty);
      expect(r.unsupported, isNotEmpty);
    });

    test('invalid mode → unsupported', () {
      final r = parseConstraintSpecs([
        {'type': 'block', 'class': 'k-ebt', 'mode': 'nope'},
      ], catalog);
      expect(r.specs, isEmpty);
      expect(r.unsupported, isNotEmpty);
    });

    test('unknown class → unresolved', () {
      final r = parseConstraintSpecs([
        {'type': 'block', 'class': 'k-zzz', 'mode': 'all'},
      ], catalog);
      expect(r.specs, isEmpty);
      expect(r.unresolved, isNotEmpty);
    });

    test('unknown fach → unresolved', () {
      final r = parseConstraintSpecs([
        {'type': 'block', 'fach': 'f-zzz', 'mode': 'all'},
      ], catalog);
      expect(r.specs, isEmpty);
      expect(r.unresolved, isNotEmpty);
    });
  });

  group('compiler — scope matching', () {
    test('teacher+class gathers the blueprint units into one run', () {
      expect(
        runs(
          const BlockSpec(
              classId: 'k-ebt', teacherIds: {'t-meier'}, mode: BlockMode.all),
          units: {'bp1': ['bp1#0', 'bp1#1', 'bp1#2']},
          scopes: {'bp1': sc(k: {'k-ebt'}, t: {'t-meier'}, f: {'f-ft'})},
        ),
        [['bp1#0', 'bp1#1', 'bp1#2']],
      );
    });

    test('fach+class merges multiple blueprints of one class into one run', () {
      expect(
        runs(
          const BlockSpec(
              classId: 'k-ebt', fachId: 'f-eng', mode: BlockMode.all),
          units: {'bp1': ['bp1#0', 'bp1#1'], 'bp2': ['bp2#0']},
          scopes: {
            'bp1': sc(k: {'k-ebt'}, t: {'t-meier'}, f: {'f-eng'}),
            'bp2': sc(k: {'k-ebt'}, t: {'t-schulze'}, f: {'f-eng'}),
          },
        ),
        [['bp1#0', 'bp1#1', 'bp2#0']],
      );
    });

    test('two-teacher scope matches only the joint blueprint', () {
      expect(
        runs(
          const BlockSpec(
              classId: 'k-ebt',
              teacherIds: {'t-meier', 't-schulze'},
              mode: BlockMode.all),
          units: {'bpc': ['bpc#0', 'bpc#1'], 'bps': ['bps#0']},
          scopes: {
            'bpc': sc(k: {'k-ebt'}, t: {'t-meier', 't-schulze'}),
            'bps': sc(k: {'k-ebt'}, t: {'t-meier'}),
          },
        ),
        [['bpc#0', 'bpc#1']],
      );
    });

    test('single-teacher scope matches every blueprint involving them', () {
      expect(
        runs(
          const BlockSpec(
              classId: 'k-ebt', teacherIds: {'t-meier'}, mode: BlockMode.all),
          units: {'bpc': ['bpc#0', 'bpc#1'], 'bps': ['bps#0']},
          scopes: {
            'bpc': sc(k: {'k-ebt'}, t: {'t-meier', 't-schulze'}),
            'bps': sc(k: {'k-ebt'}, t: {'t-meier'}),
          },
        ),
        [['bpc#0', 'bpc#1', 'bps#0']],
      );
    });

    test('no class → one independent run per matched class', () {
      expect(
        runs(
          const BlockSpec(
              teacherIds: {'t-meier'}, fachId: 'f-ft', mode: BlockMode.all),
          units: {'bp1': ['bp1#0', 'bp1#1'], 'bp2': ['bp2#0', 'bp2#1']},
          scopes: {
            'bp1': sc(k: {'k-ebt'}, t: {'t-meier'}, f: {'f-ft'}),
            'bp2': sc(k: {'k-eit'}, t: {'t-meier'}, f: {'f-ft'}),
          },
        ),
        [['bp1#0', 'bp1#1'], ['bp2#0', 'bp2#1']],
      );
    });

    test('all mode with a single unit emits no run', () {
      expect(
        runs(
          const BlockSpec(classId: 'k-ebt', mode: BlockMode.all),
          units: {'bp1': ['bp1#0']},
          scopes: {'bp1': sc(k: {'k-ebt'})},
        ),
        isEmpty,
      );
    });
  });

  group('compiler — modes', () {
    final units = {'bp': ['bp#0', 'bp#1', 'bp#2', 'bp#3', 'bp#4']};
    final scopes = {'bp': sc(k: {'k-ebt'}, t: {'t-meier'})};

    test('count takes the first N', () {
      expect(
        runs(
          const BlockSpec(
              classId: 'k-ebt', mode: BlockMode.count, count: 3),
          units: units,
          scopes: scopes,
        ),
        [['bp#0', 'bp#1', 'bp#2']],
      );
    });

    test('count drops when fewer units than N are available', () {
      expect(
        runs(
          const BlockSpec(
              classId: 'k-ebt', mode: BlockMode.count, count: 4),
          units: {'bp': ['bp#0', 'bp#1']},
          scopes: scopes,
        ),
        isEmpty,
      );
    });

    test('blocks partitions with a small trailing remainder left free', () {
      // 5 units, size 2 → [0,1],[2,3]; a lone #4 stays free.
      expect(
        runs(
          const BlockSpec(
              classId: 'k-ebt', mode: BlockMode.blocks, count: 2),
          units: units,
          scopes: scopes,
        ),
        [['bp#0', 'bp#1'], ['bp#2', 'bp#3']],
      );
    });

    test('blocks keeps a trailing remainder of ≥2 as its own block', () {
      // 6 units, size 4 → [0..3] + [4,5].
      expect(
        runs(
          const BlockSpec(
              classId: 'k-ebt', mode: BlockMode.blocks, count: 4),
          units: {'bp': ['bp#0', 'bp#1', 'bp#2', 'bp#3', 'bp#4', 'bp#5']},
          scopes: scopes,
        ),
        [['bp#0', 'bp#1', 'bp#2', 'bp#3'], ['bp#4', 'bp#5']],
      );
    });
  });

  group('preflight — consecutiveInfeasibility', () {
    test('flags a run longer than a day and names the rule', () {
      final r = consecutiveInfeasibility(SolverInput(
        numDays: 1,
        numSlots: 3,
        units: [
          for (final id in ['a', 'b', 'c', 'd'])
            PlacementUnit(
                id: id,
                members: [const UnitMember(klasseId: 'k-ebt', teacherId: 't-meier')]),
        ],
        constraints: const [
          Consecutive(unitIds: ['a', 'b', 'c', 'd'], label: 'EBT · Meier: am Stück'),
        ],
      ));
      expect(r, isNotNull);
      expect(r!.ruleLabels, ['EBT · Meier: am Stück']);
      expect(r.reason, contains('4 Stunden'));
    });

    test('passes when the run fits within a day', () {
      final r = consecutiveInfeasibility(SolverInput(
        numDays: 1,
        numSlots: 3,
        units: [
          for (final id in ['a', 'b', 'c'])
            PlacementUnit(
                id: id,
                members: [const UnitMember(klasseId: 'k-ebt', teacherId: 't-meier')]),
        ],
        constraints: const [Consecutive(unitIds: ['a', 'b', 'c'], label: 'x')],
      ));
      expect(r, isNull);
    });
  });

  group('label', () {
    test('names the teacher(s) in scope', () {
      const spec = BlockSpec(
        classId: 'k-ebt',
        teacherIds: {'t-meier', 't-schulze'},
        mode: BlockMode.all,
      );
      expect(spec.label(catalog),
          'EBT · Meier+Schulze: am Stück (direkt hintereinander)');
    });

    test('names the fach in scope', () {
      const spec = BlockSpec(
          classId: 'k-ebt', fachId: 'f-eng', mode: BlockMode.blocks, count: 4);
      expect(spec.label(catalog), 'EBT · Englisch: in 4er-Blöcken');
    });

    test('class-only block spells out that it covers every lesson', () {
      const spec = BlockSpec(classId: 'k-ebt', mode: BlockMode.all);
      expect(spec.label(catalog), contains('alle Stunden'));
    });
  });

  group('label mapping (relax dialog)', () {
    test('constraintSpecsByLabel joins a Consecutive label back to the BlockSpec',
        () {
      const spec = BlockSpec(
          classId: 'k-ebt', teacherIds: {'t-meier'}, mode: BlockMode.all);
      final map = constraintSpecsByLabel([spec], catalog);
      expect(map[spec.label(catalog)], contains(spec));
    });
  });

  group('round-trip', () {
    test('toJson → constraintSpecFromJson preserves every field', () {
      const spec = BlockSpec(
        classId: 'k-ebt',
        teacherIds: {'t-meier', 't-schulze'},
        fachId: 'f-eng',
        mode: BlockMode.blocks,
        count: 4,
      );
      final back = constraintSpecFromJson(spec.toJson()) as BlockSpec;
      expect(back.classId, 'k-ebt');
      expect(back.teacherIds, {'t-meier', 't-schulze'});
      expect(back.fachId, 'f-eng');
      expect(back.mode, BlockMode.blocks);
      expect(back.count, 4);
    });

    test('all mode drops the count on decode', () {
      const spec = BlockSpec(classId: 'k-ebt', mode: BlockMode.all);
      final back = constraintSpecFromJson(spec.toJson()) as BlockSpec;
      expect(back.mode, BlockMode.all);
      expect(back.count, isNull);
    });
  });

  group('end-to-end via buildPlanRequest + solver', () {
    test('a block=all rule places the class run contiguously on one day', () {
      final bp = PreplanBlueprint(
        id: 'bp',
        klasseId: 'k-ebt',
        kind: BlueprintKind.single,
        count: 3,
        members: [
          BlueprintMember(teacherId: 't-meier', klasseId: 'k-ebt', fachId: 'f-ft'),
        ],
      );
      final req = buildPlanRequest(
        allBlueprints: [bp],
        realRaw: const {},
        klassenRaum: const {'k-ebt': null},
        allStunden: const [],
        selectedKlasseIds: {'k-ebt'},
        mode: GenerateMode.replace,
        numDays: 5,
        numSlots: 8,
        constraintSpecs: const [
          BlockSpec(classId: 'k-ebt', mode: BlockMode.all),
        ],
        catalog: catalog,
      );
      // The block rule compiled into a hard Consecutive over all 3 units.
      expect(req.input.constraints.whereType<Consecutive>(), hasLength(1));

      final result = TimetableSolver().solve(req.input);
      expect(result.feasible, isTrue);
      final coords = [
        for (final i in [0, 1, 2]) result.placements['bp#$i']!,
      ];
      expect(coords.map((c) => c.day).toSet(), hasLength(1),
          reason: 'all three share a day');
      final slots = coords.map((c) => c.slot).toList()..sort();
      expect(slots.last - slots.first, 2, reason: 'contiguous 3-slot run');
    });
  });

  group('soft block (Hart/Weich)', () {
    test('block is Hart/Weich-toggleable — the sidebar button stays enabled', () {
      expect(constraintTypeSupportsSoft(ConstraintSpec.block), isTrue);
    });

    test('parser reads the soft flag', () {
      final s = parseConstraintSpecs([
        {
          'type': 'block',
          'class': 'k-ebt',
          'teachers': ['t-meier'],
          'mode': 'all',
          'soft': true,
        },
      ], catalog).specs.single as BlockSpec;
      expect(s.soft, isTrue);
    });

    test('soft round-trips with its weight', () {
      const spec = BlockSpec(
        classId: 'k-ebt',
        teacherIds: {'t-meier'},
        mode: BlockMode.blocks,
        count: 4,
        soft: true,
        weight: 3,
      );
      final back = constraintSpecFromJson(spec.toJson()) as BlockSpec;
      expect(back.soft, isTrue);
      expect(back.weight, 3);
      expect(back.mode, BlockMode.blocks);
      expect(back.count, 4);
    });

    test('soft label reads "möglichst"', () {
      const spec = BlockSpec(
          classId: 'k-ebt', teacherIds: {'t-meier'}, mode: BlockMode.all, soft: true);
      expect(spec.label(catalog), 'EBT · Meier: möglichst am Stück');
    });

    test('soft block compiles to SoftConsecutive, not a hard Consecutive', () {
      final compiled = compileConstraintSpecs(
        [
          const BlockSpec(
              classId: 'k-ebt',
              teacherIds: {'t-meier'},
              mode: BlockMode.all,
              soft: true),
        ],
        unitIdsByBlueprint: {'bp1': ['bp1#0', 'bp1#1', 'bp1#2']},
        catalog: catalog,
        blueprintScopes: {'bp1': sc(k: {'k-ebt'}, t: {'t-meier'})},
      );
      expect(compiled.hard.whereType<Consecutive>(), isEmpty);
      final softC = compiled.soft.whereType<SoftConsecutive>().single;
      expect(softC.unitIds, ['bp1#0', 'bp1#1', 'bp1#2']);
    });

    test('a soft block is never an infeasibility culprit', () {
      const spec = BlockSpec(
          classId: 'k-ebt', teacherIds: {'t-meier'}, mode: BlockMode.all, soft: true);
      // Not mapped (can't be relaxed — it's a penalty, not a hard rule)…
      expect(constraintSpecsByLabel([spec], catalog), isEmpty);
      // …and the run-length preflight only scans hard Consecutive, so a long
      // soft run is allowed rather than rejected.
      final r = consecutiveInfeasibility(SolverInput(
        numDays: 1,
        numSlots: 3,
        units: [
          for (final id in ['a', 'b', 'c', 'd'])
            PlacementUnit(
                id: id,
                members: [const UnitMember(klasseId: 'k-ebt', teacherId: 't-meier')]),
        ],
        softConstraints: [
          SoftConsecutive(unitIds: const ['a', 'b', 'c', 'd'], label: 'x'),
        ],
      ));
      expect(r, isNull);
    });
  });

  group('SoftConsecutive cost (completion lump)', () {
    SoftConsecutive c({int weight = 1}) =>
        SoftConsecutive(unitIds: const ['a', 'b', 'c'], weight: weight, label: 'x');
    final unitsById = {
      for (final id in ['a', 'b', 'c'])
        id: PlacementUnit(
            id: id,
            members: [const UnitMember(klasseId: 'k-ebt', teacherId: 't-meier')]),
    };
    // a & b already placed contiguously at slots 0,1 on day 0.
    const ab = {'a': SlotCoord(0, 0), 'b': SlotCoord(0, 1)};

    test('a non-member costs nothing', () {
      final x = PlacementUnit(
          id: 'x', members: [const UnitMember(klasseId: 'k', teacherId: 't')]);
      expect(c().costFor(x, const SlotCoord(0, 0), const {}, unitsById), 0);
    });

    test('0 while the block is still incomplete (lump only at the last member)',
        () {
      expect(
        c().costFor(unitsById['b']!, const SlotCoord(0, 3),
            const {'a': SlotCoord(0, 0)}, unitsById),
        0,
      );
    });

    test('a contiguous run costs 0', () {
      expect(c().costFor(unitsById['c']!, const SlotCoord(0, 2), ab, unitsById), 0);
    });

    test('a within-day gap is penalised', () {
      // slots 0,1,4 → span 5, count 3 → 2 holes.
      expect(c().costFor(unitsById['c']!, const SlotCoord(0, 4), ab, unitsById), 2);
    });

    test('a day-split costs more than a gap', () {
      // day0 {0,1}, day1 {0} → one extra day × N(=3).
      expect(c().costFor(unitsById['c']!, const SlotCoord(1, 0), ab, unitsById), 3);
    });

    test('weight scales the penalty', () {
      expect(
          c(weight: 2).costFor(unitsById['c']!, const SlotCoord(0, 4), ab, unitsById),
          4);
    });

    test('upperBound is a positive ceiling', () {
      // (min(3,5) − 1) × 3 + 8 = 14.
      expect(c().upperBound(5, 8, unitsById), 14);
    });
  });

  group('end-to-end soft block', () {
    test('a weich block=all lands contiguously when the grid is free', () {
      final bp = PreplanBlueprint(
        id: 'bp',
        klasseId: 'k-ebt',
        kind: BlueprintKind.single,
        count: 3,
        members: [BlueprintMember(teacherId: 't-meier', klasseId: 'k-ebt')],
      );
      final req = buildPlanRequest(
        allBlueprints: [bp],
        realRaw: const {},
        klassenRaum: const {'k-ebt': null},
        allStunden: const [],
        selectedKlasseIds: {'k-ebt'},
        mode: GenerateMode.replace,
        numDays: 5,
        numSlots: 8,
        constraintSpecs: const [
          BlockSpec(classId: 'k-ebt', mode: BlockMode.all, soft: true),
        ],
        catalog: catalog,
      );
      // Soft → no hard Consecutive; a SoftConsecutive in the objective instead.
      expect(req.input.constraints.whereType<Consecutive>(), isEmpty);
      expect(req.input.softConstraints.whereType<SoftConsecutive>(), hasLength(1));

      final result = TimetableSolver().solve(req.input);
      expect(result.feasible, isTrue);
      final coords = [for (final i in [0, 1, 2]) result.placements['bp#$i']!];
      // The optimiser should reach the 0-penalty contiguous arrangement.
      expect(coords.map((c) => c.day).toSet(), hasLength(1));
      final slots = coords.map((c) => c.slot).toList()..sort();
      expect(slots.last - slots.first, 2);
    });
  });
}
