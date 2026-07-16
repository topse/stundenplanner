// Guards the [SolutionPool]'s **append-only arrival order** (THEMENSPEICHER
// solution list view): the visible list never reorders or evicts, so the
// bar's numbering and the planner's focus stay stable while solutions stream
// in. Acceptance: strict improvements always append; plans within the
// near-best score band ([SolutionPool.keepScoreBand], ties included) append
// up to a per-cost-level cap — near-equal layouts are genuine alternatives
// to a planner choosing by feel; anything below the band is dropped,
// duplicates are dropped. Without score anchors (no floors/ceilings) the
// band is 0 and only exact ties append.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/models/stunde.dart';
import 'package:stundenplanner/planner/plan_generation_service.dart';
import 'package:stundenplanner/planner/solver/timetable_model.dart';

void main() {
  // Distinct placements per k → distinct signatures; the mapped docs are
  // irrelevant to the pool logic, so the mapper returns a fresh empty list
  // (its identity marks which offer created the variant).
  Map<String, SlotCoord> placement(int k) => {'u': SlotCoord(0, k)};

  SolutionPool pool() => SolutionPool((_) => <Stunde>[]);

  test('a duplicate placement is dropped even at a new cost', () {
    final p = pool();
    expect(p.offer(5, placement(0)), isNotNull);
    expect(p.offer(4, placement(0)), isNull, reason: 'same signature');
  });

  test('improvements append in arrival order — earlier entries never move',
      () {
    final p = pool();
    p.offer(912, placement(0));
    p.offer(880, placement(1));
    final list = p.offer(876, placement(2))!;
    expect([for (final v in list) v.cost], [912, 880, 876],
        reason: 'chronologically improving, never re-sorted');
    final before = p.variants;
    p.offer(876, placement(3));
    for (var i = 0; i < before.length; i++) {
      expect(identical(p.variants[i].planned, before[i].planned), isTrue,
          reason: 'appending must not move or re-wrap existing entries');
    }
  });

  test('without score anchors the band is 0 — any worse plan is dropped', () {
    final p = pool();
    p.offer(912, placement(0));
    p.offer(876, placement(1));
    expect(p.offer(880, placement(2)), isNull,
        reason: 'no floors/ceilings → ties only; a weaker newcomer is noise');
    expect(p.variants, hasLength(2));
  });

  group('near-best band (score anchors present)', () {
    // Range floor 0 → ceiling 1000; band in cost units derived from the
    // tunable constant (Δscore = 10·Δcost/range) so the tests track it.
    const range = 1000;
    final band = range * SolutionPool.keepScoreBand ~/ 10;

    SolutionPool scored() => SolutionPool(
          (_) => <Stunde>[],
          floors: const {'goal': 0},
          ceilings: const {'goal': range},
        );

    test('a near-tie within the band appends after the best', () {
      final p = scored();
      p.offer(876, placement(0));
      final list = p.offer(876 + band, placement(1));
      expect(list, isNotNull,
          reason: '${876 + band} is within ${SolutionPool.keepScoreBand} '
              'score of best 876 — a genuine alternative for a planner '
              'choosing by feel');
      expect([for (final v in list!) v.cost], [876, 876 + band],
          reason: 'appended in arrival order, never re-sorted');
    });

    test('a plan below the band is dropped', () {
      final p = scored();
      p.offer(876, placement(0));
      expect(p.offer(876 + band + 1, placement(1)), isNull,
          reason: '${876 + band + 1} > 876 + band($band) — clearly worse, '
              'noise');
      expect(p.variants, hasLength(1));
    });

    test('in-band cost levels each get their own per-cost cap', () {
      final p = scored();
      p.offer(876, placement(0));
      for (var k = 1; k <= 8; k++) {
        expect(p.offer(876 + band, placement(100 + k)), isNotNull,
            reason: 'in-band plan #$k at cost ${876 + band} is within the '
                'cap');
      }
      expect(p.offer(876 + band, placement(200)), isNull,
          reason: '9th plan at the same in-band cost exceeds the cap');
      // A different in-band level still has budget.
      expect(p.offer(876 + band - 1, placement(201)), isNotNull);
    });

    test('an improvement always appends, even arriving after in-band ties',
        () {
      final p = scored();
      p.offer(876, placement(0));
      p.offer(876 + band, placement(1));
      final list = p.offer(870, placement(2))!;
      expect([for (final v in list) v.cost], [876, 876 + band, 870],
          reason: 'strict improvement appends; earlier entries never move');
      // The band now tracks the new best: 870 + band + 1 is out…
      expect(p.offer(870 + band + 1, placement(3)), isNull);
      // …but 870 + band is in.
      expect(p.offer(870 + band, placement(4)), isNotNull);
    });
  });

  test('ties with the best keep appending up to the per-cost cap', () {
    final p = pool();
    for (var k = 0; k < 8; k++) {
      expect(p.offer(876, placement(k)), isNotNull);
    }
    expect(p.offer(876, placement(99)), isNull,
        reason: '9th tie at the same cost exceeds the cap');
    expect(p.variants, hasLength(8));
  });

  test('an improvement resets the tie budget at the new cost level', () {
    final p = pool();
    for (var k = 0; k < 8; k++) {
      p.offer(900, placement(k));
    }
    expect(p.offer(870, placement(10)), isNotNull,
        reason: 'a strict improvement always appends');
    for (var k = 11; k < 18; k++) {
      expect(p.offer(870, placement(k)), isNotNull,
          reason: 'ties at the new best have their own budget');
    }
    expect(p.offer(870, placement(99)), isNull);
    expect(p.variants, hasLength(16));
    expect(p.variants[8].cost, 870);
  });

  test('nothing is ever evicted — old entries survive every append', () {
    final p = pool();
    final first = p.offer(912, placement(0))!.single;
    for (var k = 1; k < 12; k++) {
      p.offer(912 - k, placement(k));
    }
    expect(identical(p.variants.first.planned, first.planned), isTrue,
        reason: 'the first-found solution keeps its planned identity and '
            'position (the preview focus may rest on it)');
    expect(p.variants, hasLength(12));
  });
}
