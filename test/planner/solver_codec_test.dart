// Guards the Web Worker wire format ([solver_codec.dart]): a [SolverInput] must
// survive JSON encode → decode with its *behaviour* intact, not just its shape.
//
// Why this matters more than a normal serialization test: on native, constraints
// cross an isolate boundary as live objects and the codec is never exercised. A
// constraint class added without a codec entry would therefore pass every other
// test and only surface in the deployed **web** build — as a plan that silently
// violates one of the planner's own rules (CLAUDE.md §⚑2). The coverage test
// below closes that gap by scanning the source for declared subclasses and
// failing when one has no sample here.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/planner/solver/plan_constraints.dart';
import 'package:stundenplanner/planner/solver/soft_constraints.dart';
import 'package:stundenplanner/planner/solver/solver_codec.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';
import 'package:stundenplanner/planner/solver/timetable_solver.dart';

/// One instance of **every** hard constraint, keyed by class name. Values are
/// deliberately non-default (nullable fields set, sets multi-element) so a
/// dropped field shows up as a round-trip mismatch.
final _hardSamples = <String, PlanConstraint>{
  'ForbidSlot': const ForbidSlot(
    resourceId: 't1',
    slots: {0, 3},
    days: {1, 2},
    label: 'Herr Meier nicht Di/Mi 1. und 4.',
  ),
  // Same class with the nullable field null — `days: null` (= every day) and
  // `days: {}` (= no day) must not collapse into each other.
  'ForbidSlot#nullDays': const ForbidSlot(
    resourceId: 't1',
    slots: {2},
    label: 'Herr Meier nie zur 3.',
  ),
  'DayOff': const DayOff(resourceId: 't2', day: 4, label: 'Frau B freitags frei'),
  'MaxPerDay': const MaxPerDay(resourceId: 'k1', max: 6, label: 'max 6/Tag'),
  'NoGaps': const NoGaps(classId: 'k1', label: 'keine Freistunden'),
  'StartsAtFirstSlot': const StartsAtFirstSlot(
    classId: null,
    exceptClassIds: {'k9', 'k8'},
    label: 'Beginn 1. Stunde',
  ),
  'OnlyDays': const OnlyDays(
    resourceId: 't3',
    days: {0, 2},
    label: 'nur Mo/Mi',
  ),
  'LatestSlot': const LatestSlot(
    resourceId: 't4',
    latestSlot: 5,
    days: {3},
    label: 'Do nicht nach der 6.',
  ),
  // Whole-school variant — resourceId null must survive distinctly from a
  // scoped resourceId (not collapse to an empty string or throw).
  'LatestSlot#wholeSchool': const LatestSlot(
    latestSlot: 5,
    days: {3},
    label: 'Ganze Schule nicht nach der 6.',
  ),
  'EarliestSlot': const EarliestSlot(
    resourceId: 't5',
    earliestSlot: 2,
    days: {1},
    label: 'Di nicht vor der 3.',
  ),
  'EarliestSlot#wholeSchool': const EarliestSlot(
    earliestSlot: 2,
    days: {1},
    label: 'Ganze Schule nicht vor der 3.',
  ),
  // Not const: SlotCoord overrides `==`, so it can't appear in a const set.
  'RoomAvailability': RoomAvailability(
    roomId: 'r1',
    allowed: {const SlotCoord(0, 1), const SlotCoord(2, 3)},
    label: 'Sporthalle nur Mo 2. / Mi 4.',
  ),
  'MaxGapsPerDay': const MaxGapsPerDay(
    resourceId: null,
    maxGaps: 2,
    label: 'höchstens 2 Freistunden',
  ),
  'MinPerDay': const MinPerDay(classId: 'k2', min: 4, label: 'mind. 4/Tag'),
  'TeacherMinPerDay': const TeacherMinPerDay(
    teacherId: 't5',
    min: 3,
    baseCounts: {
      't5': {0: 2, 3: 1},
      't6': {1: 4},
    },
    label: 'Lehrkräfte mind. 3',
  ),
  'PinSlot': const PinSlot(
    unitId: 'u1',
    coord: SlotCoord(1, 2),
    label: 'Fixierte Stunden',
  ),
  'Consecutive': const Consecutive(
    unitIds: ['u1', 'u2', 'u3'],
    label: 'Dreierblock',
  ),
};

