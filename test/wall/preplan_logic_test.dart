import 'package:dart_couch/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/wall/preplan_logic.dart';

// Convenience builders ------------------------------------------------------

PreplanBlueprint single(
  String id,
  String klasse,
  String teacher, {
  String? fach,
  int count = 1,
}) =>
    PreplanBlueprint(
      id: id,
      klasseId: klasse,
      kind: BlueprintKind.single,
      count: count,
      members: [BlueprintMember(teacherId: teacher, klasseId: klasse, fachId: fach)],
    );

PreplanBlueprint combined(
  String id,
  String klasse,
  List<String> teachers, {
  int count = 1,
}) =>
    PreplanBlueprint(
      id: id,
      klasseId: klasse,
      kind: BlueprintKind.combined,
      count: count,
      members: [
        for (final t in teachers)
          BlueprintMember(teacherId: t, klasseId: klasse),
      ],
    );

PreplanBlueprint paired(
  String id,
  List<(String klasse, String teacher)> members, {
  int count = 1,
}) {
  final klasse = (members.map((m) => m.$1).toList()..sort()).first;
  return PreplanBlueprint(
    id: id,
    klasseId: klasse,
    kind: BlueprintKind.paired,
    count: count,
    members: [
      for (final m in members)
        BlueprintMember(teacherId: m.$2, klasseId: m.$1),
    ],
  );
}

PreplanWallOccurrence occSingle(String klasse, String teacher,
        {String? fach, double value = 1.0}) =>
    PreplanWallOccurrence(kind: BlueprintKind.single, members: [
      OccMember(klasseId: klasse, teacherId: teacher, fachId: fach, value: value),
    ]);

PreplanWallOccurrence occCombined(String klasse, List<String> teachers,
        {double value = 1.0}) =>
    PreplanWallOccurrence(kind: BlueprintKind.combined, members: [
      for (final t in teachers)
        OccMember(klasseId: klasse, teacherId: t, value: value),
    ]);

