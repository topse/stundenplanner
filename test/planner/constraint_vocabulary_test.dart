import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/planner/llm/constraint_compiler.dart';
import 'package:stundenplanner/planner/llm/constraint_parser.dart';
import 'package:stundenplanner/planner/llm/constraint_spec.dart';
import 'package:stundenplanner/planner/llm/llm_prompts.dart';
import 'package:stundenplanner/planner/solver/plan_constraints.dart';
import 'package:stundenplanner/planner/solver/soft_constraints.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';
import 'package:stundenplanner/planner/solver/timetable_solver.dart';

const catalog = EntityCatalog(
  teacherNames: {'T1': 'Müller'},
  classNames: {'K1': '10a'},
  blueprintLabels: {'bp': 'Mathe (Müller)'},
);

void main() {
  group('parse — valid', () {
    test('every primitive parses to its spec type', () {
      final result = parseConstraintSpecs([
        {
          'type': 'forbidSlot',
          'resource': 'T1',
          'slots': [0, 1],
          'days': [0],
        },
        {'type': 'dayOff', 'resource': 'T1', 'day': 2},
        {'type': 'maxPerDay', 'resource': 'T1', 'max': 4},
        {'type': 'noGaps', 'class': 'K1'},
        {'type': 'startsAtFirstSlot', 'class': 'K1'},
        {'type': 'consecutive', 'blueprint': 'bp', 'count': 2},
      ], catalog);
      expect(result.unsupported, isEmpty);
      expect(result.unresolved, isEmpty);
      expect(result.specs.map((s) => s.type), [
        'forbidSlot',
        'dayOff',
        'maxPerDay',
        'noGaps',
        'startsAtFirstSlot',
        'consecutive',
      ]);
    });

    test('forbidSlot without days bans all days (null)', () {
      final result = parseConstraintSpecs([
        {
          'type': 'forbidSlot',
          'resource': 'T1',
          'slots': [0],
        },
      ], catalog);
      expect((result.specs.single as ForbidSlotSpec).days, isNull);
    });

    test('soft specs parse (preferEarlySlots scope optional, avoidDay)', () {
      final result = parseConstraintSpecs([
        {'type': 'preferEarlySlots'}, // global, weight defaults to 1
        {'type': 'preferEarlySlots', 'class': 'K1', 'weight': 3},
        {'type': 'avoidDay', 'resource': 'T1', 'day': 4},
      ], catalog);
      expect(result.unsupported, isEmpty);
      expect(result.unresolved, isEmpty);
      expect(result.specs.map((s) => s.type), [
        'preferEarlySlots',
        'preferEarlySlots',
        'avoidDay',
      ]);
      expect((result.specs[0] as PreferEarlySlotsSpec).weight, 1);
      expect((result.specs[1] as PreferEarlySlotsSpec).classId, 'K1');
      expect((result.specs[2] as AvoidDaySpec).day, 4);
    });

    test('spreadEvenly parses (global, per-class, weight)', () {
      final result = parseConstraintSpecs([
        {'type': 'spreadEvenly'}, // global, weight defaults to 1
        {'type': 'spreadEvenly', 'class': 'K1', 'weight': 2},
      ], catalog);
      expect(result.unsupported, isEmpty);
      expect(result.unresolved, isEmpty);
      expect(result.specs.map((s) => s.type), ['spreadEvenly', 'spreadEvenly']);
      final global = result.specs[0] as SpreadEvenlySpec;
      expect(
        (global.classId, global.teacherId, global.weight),
        (null, null, 1),
      );
      expect((result.specs[1] as SpreadEvenlySpec).classId, 'K1');
    });

    test(
      'minPerDay parses (global, per-class); malformed/out-of-range rejected',
      () {
        final r = parseConstraintSpecs([
          {'type': 'minPerDay', 'min': 4}, // all classes
          {'type': 'minPerDay', 'class': 'K1', 'min': 3},
        ], catalog);
        expect(r.unsupported, isEmpty);
        expect(r.unresolved, isEmpty);
        expect((r.specs[0] as MinPerDaySpec).classId, isNull);
        expect((r.specs[0] as MinPerDaySpec).min, 4);
        expect((r.specs[1] as MinPerDaySpec).classId, 'K1');

        final bad = parseConstraintSpecs([
          {'type': 'minPerDay'}, // missing min
          {'type': 'minPerDay', 'min': 0}, // min < 1
          {'type': 'minPerDay', 'class': 'K999', 'min': 4}, // unknown class
        ], catalog);
        expect(bad.specs, isEmpty);
        expect(bad.unsupported.length, 2);
        expect(bad.unresolved.single, contains('K999'));

        // min exceeding the day's slot count is a grid violation.
        const grid = EntityCatalog(
          classNames: {'K1': '10a'},
          numDays: 5,
          slotsPerDay: 10,
        );
        final over = parseConstraintSpecs([
          {'type': 'minPerDay', 'min': 11},
        ], grid);
        expect(over.specs, isEmpty);
        expect(over.unsupported.single, contains('Zeitraster'));
      },
    );

    test('spreadEvenly with an unknown class → unresolved', () {
      final r = parseConstraintSpecs([
        {'type': 'spreadEvenly', 'class': 'K999'},
      ], catalog);
      expect(r.specs, isEmpty);
      expect(r.unresolved.single, contains('K999'));
    });

    test('soft specs with unknown ids → unresolved', () {
      final r = parseConstraintSpecs([
        {'type': 'preferEarlySlots', 'class': 'K999'},
        {'type': 'avoidDay', 'resource': 'T999', 'day': 0},
      ], catalog);
      expect(r.specs, isEmpty);
      expect(r.unresolved.length, 2);
    });

    test('toJson round-trips back through the parser', () {
      const specs = [
        ForbidSlotSpec(resourceId: 'T1', slots: {0, 1}, days: {0}),
        DayOffSpec(resourceId: 'T1', day: 3),
        ConsecutiveSpec(blueprintId: 'bp', count: 3),
      ];
      final json = [for (final s in specs) s.toJson()];
      final reparsed = parseConstraintSpecs(json, catalog);
      expect(reparsed.unsupported, isEmpty);
      expect(reparsed.specs.length, 3);
      expect((reparsed.specs[0] as ForbidSlotSpec).slots, {0, 1});
      expect((reparsed.specs[2] as ConsecutiveSpec).count, 3);
    });
  });

  group('parse — tolerant of weak-model encoding quirks', () {
    test('empty-string optional class/teacher → the global (for-all) form', () {
      // Weak models emit "" instead of omitting the field; "" means "for all",
      // not "present but unresolvable" (which used to land in unsupported).
      final r = parseConstraintSpecs([
        {'type': 'spreadEvenly', 'class': '', 'teacher': '', 'weight': 1},
        {'type': 'preferEarlySlots', 'class': ''},
      ], catalog);
      expect(r.unsupported, isEmpty);
      expect(r.unresolved, isEmpty);
      final spread = r.specs[0] as SpreadEvenlySpec;
      expect((spread.classId, spread.teacherId), (null, null));
      final early = r.specs[1] as PreferEarlySlotsSpec;
      expect((early.classId, early.teacherId), (null, null));
    });

    test('a wildcard (*/all/alle) in an optional field → the global form', () {
      final r = parseConstraintSpecs([
        {'type': 'maxGapsPerDay', 'resource': '*', 'maxGaps': 2},
        {'type': 'noGaps', 'class': 'alle'},
      ], catalog);
      expect(r.unsupported, isEmpty);
      expect(r.unresolved, isEmpty);
      expect((r.specs[0] as MaxGapsPerDaySpec).resourceId, isNull);
      expect((r.specs[1] as NoGapsSpec).classId, isNull);
    });

    test(
      'a wildcard in a REQUIRED field is still rejected, not silently global',
      () {
        final r = parseConstraintSpecs([
          {'type': 'dayOff', 'resource': '*', 'day': 0},
        ], catalog);
        expect(r.specs, isEmpty);
        expect(r.unsupported, isNotEmpty);
      },
    );

    test('forbidSlot naming days but no slots → whole-day dayOff per day', () {
      // "kann nicht am Montag eingesetzt werden" — weak models emit forbidSlot
      // with days and no slots when they mean dayOff; recover it rather than
      // rejecting.
      final r = parseConstraintSpecs([
        {
          'type': 'forbidSlot',
          'resource': 'T1',
          'days': [0, 2],
        },
      ], catalog);
      expect(r.unsupported, isEmpty);
      expect(r.unresolved, isEmpty);
      expect(r.specs.map((s) => s.type), ['dayOff', 'dayOff']);
      expect((r.specs[0] as DayOffSpec).day, 0);
      expect((r.specs[1] as DayOffSpec).day, 2);
    });

    test('days-only forbidSlot is NOT promoted to dayOff when the same resource '
        'also has a slots-bearing forbidSlot (split partial-day rule)', () {
      // "montags nicht in der 1./2. Stunde" that 14b split into two objects —
      // promoting the day-half to a whole-day off would wrongly block all day.
      final r = parseConstraintSpecs([
        {
          'type': 'forbidSlot',
          'resource': 'T1',
          'days': [0],
        },
        {
          'type': 'forbidSlot',
          'resource': 'T1',
          'slots': [0, 1],
        },
      ], catalog);
      expect(
        r.specs.whereType<DayOffSpec>(),
        isEmpty,
        reason: 'the day-half must not become a whole-day dayOff',
      );
      expect(r.specs.whereType<ForbidSlotSpec>().length, 1);
      expect(r.unsupported, isNotEmpty);
    });

    test('forbidSlot with neither slots nor days stays unsupported', () {
      final r = parseConstraintSpecs([
        {'type': 'forbidSlot', 'resource': 'T1'},
      ], catalog);
      expect(r.specs, isEmpty);
      expect(r.unsupported, isNotEmpty);
    });

    test('roomAvailability accepts the room id under `resource`', () {
      // Weak models reuse the `resource` field name here despite the prompt.
      const rooms = EntityCatalog(
        classNames: {'K1': '10a'},
        roomNames: {'R1': 'Sporthalle'},
      );
      final r = parseConstraintSpecs([
        {
          'type': 'roomAvailability',
          'resource': 'R1',
          'days': [1],
          'slots': [2, 3],
        },
      ], rooms);
      expect(r.unsupported, isEmpty);
      expect(r.unresolved, isEmpty);
      final spec = r.specs.single as RoomAvailabilitySpec;
      expect(spec.roomId, 'R1');
      expect(spec.slots, {2, 3});
    });
  });

  group('parse — latestSlot / earliestSlot (optional whole-school scope)', () {
    test('resource present → scoped spec', () {
      final r = parseConstraintSpecs([
        {'type': 'latestSlot', 'resource': 'T1', 'latestSlot': 3, 'days': [1]},
        {'type': 'earliestSlot', 'resource': 'K1', 'earliestSlot': 2},
      ], catalog);
      expect(r.unsupported, isEmpty);
      expect(r.unresolved, isEmpty);
      final latest = r.specs[0] as LatestSlotSpec;
      expect(latest.resourceId, 'T1');
      expect(latest.latestSlot, 3);
      expect(latest.days, {1});
      final earliest = r.specs[1] as EarliestSlotSpec;
      expect((earliest.resourceId, earliest.earliestSlot), ('K1', 2));
    });

    test('resource omitted → whole-school spec (resourceId null)', () {
      final r = parseConstraintSpecs([
        {'type': 'latestSlot', 'latestSlot': 5, 'days': [4]},
        {'type': 'earliestSlot', 'earliestSlot': 2, 'days': [1]},
      ], catalog);
      expect(r.unsupported, isEmpty);
      expect(r.unresolved, isEmpty);
      expect((r.specs[0] as LatestSlotSpec).resourceId, isNull);
      expect((r.specs[1] as EarliestSlotSpec).resourceId, isNull);
    });

    test('a wildcard (*/all/alle) resource also yields the whole-school form', () {
      final r = parseConstraintSpecs([
        {'type': 'latestSlot', 'resource': 'alle', 'latestSlot': 5},
        {'type': 'earliestSlot', 'resource': '*', 'earliestSlot': 2},
      ], catalog);
      expect(r.unsupported, isEmpty);
      expect(r.unresolved, isEmpty);
      expect((r.specs[0] as LatestSlotSpec).resourceId, isNull);
      expect((r.specs[1] as EarliestSlotSpec).resourceId, isNull);
    });

    test('unknown entity id → unresolved, not silently whole-school', () {
      final r = parseConstraintSpecs([
        {'type': 'latestSlot', 'resource': 'T999', 'latestSlot': 3},
        {'type': 'earliestSlot', 'resource': 'K999', 'earliestSlot': 2},
      ], catalog);
      expect(r.specs, isEmpty);
      expect(r.unresolved.length, 2);
    });

    test('toJson omits `resource` for the whole-school form and round-trips', () {
      const latest = LatestSlotSpec(latestSlot: 5, days: {4});
      const earliest = EarliestSlotSpec(earliestSlot: 2, days: {1});
      expect(latest.toJson().containsKey('resource'), isFalse);
      expect(earliest.toJson().containsKey('resource'), isFalse);
      final reparsed =
          parseConstraintSpecs([latest.toJson(), earliest.toJson()], catalog);
      expect(reparsed.unsupported, isEmpty);
      expect((reparsed.specs[0] as LatestSlotSpec).resourceId, isNull);
      expect((reparsed.specs[1] as EarliestSlotSpec).resourceId, isNull);
    });
  });

  group('parse — rejection (nothing silently dropped)', () {
    test('unknown type → unsupported', () {
      final r = parseConstraintSpecs([
        {'type': 'teleport', 'resource': 'T1'},
      ], catalog);
      expect(r.specs, isEmpty);
      expect(r.unsupported.single, contains('teleport'));
    });

    test('malformed params → unsupported', () {
      final r = parseConstraintSpecs([
        {'type': 'maxPerDay', 'resource': 'T1'}, // missing max
        {'type': 'forbidSlot', 'resource': 'T1', 'slots': []}, // empty slots
        {'type': 'consecutive', 'blueprint': 'bp', 'count': 1}, // count < 2
      ], catalog);
      expect(r.specs, isEmpty);
      expect(r.unsupported.length, 3);
    });

    test('unknown entity id → unresolved', () {
      final r = parseConstraintSpecs([
        {'type': 'dayOff', 'resource': 'T999', 'day': 0},
        {'type': 'noGaps', 'class': 'K999'},
        {'type': 'consecutive', 'blueprint': 'bp999', 'count': 2},
      ], catalog);
      expect(r.specs, isEmpty);
      expect(r.unresolved.length, 3);
    });

    test('non-object entries → unsupported', () {
      final r = parseConstraintSpecs(['nope', 42], catalog);
      expect(r.unsupported.length, 2);
    });
  });

  group('parse — grid range checks (catalog carries the Zeitraster)', () {
    const grid = EntityCatalog(
      teacherNames: {'T1': 'Müller'},
      classNames: {'K1': '10a'},
      roomNames: {'R1': 'Sporthalle'},
      numDays: 5,
      slotsPerDay: 10,
    );

    test('in-range coordinates pass', () {
      final r = parseConstraintSpecs([
        {
          'type': 'forbidSlot',
          'resource': 'T1',
          'slots': [0, 9],
          'days': [0, 4],
        },
        {'type': 'latestSlot', 'resource': 'T1', 'latestSlot': 9},
        {'type': 'earliestSlot', 'resource': 'T1', 'earliestSlot': 0},
        {
          'type': 'roomAvailability',
          'room': 'R1',
          'days': [4],
          'slots': [9],
        },
      ], grid);
      expect(r.unsupported, isEmpty);
      expect(r.specs.length, 4);
    });

    test(
      'out-of-range day or slot → unsupported, nothing silently clamped',
      () {
        final r = parseConstraintSpecs([
          {
            'type': 'forbidSlot',
            'resource': 'T1',
            'slots': [10],
          },
          {'type': 'dayOff', 'resource': 'T1', 'day': 5},
          {
            'type': 'onlyDays',
            'resource': 'T1',
            'days': [2, 7],
          },
          {'type': 'latestSlot', 'resource': 'T1', 'latestSlot': 10},
          {'type': 'earliestSlot', 'resource': 'T1', 'earliestSlot': 10},
          {
            'type': 'roomAvailability',
            'room': 'R1',
            'days': [1],
            'slots': [12],
          },
          {'type': 'avoidDay', 'resource': 'T1', 'day': 6},
        ], grid);
        expect(r.specs, isEmpty);
        expect(r.unsupported.length, 7);
        expect(r.unsupported.first, contains('Zeitraster'));
      },
    );

    test('catalog without dims skips the range check (back-compat)', () {
      final r = parseConstraintSpecs([
        {'type': 'dayOff', 'resource': 'T1', 'day': 6},
      ], catalog);
      expect(r.unsupported, isEmpty);
      expect(r.specs, hasLength(1));
    });
  });

  group('buildCatalogUserMessage — Zeitraster line', () {
    test('states days and slots when the catalog carries dims', () {
      const grid = EntityCatalog(
        teacherNames: {'T1': 'Müller'},
        numDays: 5,
        slotsPerDay: 10,
      );
      final msg = buildCatalogUserMessage(grid, 'egal');
      expect(
        msg,
        startsWith(
          'Zeitraster: 5 Tage (Mo=0 … Fr=4), '
          '10 Stunden pro Tag (Slots 0–9; "1. Stunde"=Slot 0, "10. Stunde"=Slot 9).',
        ),
      );
    });

    test('includes Saturday when numDays is 6', () {
      const grid = EntityCatalog(numDays: 6, slotsPerDay: 8);
      expect(buildCatalogUserMessage(grid, 'x'), contains('Sa=5'));
    });

    test('omitted when dims are unknown', () {
      final msg = buildCatalogUserMessage(catalog, 'egal');
      expect(msg, isNot(contains('Zeitraster')));
      expect(msg, startsWith('Katalog:'));
    });
  });

  group(
    'parse — name→id fallback (weak models emit names despite the prompt)',
    () {
      // Two teachers share the display name "SA" — a name match must be unique.
      const named = EntityCatalog(
        teacherNames: {'T1': 'BAU', 'T2': 'SA', 'T3': 'SA'},
        classNames: {'K1': 'EIT'},
        blueprintLabels: {'bp': 'EIT · BAU'},
        roomNames: {'R1': 'Sporthalle'},
      );

      test('unique teacher name resolves to its id', () {
        final r = parseConstraintSpecs([
          {
            'type': 'onlyDays',
            'resource': 'BAU',
            'days': [2],
          },
        ], named);
        expect(r.unresolved, isEmpty);
        expect((r.specs.single as OnlyDaysSpec).resourceId, 'T1');
      });

      test('name match is case-insensitive and trimmed', () {
        final r = parseConstraintSpecs([
          {'type': 'dayOff', 'resource': ' bau ', 'day': 0},
          {'type': 'noGaps', 'class': 'eit'},
        ], named);
        expect(r.unresolved, isEmpty);
        expect((r.specs[0] as DayOffSpec).resourceId, 'T1');
        expect((r.specs[1] as NoGapsSpec).classId, 'K1');
      });

      test('ambiguous name stays unresolved (never guessed)', () {
        final r = parseConstraintSpecs([
          {'type': 'dayOff', 'resource': 'SA', 'day': 0},
        ], named);
        expect(r.specs, isEmpty);
        expect(r.unresolved.single, contains('SA'));
      });

      test('room name and blueprint label resolve too', () {
        final r = parseConstraintSpecs([
          {
            'type': 'roomAvailability',
            'room': 'Sporthalle',
            'days': [1],
            'slots': [2, 3],
          },
          {'type': 'consecutive', 'blueprint': 'EIT · BAU', 'count': 2},
        ], named);
        expect(r.unresolved, isEmpty);
        expect((r.specs[0] as RoomAvailabilitySpec).roomId, 'R1');
        expect((r.specs[1] as ConsecutiveSpec).blueprintId, 'bp');
      });
    },
  );

  test('labels are human German', () {
    expect(
      const DayOffSpec(resourceId: 'T1', day: 0).label(catalog),
      'Müller hat Mo frei',
    );
    expect(
      const ConsecutiveSpec(blueprintId: 'bp', count: 2).label(catalog),
      'Mathe (Müller): 2 Stunden am Stück',
    );
    expect(
      const SpreadEvenlySpec(classId: 'K1').label(catalog),
      'Klasse 10a: möglichst gleichmäßig über die Woche verteilt',
    );
    expect(
      const SpreadEvenlySpec().label(catalog),
      'möglichst gleichmäßig über die Woche verteilt',
    );
    expect(
      const MinPerDaySpec(min: 4).label(catalog),
      'Alle Klassen: mindestens 4 Stunden an jedem Unterrichtstag',
    );
    expect(
      const MinPerDaySpec(classId: 'K1', min: 3).label(catalog),
      'Klasse 10a: mindestens 3 Stunden an jedem Unterrichtstag',
    );
    expect(
      const LatestSlotSpec(resourceId: 'T1', latestSlot: 3).label(catalog),
      'Müller: höchstens bis zur 4. Stunde',
    );
    expect(
      const LatestSlotSpec(latestSlot: 5, days: {4}).label(catalog),
      'Ganze Schule: Fr höchstens bis zur 6. Stunde',
    );
    expect(
      const EarliestSlotSpec(resourceId: 'K1', earliestSlot: 2).label(catalog),
      '10a: frühestens ab der 3. Stunde',
    );
    expect(
      const EarliestSlotSpec(earliestSlot: 2, days: {1}, soft: true)
          .label(catalog),
      'Ganze Schule: möglichst Di frühestens ab der 3. Stunde',
    );
  });

  group('compile → solver', () {
    PlacementUnit single(String id, String k, String t) => PlacementUnit(
      id: id,
      members: [UnitMember(klasseId: k, teacherId: t)],
    );

    test('compiled forbidSlot is honoured by the solver', () {
      final compiled = compileConstraintSpecs(
        const [
          ForbidSlotSpec(resourceId: 'T1', slots: {0}),
        ],
        unitIdsByBlueprint: const {},
        catalog: catalog,
      );
      final input = SolverInput(
        numDays: 1,
        numSlots: 2,
        units: [single('a', 'K1', 'T1')],
        constraints: compiled.hard,
      );
      final r = TimetableSolver().solve(input);
      expect(r.placements['a']!.slot, 1);
    });

    test('compiled earliestSlot (whole-school) is honoured by the solver', () {
      final compiled = compileConstraintSpecs(
        const [EarliestSlotSpec(earliestSlot: 1)],
        unitIdsByBlueprint: const {},
        catalog: catalog,
      );
      expect(compiled.hard.single, isA<EarliestSlot>());
      final input = SolverInput(
        numDays: 1,
        numSlots: 2,
        units: [single('a', 'K1', 'T1')],
        constraints: compiled.hard,
      );
      final r = TimetableSolver().solve(input);
      expect(r.placements['a']!.slot, 1);
    });

    test('consecutive binds the blueprint occurrences to unit ids', () {
      final compiled = compileConstraintSpecs(
        const [ConsecutiveSpec(blueprintId: 'bp', count: 2)],
        unitIdsByBlueprint: const {
          'bp': ['bp#0', 'bp#1'],
        },
        catalog: catalog,
      );
      expect(compiled.hard.single, isA<Consecutive>());
      expect((compiled.hard.single as Consecutive).unitIds, ['bp#0', 'bp#1']);

      final input = SolverInput(
        numDays: 2,
        numSlots: 5,
        units: [single('bp#0', 'K1', 'T1'), single('bp#1', 'K1', 'T1')],
        constraints: compiled.hard,
      );
      final r = TimetableSolver().solve(input);
      expect(r.placements['bp#0']!.day, r.placements['bp#1']!.day);
      expect(
        (r.placements['bp#0']!.slot - r.placements['bp#1']!.slot).abs(),
        1,
      );
    });

    test('consecutive with too few units is dropped', () {
      final compiled = compileConstraintSpecs(
        const [ConsecutiveSpec(blueprintId: 'bp', count: 3)],
        unitIdsByBlueprint: const {
          'bp': ['bp#0', 'bp#1'], // only 2 < 3
        },
        catalog: catalog,
      );
      expect(compiled.hard, isEmpty);
    });

    test('soft specs compile into soft constraints and steer the solver', () {
      final compiled = compileConstraintSpecs(
        const [AvoidDaySpec(resourceId: 'T1', day: 0, weight: 5)],
        unitIdsByBlueprint: const {},
        catalog: catalog,
      );
      expect(compiled.hard, isEmpty);
      expect(compiled.soft, hasLength(1));

      final r = TimetableSolver().solve(
        SolverInput(
          numDays: 2,
          numSlots: 1,
          units: [single('a', 'K1', 'T1')],
          softConstraints: compiled.soft,
        ),
      );
      expect(r.placements['a']!.day, 1, reason: 'avoids the penalised day 0');
    });

    test('spreadEvenly compiles to a convex objective that balances days', () {
      final compiled = compileConstraintSpecs(
        const [SpreadEvenlySpec(classId: 'K1')],
        unitIdsByBlueprint: const {},
        catalog: catalog,
      );
      expect(compiled.hard, isEmpty);
      expect(compiled.soft.single, isA<SpreadAcrossDays>());

      final r = TimetableSolver().solve(
        SolverInput(
          numDays: 2,
          numSlots: 2,
          units: [single('a', 'K1', 'T1'), single('b', 'K1', 'T2')],
          softConstraints: compiled.soft,
        ),
      );
      expect(r.feasible, isTrue);
      expect(
        r.placements['a']!.day,
        isNot(r.placements['b']!.day),
        reason: '2 lessons over 2 days → one each, not both on one day',
      );
    });
  });

  test('pipeline schemas are flat objects (no oneOf/anyOf)', () {
    // The router + every focused extractor must be a flat object schema — a
    // union/oneOf schema is what grammar-constrained local models choke on
    // (the whole reason the monolith was decomposed). Guard against a regression
    // that reintroduces a union shape.
    final schemas = <Map<String, dynamic>>[
      constraintRouterJsonSchema(),
      slotExtractionJsonSchema(),
      dayExtractionJsonSchema(),
      latestExtractionJsonSchema(),
      earliestExtractionJsonSchema(),
      countExtractionJsonSchema(),
      targetExtractionJsonSchema(),
    ];
    for (final s in schemas) {
      final encoded = jsonEncode(s);
      expect(encoded.contains('oneOf'), isFalse, reason: encoded);
      expect(encoded.contains('anyOf'), isFalse, reason: encoded);
      expect(s['type'], 'object');
    }
  });

  test('router type enum stays a subset of the constraint vocabulary', () {
    // Every routable type must be a real ConstraintSpec type (plus the "unbekannt"
    // escape hatch) — otherwise the translator's _typeShape lookup silently drops
    // it. Blueprint-bound `consecutive` is intentionally not routable from chat.
    final items =
        (constraintRouterJsonSchema()['properties'] as Map)['rules']['items']
            as Map;
    final typeEnum = ((items['properties'] as Map)['type']['enum'] as List)
        .cast<String>();
    final allowed = {...ConstraintSpec.allTypes, 'unbekannt'};
    expect(
      typeEnum.toSet().difference(allowed),
      isEmpty,
      reason: 'router emitted a type outside the vocabulary',
    );
  });
}