/// One instance of **every** soft constraint, same rules as [_hardSamples].
final _softSamples = <String, SoftConstraint>{
  'PreferEarlySlots': const PreferEarlySlots(
    label: 'möglichst früh',
    weight: 3,
    klasseId: 'k1',
    teacherId: null,
  ),
  'KeepAtSlot': const KeepAtSlot(
    unitId: 'u7',
    coord: SlotCoord(3, 4),
    label: 'bleibt',
    weight: 10,
  ),
  'AvoidDay': const AvoidDay(
    resourceId: 't1',
    day: 2,
    label: 'möglichst nicht Mi',
    weight: 2,
  ),
  'SpreadAcrossDays': const SpreadAcrossDays(
    label: 'gleichmäßig verteilen',
    weight: 5,
    klasseId: null,
    teacherId: 't2',
  ),
  'SoftConsecutive': SoftConsecutive(
    unitIds: const ['u1', 'u2'],
    label: 'möglichst am Stück',
    weight: 4,
  ),
  'SoftForbidSlot': const SoftForbidSlot(
    resourceId: 't1',
    slots: {1, 2},
    days: {0},
    label: 'möglichst nicht Mo 2./3.',
    weight: 2,
  ),
  'SoftOnlyDays': const SoftOnlyDays(
    resourceId: 't2',
    days: {1, 3},
    label: 'möglichst nur Di/Do',
    weight: 3,
  ),
  'SoftLatestSlot': const SoftLatestSlot(
    resourceId: 't3',
    latestSlot: 4,
    days: null,
    label: 'möglichst nicht nach der 5.',
    weight: 6,
  ),
  'SoftEarliestSlot': const SoftEarliestSlot(
    resourceId: 't4',
    earliestSlot: 2,
    days: {0, 1},
    label: 'möglichst nicht vor der 3.',
    weight: 4,
  ),
  'SoftRoomAvailability': SoftRoomAvailability(
    roomId: 'r2',
    allowed: {const SlotCoord(1, 1)},
    label: 'Raum möglichst Di 2.',
    weight: 7,
  ),
  'SoftTeacherMinPerDay': const SoftTeacherMinPerDay(
    teacherId: null,
    min: 4,
    baseCounts: {
      't9': {2: 3},
    },
    label: 'Lehrkräfte möglichst mind. 4',
    weight: 8,
  ),
  'SoftMaxPerDay': const SoftMaxPerDay(
    resourceId: 'k3',
    max: 5,
    label: 'möglichst höchstens 5',
    weight: 9,
  ),
};

/// Declared subclasses of [base] found in [file] — the source-scan that makes
/// the coverage test self-maintaining.
///
/// [sentinel] is a class known to exist; if the scan stops matching (a style
/// change to the declarations, say) it would return an empty set and the
/// coverage tests below would pass vacuously — exactly the silent failure they
/// exist to prevent. Asserting the sentinel keeps the guard honest.
Set<String> _declaredSubclasses(String file, String base, String sentinel) {
  final src = File(file).readAsStringSync();
  final found = RegExp(
    r'^class (\w+) extends ' + base + r'\b',
    multiLine: true,
  ).allMatches(src).map((m) => m.group(1)!).toSet();
  expect(
    found,
    contains(sentinel),
    reason:
        'The $base source scan found ${found.length} classes but not '
        '"$sentinel" — the regex no longer matches how $base subclasses are '
        'declared, so this coverage test is no longer guarding anything.',
  );
  return found;
}