void main() {
  setUpAll(() {
    DartCouchDb.ensureInitialized();
    initializeMappers();
  });

  group('model round-trip', () {
    test('blueprint with members survives JSON', () {
      final bp = combined('bp1', 'K', ['t1', 't2'], count: 3);
      final decoded = CouchDocumentBase.fromJson(bp.toJson());
      expect(decoded, isA<PreplanBlueprint>());
      final d = decoded as PreplanBlueprint;
      expect(d.kind, BlueprintKind.combined);
      expect(d.count, 3);
      expect(d.members.map((m) => m.teacherId), ['t1', 't2']);
    });
  });

  group('signatures', () {
    test('member order does not matter', () {
      final a = BlueprintSignature.ofBlueprint(combined('a', 'K', ['t1', 't2']));
      final b = BlueprintSignature.ofBlueprint(combined('b', 'K', ['t2', 't1']));
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
    });

    test('null fach differs from a set fach', () {
      final a = BlueprintSignature.ofBlueprint(single('a', 'K', 't1'));
      final b =
          BlueprintSignature.ofBlueprint(single('b', 'K', 't1', fach: 'f1'));
      expect(a, isNot(equals(b)));
    });

    test('kind participates in identity', () {
      final a = BlueprintSignature.ofBlueprint(single('a', 'K', 't1'));
      final b = BlueprintSignature.ofBlueprint(combined('b', 'K', ['t1']));
      expect(a, isNot(equals(b)));
    });
  });

  group('real-count matching', () {
    test('single matches solo occurrences raw + weighted', () {
      final occ = [
        occSingle('K', 't1', fach: 'f1', value: 0.5),
        occSingle('K', 't1', fach: 'f1', value: 0.5),
        occSingle('K', 't2'),
      ];
      final byS = realCountsBySignature(occ);
      final r = realCountForBlueprint(single('b', 'K', 't1', fach: 'f1'), byS);
      expect(r.raw, 2);
      expect(r.weighted, 1.0);
    });

    test('combined matches only the exact teacher set', () {
      final occ = [
        occCombined('K', ['t1', 't2']),
        occCombined('K', ['t1', 't3']),
      ];
      final byS = realCountsBySignature(occ);
      expect(realCountForBlueprint(combined('b', 'K', ['t2', 't1']), byS).raw, 1);
      expect(realCountForBlueprint(combined('b', 'K', ['t1', 't9']), byS).raw, 0);
    });

    test('a multi-teacher occurrence does not count for a single blueprint', () {
      final byS = realCountsBySignature([occCombined('K', ['t1', 't2'])]);
      expect(realCountForBlueprint(single('b', 'K', 't1'), byS).raw, 0);
    });
  });

  group('virtual entries', () {
    test('uncovered wall signature becomes a virtual entry for its class', () {
      final byS = realCountsBySignature([occSingle('K', 't1')]);
      final v = virtualEntriesForKlasse(
        klasseId: 'K',
        blueprints: const [],
        bySignature: byS,
      );
      expect(v, hasLength(1));
      expect(v.first.real.raw, 1);
      expect(v.first.kind, BlueprintKind.single);
    });

    test('covered signature is not virtual', () {
      final byS = realCountsBySignature([occSingle('K', 't1')]);
      final v = virtualEntriesForKlasse(
        klasseId: 'K',
        blueprints: [single('b', 'K', 't1')],
        bySignature: byS,
      );
      expect(v, isEmpty);
    });

    test('paired occurrence is virtual in BOTH member classes', () {
      final occ = PreplanWallOccurrence(kind: BlueprintKind.paired, members: const [
        OccMember(klasseId: 'A', teacherId: 't1'),
        OccMember(klasseId: 'B', teacherId: 't2'),
      ]);
      final byS = realCountsBySignature([occ]);
      expect(
        virtualEntriesForKlasse(klasseId: 'A', blueprints: const [], bySignature: byS),
        hasLength(1),
      );
      expect(
        virtualEntriesForKlasse(klasseId: 'B', blueprints: const [], bySignature: byS),
        hasLength(1),
      );
      expect(
        virtualEntriesForKlasse(klasseId: 'C', blueprints: const [], bySignature: byS),
        isEmpty,
      );
    });
  });

  group('XOR validation', () {
    test('canCombine requires same class, distinct teachers, no paired', () {
      expect(canCombine(single('a', 'K', 't1'), single('b', 'K', 't2')), isTrue);
      expect(canCombine(single('a', 'K', 't1'), single('b', 'K', 't1')), isFalse);
      expect(canCombine(single('a', 'K', 't1'), single('b', 'L', 't2')), isFalse);
      expect(
        canCombine(single('a', 'K', 't1'), paired('p', [('K', 't2'), ('L', 't3')])),
        isFalse,
      );
    });

    test('canPair requires distinct classes, distinct teachers, no combined',
        () {
      expect(canPair(single('a', 'A', 't1'), single('b', 'B', 't2')), isTrue);
      expect(canPair(single('a', 'A', 't1'), single('b', 'A', 't2')), isFalse);
      // Same teacher across distinct classes — a paired blueprint becomes a
      // wall coupling, which would double-book the teacher.
      expect(canPair(single('a', 'A', 't1'), single('b', 'B', 't1')), isFalse);
      expect(
        canPair(single('a', 'A', 't1'), combined('c', 'B', ['t2', 't3'])),
        isFalse,
      );
    });
  });

  group('klasseSlotSummary', () {
    test('a combined slot in the class is one merge; slots = its count', () {
      final all = [combined('c', 'K', ['t1', 't2'], count: 2)];
      final s = klasseSlotSummary(all, 'K');
      expect(s.slots, 2);
      expect(s.hasMerges, isTrue);
      expect(s.merges, hasLength(1));
      expect(s.merges.single.count, 2);
      expect(s.merges.single.members.map((m) => m.teacherId),
          containsAll(['t1', 't2']));
    });

    test('two separate singles do not merge; slots = sum of counts', () {
      final all = [
        single('a', 'K', 't1', count: 2),
        single('b', 'K', 't2', count: 2),
      ];
      final s = klasseSlotSummary(all, 'K');
      expect(s.slots, 4);
      expect(s.hasMerges, isFalse);
    });

    test('a paired blueprint is never a merge (one member per class)', () {
      final all = [paired('p', [('A', 't1'), ('B', 't2')], count: 3)];
      final sa = klasseSlotSummary(all, 'A');
      expect(sa.slots, 3);
      expect(sa.hasMerges, isFalse);
      // The other class is unaffected.
      expect(klasseSlotSummary(all, 'B').slots, 3);
      expect(klasseSlotSummary(all, 'C').slots, 0);
    });

    test('slots equals the raw sum of blueprint counts touching the class', () {
      final all = [
        single('a', 'K', 't1', count: 1),
        combined('c', 'K', ['t1', 't2'], count: 3),
        paired('p', [('K', 't3'), ('L', 't4')], count: 2),
      ];
      final s = klasseSlotSummary(all, 'K');
      expect(s.slots, 1 + 3 + 2);
      // Only the combined blueprint merges.
      expect(s.merges, hasLength(1));
      expect(s.merges.single.count, 3);
    });

    test('zero-count blueprints are ignored', () {
      final all = [combined('c', 'K', ['t1', 't2'], count: 0)];
      final s = klasseSlotSummary(all, 'K');
      expect(s.slots, 0);
      expect(s.hasMerges, isFalse);
    });
  });

  group('setPlanned', () {
    var idCounter = 0;
    String newId() => 'new${idCounter++}';
    setUp(() => idCounter = 0);

    PreplanEditResult run(List<PreplanBlueprint> all, String k, String t, int target) =>
        applySetPlanned(all: all, klasseId: k, teacherId: t, target: target, newId: newId);

    test('increment from zero creates a fach-null single', () {
      final r = run([], 'K', 't1', 2);
      expect(plannedForTeacherInKlasse(r.blueprints, 'K', 't1'), 2);
      final created = r.blueprints.single;
      expect(created.kind, BlueprintKind.single);
      expect(created.count, 2);
      expect(created.members.first.fachId, isNull);
    });

    test('decrement bumps down a single, deletes at zero', () {
      final r = run([single('b', 'K', 't1', count: 1)], 'K', 't1', 0);
      expect(r.blueprints, isEmpty);
    });

    test('decrement prefers single over dissolving a combo', () {
      final all = [
        single('s', 'K', 't1', count: 1),
        combined('c', 'K', ['t1', 't2'], count: 1),
      ];
      final r = run(all, 'K', 't1', 1); // t1 planned=2 → 1
      // single removed, combined intact
      expect(r.blueprints.any((b) => b.id == 'c'), isTrue);
      expect(r.blueprints.any((b) => b.kind == BlueprintKind.single), isFalse);
      expect(plannedForTeacherInKlasse(r.blueprints, 'K', 't1'), 1);
      expect(r.notes, isEmpty);
    });

    test('dissolving a combined preserves the other teacher total', () {
      final all = [combined('c', 'K', ['t1', 't2'], count: 1)];
      final r = run(all, 'K', 't1', 0); // t1: 1 → 0
      expect(plannedForTeacherInKlasse(r.blueprints, 'K', 't1'), 0);
      expect(plannedForTeacherInKlasse(r.blueprints, 'K', 't2'), 1);
      expect(r.blueprints.any((b) => b.kind == BlueprintKind.combined), isFalse);
      expect(r.notes, contains('Kombination aufgelöst'));
    });

    test('dissolving a pair preserves the partner class total (cross-class)', () {
      final all = [paired('p', [('A', 't1'), ('B', 't2')], count: 1)];
      final r = run(all, 'A', 't1', 0); // t1 in A: 1 → 0
      expect(plannedForTeacherInKlasse(r.blueprints, 'A', 't1'), 0);
      expect(plannedForTeacherInKlasse(r.blueprints, 'B', 't2'), 1);
      expect(r.blueprints.any((b) => b.kind == BlueprintKind.paired), isFalse);
      expect(r.notes, contains('Paarung aufgelöst'));
    });

    test('combined is dissolved before paired (tie-break)', () {
      final all = [
        combined('c', 'K', ['t1', 't2'], count: 1),
        paired('p', [('K', 't1'), ('L', 't3')], count: 1),
      ];
      // t1 planned in K = 2 → decrement to 1 should dissolve the COMBINED.
      final r = run(all, 'K', 't1', 1);
      expect(r.blueprints.any((b) => b.id == 'p'), isTrue, reason: 'pair kept');
      expect(r.blueprints.any((b) => b.kind == BlueprintKind.combined), isFalse);
      expect(plannedForTeacherInKlasse(r.blueprints, 'K', 't1'), 1);
    });

    test('increment then decrement round-trips (null-fach preferred both ways)', () {
      var r = run([], 'K', 't1', 3);
      expect(plannedForTeacherInKlasse(r.blueprints, 'K', 't1'), 3);
      r = run(r.blueprints, 'K', 't1', 2);
      expect(plannedForTeacherInKlasse(r.blueprints, 'K', 't1'), 2);
      // One fach-null single survives — increment and decrement both act on it,
      // so there's no orphaned duplicate.
      final singles =
          r.blueprints.where((b) => b.kind == BlueprintKind.single).toList();
      expect(singles, hasLength(1));
      expect(singles.single.members.first.fachId, isNull);
    });

    test('the matrix value is independent of combined/paired state', () {
      final all = [
        single('s', 'K', 't1', count: 1),
        combined('c', 'K', ['t1', 't2'], count: 1),
      ];
      expect(plannedForTeacherInKlasse(all, 'K', 't1'), 2);
      expect(plannedForTeacherInKlasse(all, 'K', 't2'), 1);
    });
  });
}