void main() {
  group('constraint coverage', () {
    // The load-bearing test: a new constraint class with no codec entry fails
    // here, in the native suite, instead of silently on the web.
    test('every declared hard constraint has a codec sample', () {
      final declared = _declaredSubclasses(
        'lib/planner/solver/plan_constraints.dart',
        'PlanConstraint',
        'ForbidSlot',
      );
      // Samples may be keyed `Class#variant`; reduce to the class name.
      final covered = _hardSamples.keys.map((k) => k.split('#').first).toSet();
      expect(
        declared.difference(covered),
        isEmpty,
        reason:
            'These PlanConstraint subclasses have no sample in this test. Add '
            'a sample AND a codec entry in solver_codec.dart — without the '
            'codec entry the rule is silently lost on the web build.',
      );
    });

    test('every declared soft constraint has a codec sample', () {
      final declared = _declaredSubclasses(
        'lib/planner/solver/soft_constraints.dart',
        'SoftConstraint',
        'PreferEarlySlots',
      );
      final covered = _softSamples.keys.map((k) => k.split('#').first).toSet();
      expect(
        declared.difference(covered),
        isEmpty,
        reason:
            'These SoftConstraint subclasses have no sample in this test. Add '
            'a sample AND a codec entry in solver_codec.dart — without the '
            'codec entry the preference is silently lost on the web build.',
      );
    });
  });

  group('round trip', () {
    _hardSamples.forEach((name, c) {
      test('hard: $name', () {
        final once = jsonEncode(encodeHardConstraint(c));
        final back = decodeHardConstraint(jsonDecode(once));
        expect(back.runtimeType, c.runtimeType);
        expect(jsonEncode(encodeHardConstraint(back)), once);
        expect(back.label, c.label);
      });
    });

    _softSamples.forEach((name, c) {
      test('soft: $name', () {
        final once = jsonEncode(encodeSoftConstraint(c));
        final back = decodeSoftConstraint(jsonDecode(once));
        expect(back.runtimeType, c.runtimeType);
        expect(jsonEncode(encodeSoftConstraint(back)), once);
        expect(back.label, c.label);
      });
    });

    test('null vs empty day set stays distinct', () {
      const allDays = ForbidSlot(resourceId: 't', slots: {1}, label: 'x');
      const noDays =
          ForbidSlot(resourceId: 't', slots: {1}, days: {}, label: 'x');
      final a = decodeHardConstraint(
        jsonDecode(jsonEncode(encodeHardConstraint(allDays))),
      ) as ForbidSlot;
      final b = decodeHardConstraint(
        jsonDecode(jsonEncode(encodeHardConstraint(noDays))),
      ) as ForbidSlot;
      expect(a.days, isNull);
      expect(b.days, isEmpty);
    });
  });

  group('SolverInput', () {
    SolverInput sample() => SolverInput(
      numDays: 5,
      numSlots: 8,
      units: [
        PlacementUnit(
          id: 'u1',
          members: const [
            UnitMember(
              klasseId: 'k1',
              teacherId: 't1',
              roomId: 'r1',
              footprint: {
                'halbjahr': {'h1'},
              },
            ),
            UnitMember(klasseId: 'k1', teacherId: 't2'),
          ],
        ),
        PlacementUnit(
          id: 'u2',
          members: const [UnitMember(klasseId: 'k2', teacherId: 't1')],
        ),
      ],
      obstacles: const [
        FixedAssignment(
          klasseId: 'k9',
          teacherId: 't1',
          roomId: 'r9',
          coord: SlotCoord(0, 0),
          footprint: {
            'woche': {'a'},
          },
        ),
      ],
      constraints: _hardSamples.values.toList(),
      softConstraints: _softSamples.values.toList(),
    );

    test('round-trips structurally', () {
      final input = sample();
      final once = jsonEncode(encodeSolverInput(input));
      final back = decodeSolverInput(jsonDecode(once));
      expect(jsonEncode(encodeSolverInput(back)), once);
      expect(back.numDays, input.numDays);
      expect(back.numSlots, input.numSlots);
      expect(back.units.length, input.units.length);
      expect(back.obstacles.length, input.obstacles.length);
      expect(back.constraints.length, input.constraints.length);
      expect(back.softConstraints.length, input.softConstraints.length);
    });

    test('units rebuild their derived resource sets', () {
      final back = decodeSolverInput(
        jsonDecode(jsonEncode(encodeSolverInput(sample()))),
      );
      final u1 = back.units.firstWhere((u) => u.id == 'u1');
      expect(u1.teacherIds, {'t1', 't2'});
      expect(u1.klasseIds, {'k1'});
      expect(u1.roomIds, {'r1'});
      expect(u1.hasAttributeFootprints, isTrue);
      // Attribute time-disjointness must survive — it gates conflict detection.
      final u2 = back.units.firstWhere((u) => u.id == 'u2');
      expect(u2.hasAttributeFootprints, isFalse);
      expect(u1.conflictsWith(u2), isTrue); // shares teacher t1, u2 has no fp
    });

    test('debugVerifySolverInputRoundTrip accepts a full input', () {
      expect(() => debugVerifySolverInputRoundTrip(sample()), returnsNormally);
    });

    test('unknown discriminator throws instead of dropping the rule', () {
      expect(
        () => decodeHardConstraint({'t': 'someFutureRule', 'label': 'x'}),
        throwsA(isA<SolverCodecException>()),
      );
      expect(
        () => decodeSoftConstraint({'t': 'someFutureRule', 'label': 'x'}),
        throwsA(isA<SolverCodecException>()),
      );
    });
  });

  group('behaviour survives the wire', () {
    // The real contract: a decoded input must *solve identically*. Structural
    // equality wouldn't catch a constraint decoded with, say, its day set
    // silently emptied.
    SolverInput constrained() => SolverInput(
      numDays: 3,
      numSlots: 4,
      units: [
        for (var i = 0; i < 6; i++)
          PlacementUnit(
            id: 'u$i',
            members: [
              UnitMember(klasseId: 'k${i % 2}', teacherId: 't${i % 3}'),
            ],
          ),
      ],
      constraints: const [
        DayOff(resourceId: 't0', day: 0, label: 't0 Mo frei'),
        ForbidSlot(
          resourceId: 'k1',
          slots: {3},
          days: {1},
          label: 'k1 Di nicht 4.',
        ),
        MaxPerDay(resourceId: 'k0', max: 2, label: 'k0 max 2'),
      ],
      softConstraints: const [
        PreferEarlySlots(label: 'früh', weight: 2),
        SpreadAcrossDays(label: 'verteilen'),
      ],
    );

    test('same plan and same cost through the codec', () {
      final direct = TimetableSolver(seed: 42).solve(constrained());
      final viaWire = TimetableSolver(seed: 42).solve(
        decodeSolverInput(jsonDecode(jsonEncode(encodeSolverInput(constrained())))),
      );

      expect(direct.feasible, isTrue);
      expect(viaWire.feasible, direct.feasible);
      expect(viaWire.placements, direct.placements);
    });

    test('a hard rule still forbids after decoding', () {
      final back = decodeSolverInput(
        jsonDecode(jsonEncode(encodeSolverInput(constrained()))),
      );
      final result = TimetableSolver(seed: 7).solve(back);
      expect(result.feasible, isTrue);
      final unitsById = {for (final u in back.units) u.id: u};
      result.placements.forEach((id, coord) {
        final unit = unitsById[id]!;
        // DayOff(t0, Mo) must hold in the decoded solve.
        if (unit.teacherIds.contains('t0')) {
          expect(coord.day, isNot(0), reason: 'DayOff was lost in transit');
        }
        // ForbidSlot(k1, Di, slot 3) must hold.
        if (unit.klasseIds.contains('k1') && coord.day == 1) {
          expect(coord.slot, isNot(3), reason: 'ForbidSlot was lost in transit');
        }
      });
    });

    test('SolverResult round-trips both verdicts', () {
      final feasible = SolverResult.feasible({
        'u1': const SlotCoord(2, 3),
        'u2': const SlotCoord(0, 0),
      });
      final backFeasible = decodeSolverResult(
        jsonDecode(jsonEncode(encodeSolverResult(feasible))),
      );
      expect(backFeasible.feasible, isTrue);
      expect(backFeasible.placements, feasible.placements);

      final backInfeasible = decodeSolverResult(
        jsonDecode(jsonEncode(encodeSolverResult(const SolverResult.infeasible()))),
      );
      expect(backInfeasible.feasible, isFalse);
      expect(backInfeasible.placements, isEmpty);
    });
  });
}
