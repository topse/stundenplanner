import 'timetable_model.dart';

/// Concrete soft-constraint encoders (CLAUDE.md §"Automatic plan generation"). The abstract
/// [SoftConstraint] + the additive-objective contract live in
/// `timetable_model.dart` alongside [PlanConstraint].

bool _involves(PlacementUnit u, String id) =>
    u.teacherIds.contains(id) || u.klasseIds.contains(id);

int _involvedCount(Map<String, PlacementUnit> unitsById, String id) {
  var n = 0;
  for (final u in unitsById.values) {
    if (_involves(u, id)) n++;
  }
  return n;
}

/// Sound floor of the whole soft objective for [input]: the sum of every
/// constraint's [SoftConstraint.lowerBound]. A plan whose total cost *reaches*
/// it is provably optimal (the "Besser-geht-nicht-Lösung" certificate);
/// because per-constraint floors may be loose and interactions are ignored, an
/// unreached floor proves nothing.
int softObjectiveLowerBound(SolverInput input) {
  final unitsById = {for (final u in input.units) u.id: u};
  var sum = 0;
  for (final s in input.softConstraints) {
    sum += s.lowerBound(input.numDays, input.numSlots, unitsById);
  }
  return sum;
}

/// Ceiling counterpart of [softObjectiveLowerBound]: the sum of every
/// constraint's [SoftConstraint.upperBound] — the worst any plan can
/// plausibly cost. Anchors [solutionScore]'s 0 end.
int softObjectiveUpperBound(SolverInput input) {
  final unitsById = {for (final u in input.units) u.id: u};
  var sum = 0;
  for (final s in input.softConstraints) {
    sum += s.upperBound(input.numDays, input.numSlots, unitsById);
  }
  return sum;
}

/// Normalised solution quality on a 0–10 scale (THEMENSPEICHER "876 is not
/// easy to understand"): **10** = [cost] reached the provable [floor] (cannot
/// be better), **0** = at (or beyond) the worst-case [ceiling]. Static — it
/// depends only on this plan and the instance bounds, never on which other
/// plans were found, so a solution's score can't change as more stream in.
/// Used for the overall variant score and per soft goal (same formula, that
/// goal's floor/ceiling). Ceilings may be loose → scores read optimistic; an
/// undercut ceiling is clamped, never negative.
double solutionScore({
  required int cost,
  required int floor,
  required int ceiling,
}) {
  if (cost <= floor) return 10;
  if (ceiling <= floor) return 0;
  return (10.0 * (ceiling - cost) / (ceiling - floor)).clamp(0.0, 10.0);
}

int _tri(int m) => m * (m - 1) ~/ 2;

/// Minimum of `Σ_d n_d·(n_d−1)/2` over all ways to split [n] items into
/// [buckets] groups — reached by the even split (the summand is convex).
/// This is both the spread penalty's floor (n_d = same-day count) and the
/// prefer-early floor per conflict group (m distinct slots on a day cost at
/// least `0+1+…+(m−1)`).
int _evenSplitTriangularMin(int n, int buckets) {
  if (n <= 1 || buckets <= 0) return 0;
  final base = n ~/ buckets;
  final rem = n % buckets;
  return rem * _tri(base + 1) + (buckets - rem) * _tri(base);
}

/// Maximum of `Σ_d n_d·(n_d−1)/2` over splits of [n] with every bucket ≤ [cap]
/// — reached by filling buckets to the cap one after another (convexity
/// rewards piling up). The spread penalty's ceiling.
int _packedTriangularMax(int n, int cap) {
  if (n <= 1) return 0;
  if (cap >= n) return _tri(n);
  if (cap <= 0) return 0;
  return (n ~/ cap) * _tri(cap) + _tri(n % cap);
}

int _atMost(int n, int cap) => n < cap ? n : cap;

/// "Möglichst früh am Tag": penalise late slots, scaled by [weight] × slot
/// index. Scope is global when both [klasseId] and [teacherId] are null,
/// otherwise restricted to units touching that class / teacher.
class PreferEarlySlots extends SoftConstraint {
  const PreferEarlySlots({
    required this.label,
    this.weight = 1,
    this.klasseId,
    this.teacherId,
  });

  final int weight;
  final String? klasseId;
  final String? teacherId;

  @override
  final String label;

  bool _applies(PlacementUnit u) =>
      (klasseId == null && teacherId == null) ||
      (klasseId != null && u.klasseIds.contains(klasseId)) ||
      (teacherId != null && u.teacherIds.contains(teacherId));

  @override
  int costFor(
    PlacementUnit unit,
    SlotCoord coord,
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
  ) =>
      _applies(unit) ? weight * coord.slot : 0;

  /// Floor: units sharing a class (or the scoped teacher) can never share a
  /// slot, so a **conflict group** of `m` same-day lessons costs at least
  /// `0+1+…+(m−1)` — minimised over days by the even split. In-scope units are
  /// partitioned into conflict groups by their first class (any such partition
  /// is sound; cross-group units may share slots, so groups are independent).
  @override
  int lowerBound(
    int numDays,
    int numSlots,
    Map<String, PlacementUnit> unitsById,
  ) {
    final groupSizes = <String, int>{};
    for (final u in unitsById.values) {
      if (!_applies(u)) continue;
      final group = teacherId ?? klasseId ?? u.klasseIds.first;
      groupSizes[group] = (groupSizes[group] ?? 0) + 1;
    }
    var sum = 0;
    for (final n in groupSizes.values) {
      sum += _evenSplitTriangularMin(n, numDays);
    }
    return weight * sum;
  }

  /// Ceiling: the mirror image of [lowerBound] — a conflict group of `m`
  /// lessons packed as *late* as possible sums to
  /// `m·(numSlots−1) − Σ top-offsets`, maximised by the even day split
  /// (the same convexity, from the other end).
  @override
  int upperBound(
    int numDays,
    int numSlots,
    Map<String, PlacementUnit> unitsById,
  ) {
    final groupSizes = <String, int>{};
    for (final u in unitsById.values) {
      if (!_applies(u)) continue;
      final group = teacherId ?? klasseId ?? u.klasseIds.first;
      groupSizes[group] = (groupSizes[group] ?? 0) + 1;
    }
    var sum = 0;
    for (final m in groupSizes.values) {
      sum += m * (numSlots - 1) - _evenSplitTriangularMin(m, numDays);
    }
    return weight * sum;
  }
}

/// Chat-to-edit's "minimise disturbance" (§7): penalise a unit that lands away
/// from its [coord] (its slot in the *current* plan), so re-solving after a
/// pinned move keeps every other lesson where it was. Additive per-unit, so it
/// composes with the branch-and-bound objective like any other soft cost —
/// minimising the total is exactly "move as few lessons as possible".
class KeepAtSlot extends SoftConstraint {
  const KeepAtSlot({
    required this.unitId,
    required this.coord,
    required this.label,
    this.weight = 1,
  });

  final String unitId;
  final SlotCoord coord;
  final int weight;

  @override
  final String label;

  @override
  int costFor(
    PlacementUnit unit,
    SlotCoord coord,
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
  ) =>
      (unit.id == unitId && coord != this.coord) ? weight : 0;

  /// Ceiling: the one tracked unit either stays (0) or moves ([weight]).
  @override
  int upperBound(
    int numDays,
    int numSlots,
    Map<String, PlacementUnit> unitsById,
  ) =>
      unitsById.containsKey(unitId) ? weight : 0;
}

/// "Möglichst nicht an diesem Tag": a soft counterpart to `DayOff` — placing a
/// unit that uses [resourceId] (teacher / class / room) on [day] costs [weight],
/// but it stays allowed if nothing better exists.
class AvoidDay extends SoftConstraint {
  const AvoidDay({
    required this.resourceId,
    required this.day,
    required this.label,
    this.weight = 1,
  });

  final String resourceId;
  final int day;
  final int weight;

  @override
  final String label;

  @override
  int costFor(
    PlacementUnit unit,
    SlotCoord coord,
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
  ) =>
      coord.day == day &&
              (unit.teacherIds.contains(resourceId) ||
                  unit.klasseIds.contains(resourceId) ||
                  unit.roomIds.contains(resourceId))
          ? weight
          : 0;

  /// Ceiling: at worst the avoided day is packed full of the resource's
  /// lessons — one per slot (attribute-time-disjoint slot-sharing could exceed
  /// this in exotic data; the score clamp absorbs that).
  @override
  int upperBound(
    int numDays,
    int numSlots,
    Map<String, PlacementUnit> unitsById,
  ) {
    var n = 0;
    for (final u in unitsById.values) {
      if (u.teacherIds.contains(resourceId) ||
          u.klasseIds.contains(resourceId) ||
          u.roomIds.contains(resourceId)) {
        n++;
      }
    }
    return weight * _atMost(n, numSlots);
  }
}

/// "Möglichst gleichmäßig über die Woche verteilen": a **convex** per-day load
/// penalty. Scope is global when both [klasseId] and [teacherId] are null,
/// otherwise restricted to units touching that class / teacher.
///
/// Placing a unit on a day that already holds `k` in-scope units costs
/// `k × weight`. Summed over a complete plan this equals
/// `weight × Σ_day n_d·(n_d−1)/2`, which is minimised exactly when the in-scope
/// lessons are spread evenly across the days (convexity penalises piling onto
/// one day). Unlike the other soft costs this is a **marginal** — it reads the
/// partial [assignment] — but it stays non-negative and monotone non-decreasing
/// (each later placement only adds the count it sees), so the branch-and-bound
/// lower bound stays sound (see the [SoftConstraint] contract).
class SpreadAcrossDays extends SoftConstraint {
  const SpreadAcrossDays({
    required this.label,
    this.weight = 1,
    this.klasseId,
    this.teacherId,
  });

  final int weight;
  final String? klasseId;
  final String? teacherId;

  @override
  final String label;

  bool _applies(PlacementUnit u) =>
      (klasseId == null && teacherId == null) ||
      (klasseId != null && u.klasseIds.contains(klasseId)) ||
      (teacherId != null && u.teacherIds.contains(teacherId));

  @override
  int costFor(
    PlacementUnit unit,
    SlotCoord coord,
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
  ) {
    if (!_applies(unit)) return 0;
    var sameDay = 0;
    for (final entry in assignment.entries) {
      if (entry.value.day != coord.day) continue;
      final other = unitsById[entry.key];
      if (other != null && _applies(other)) sameDay++;
    }
    return weight * sameDay;
  }

  /// Floor: a complete plan costs `weight × Σ_d n_d·(n_d−1)/2` (class doc), so
  /// the minimum over all day distributions of the `n` in-scope units is the
  /// even split — **exact**, and typically reached by real plans (this is the
  /// certificate behind "die 876 ist bereits das Minimum").
  @override
  int lowerBound(
    int numDays,
    int numSlots,
    Map<String, PlacementUnit> unitsById,
  ) {
    final n = unitsById.values.where(_applies).length;
    return weight * _evenSplitTriangularMin(n, numDays);
  }

  /// Ceiling: pile the in-scope lessons onto as few days as capacity allows.
  /// Per-day capacity: a scoped class/teacher holds at most [numSlots] lessons
  /// a day (hard occupancy); global scope caps at `numSlots × #classes`.
  @override
  int upperBound(
    int numDays,
    int numSlots,
    Map<String, PlacementUnit> unitsById,
  ) {
    var n = 0;
    final classes = <String>{};
    for (final u in unitsById.values) {
      if (!_applies(u)) continue;
      n++;
      if (klasseId == null && teacherId == null) classes.addAll(u.klasseIds);
    }
    final cap = (klasseId != null || teacherId != null)
        ? numSlots
        : numSlots * (classes.isEmpty ? 1 : classes.length);
    return weight * _packedTriangularMax(n, cap);
  }
}

/// Soft `Consecutive` ("möglichst am Stück") — the weich form of a `block`
/// rule. A **fixed, known** set of [unitIds] that should sit back-to-back on one
/// day, but may spread at a penalty.
///
/// The penalty is charged as a single **completion lump**: 0 for every member
/// until the *last* of the set is placed, then the whole spread cost from all
/// their final positions. Because the set is fixed (unlike the gap-per-day
/// rules, whose scope depends on placement), "completion" is detectable
/// mid-search — so the lump is non-negative, charged exactly once regardless of
/// placement order, and its partial sum (0 until completion) is a sound, if
/// loose, branch-and-bound lower bound. That is *why* `block` can be soft while
/// `noGaps` / `maxGapsPerDay` / `minPerDay` cannot (see the [SoftConstraint]
/// contract): a fixed member set has a detectable completion point.
///
/// Spread penalty = `Σ_day (span_d − count_d)` (holes within each used day) +
/// `(usedDays − 1) × N` (each extra day is a full break; `N` = block size, so a
/// day-split always outweighs a within-day hole). Zero exactly when the members
/// form one contiguous run on one day; [weight] scales it.
///
/// **Trade-off vs the hard [Consecutive]:** a soft rule can't do the hard form's
/// domain *propagation* (it only penalises, never forbids), and its bound is 0
/// until the block completes, so a large weich block searches more slowly and
/// its early members get weaker "stay together" guidance. Correct — just softer
/// and slower.
class SoftConsecutive extends SoftConstraint {
  SoftConsecutive({
    required this.unitIds,
    required this.label,
    this.weight = 1,
  }) : _idSet = unitIds.toSet();

  final List<String> unitIds;
  final int weight;
  final Set<String> _idSet;

  @override
  final String label;

  int _spread(Iterable<SlotCoord> coords) {
    final byDay = <int, List<int>>{};
    for (final c in coords) {
      (byDay[c.day] ??= []).add(c.slot);
    }
    var penalty = 0;
    for (final slots in byDay.values) {
      slots.sort();
      penalty += slots.last - slots.first + 1 - slots.length; // holes
    }
    penalty += (byDay.length - 1) * unitIds.length; // each extra day = a break
    return penalty;
  }

  @override
  int costFor(
    PlacementUnit unit,
    SlotCoord coord,
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
  ) {
    if (!_idSet.contains(unit.id)) return 0;
    // Charge the whole spread only when THIS placement completes the set (every
    // other member already placed) — 0 before, so the marginal never refunds.
    for (final id in unitIds) {
      if (id != unit.id && !assignment.containsKey(id)) return 0;
    }
    return weight *
        _spread([
          coord,
          for (final id in unitIds)
            if (id != unit.id) assignment[id]!,
        ]);
  }

  // lowerBound stays 0 (the default): a block *can* be placed perfectly
  // contiguously, so no plan is forced to pay here — a sound (loose) floor.

  /// Ceiling: the members maximally scattered — `(min(N, numDays) − 1) × N`
  /// day-breaks plus up to one day's worth of holes. Generous (never undercut),
  /// so a scattered block scores low without exotic cases clamping to 0.
  @override
  int upperBound(
    int numDays,
    int numSlots,
    Map<String, PlacementUnit> unitsById,
  ) {
    final n = unitIds.length;
    return weight * ((_atMost(n, numDays) - 1) * n + numSlots);
  }
}

// ── Soft twins of the hard domain-filter constraints (the sidebar Hart/Weich
// toggle). Each penalises a placement instead of forbidding it; all are
// non-negative and depend only on `(unit, coord)` (or a monotone marginal), so
// the branch-and-bound lower bound stays sound. ──────────────────────────────

/// Soft `ForbidSlot`: penalise placing a [resourceId] unit in a banned slot
/// ([days] null = every day).
class SoftForbidSlot extends SoftConstraint {
  const SoftForbidSlot({
    required this.resourceId,
    required this.slots,
    this.days,
    required this.label,
    this.weight = 1,
  });

  final String resourceId;
  final Set<int> slots;
  final Set<int>? days;
  final int weight;

  @override
  final String label;

  @override
  int costFor(PlacementUnit unit, SlotCoord coord,
          Map<String, SlotCoord> a, Map<String, PlacementUnit> u) =>
      _involves(unit, resourceId) &&
              (days == null || days!.contains(coord.day)) &&
              slots.contains(coord.slot)
          ? weight
          : 0;

  /// Ceiling: one lesson per banned coord (the resource occupies each at most
  /// once), capped by the in-scope lesson count.
  @override
  int upperBound(int numDays, int numSlots, Map<String, PlacementUnit> u) {
    final banned = (days?.length ?? numDays) * slots.length;
    return weight * _atMost(_involvedCount(u, resourceId), banned);
  }
}

/// Soft `OnlyDays`: penalise a [resourceId] unit scheduled outside [days].
class SoftOnlyDays extends SoftConstraint {
  const SoftOnlyDays({
    required this.resourceId,
    required this.days,
    required this.label,
    this.weight = 1,
  });

  final String resourceId;
  final Set<int> days;
  final int weight;

  @override
  final String label;

  @override
  int costFor(PlacementUnit unit, SlotCoord coord,
          Map<String, SlotCoord> a, Map<String, PlacementUnit> u) =>
      _involves(unit, resourceId) && !days.contains(coord.day) ? weight : 0;

  /// Ceiling: one lesson per coord outside the allowed days, capped by the
  /// in-scope lesson count.
  @override
  int upperBound(int numDays, int numSlots, Map<String, PlacementUnit> u) {
    final outsideDays = numDays - days.where((d) => d < numDays).length;
    final outside = (outsideDays < 0 ? 0 : outsideDays) * numSlots;
    return weight * _atMost(_involvedCount(u, resourceId), outside);
  }
}

/// Soft `LatestSlot`: penalise a [resourceId] unit after [latestSlot] (on [days],
/// null = every day). [resourceId] `null` = whole school (every unit).
class SoftLatestSlot extends SoftConstraint {
  const SoftLatestSlot({
    this.resourceId,
    required this.latestSlot,
    this.days,
    required this.label,
    this.weight = 1,
  });

  /// `null` = whole school.
  final String? resourceId;
  final int latestSlot;
  final Set<int>? days;
  final int weight;

  @override
  final String label;

  @override
  int costFor(PlacementUnit unit, SlotCoord coord,
          Map<String, SlotCoord> a, Map<String, PlacementUnit> u) =>
      (resourceId == null || _involves(unit, resourceId!)) &&
              (days == null || days!.contains(coord.day)) &&
              coord.slot > latestSlot
          ? weight
          : 0;

  /// Ceiling: one lesson per too-late coord, capped by the in-scope count.
  @override
  int upperBound(int numDays, int numSlots, Map<String, PlacementUnit> u) {
    final lateSlots = numSlots - 1 - latestSlot;
    final late = (lateSlots < 0 ? 0 : lateSlots) * (days?.length ?? numDays);
    final n = resourceId == null ? u.length : _involvedCount(u, resourceId!);
    return weight * _atMost(n, late);
  }
}

/// Soft `EarliestSlot`: penalise a [resourceId] unit before [earliestSlot] (on
/// [days], null = every day). [resourceId] `null` = whole school (every unit).
class SoftEarliestSlot extends SoftConstraint {
  const SoftEarliestSlot({
    this.resourceId,
    required this.earliestSlot,
    this.days,
    required this.label,
    this.weight = 1,
  });

  /// `null` = whole school.
  final String? resourceId;
  final int earliestSlot;
  final Set<int>? days;
  final int weight;

  @override
  final String label;

  @override
  int costFor(PlacementUnit unit, SlotCoord coord,
          Map<String, SlotCoord> a, Map<String, PlacementUnit> u) =>
      (resourceId == null || _involves(unit, resourceId!)) &&
              (days == null || days!.contains(coord.day)) &&
              coord.slot < earliestSlot
          ? weight
          : 0;

  /// Ceiling: one lesson per too-early coord, capped by the in-scope count.
  @override
  int upperBound(int numDays, int numSlots, Map<String, PlacementUnit> u) {
    final earlySlots = earliestSlot < numSlots ? earliestSlot : numSlots;
    final early = (earlySlots < 0 ? 0 : earlySlots) * (days?.length ?? numDays);
    final n = resourceId == null ? u.length : _involvedCount(u, resourceId!);
    return weight * _atMost(n, early);
  }
}

/// Soft `RoomAvailability`: penalise a unit using [roomId] outside [allowed].
class SoftRoomAvailability extends SoftConstraint {
  const SoftRoomAvailability({
    required this.roomId,
    required this.allowed,
    required this.label,
    this.weight = 1,
  });

  final String roomId;
  final Set<SlotCoord> allowed;
  final int weight;

  @override
  final String label;

  @override
  int costFor(PlacementUnit unit, SlotCoord coord,
          Map<String, SlotCoord> a, Map<String, PlacementUnit> u) =>
      unit.roomIds.contains(roomId) && !allowed.contains(coord) ? weight : 0;

  /// Ceiling: one lesson per disallowed coord, capped by the room's lessons.
  @override
  int upperBound(int numDays, int numSlots, Map<String, PlacementUnit> u) {
    final inGridAllowed = allowed
        .where((c) => c.day < numDays && c.slot < numSlots)
        .length;
    final disallowed = numDays * numSlots - inGridAllowed;
    var n = 0;
    for (final unit in u.values) {
      if (unit.roomIds.contains(roomId)) n++;
    }
    return weight * _atMost(n, disallowed < 0 ? 0 : disallowed);
  }
}

/// Soft `TeacherMinPerDay`: "Lehrkräfte haben an jedem Einsatztag möglichst
/// mindestens [min] Stunden". The complete-plan penalty is, per teacher, the
/// summed shortfall `Σ_d max(0, min − (units_d + base_d))` over the days that
/// hold at least one of the teacher's solver units ([baseCounts] = existing
/// obstacle lessons, same semantics as the hard `TeacherMinPerDay`).
///
/// Unlike the other counting rules this **does** have a sound soft form: the
/// marginal is the increase of the provable floor
/// `LB = Σ_t max(0, deficit_t − unplaced_t)` — placing a unit changes
/// `deficit − unplaced` by `min` (fresh day), `0` (below-min day) or `+1`
/// (day already at min), all ≥ 0, so the accumulated cost is non-negative,
/// monotone non-decreasing, and telescopes to the **exact** penalty once every
/// unit is placed (`unplaced == 0`). That keeps the branch-and-bound lower
/// bound sound — see the [SoftConstraint] contract.
///
/// [teacherId] `null` = every teacher.
class SoftTeacherMinPerDay extends SoftConstraint {
  const SoftTeacherMinPerDay({
    this.teacherId,
    required this.min,
    this.baseCounts = const {},
    required this.label,
    this.weight = 1,
  });

  final String? teacherId;
  final int min;

  /// teacher id → day (0-based) → obstacle lesson count (see the hard twin).
  final Map<String, Map<int, int>> baseCounts;

  final int weight;

  @override
  final String label;

  bool _inScope(String t) => teacherId == null || t == teacherId;

  int _baseAt(String t, int day) => baseCounts[t]?[day] ?? 0;

  /// The floor `max(0, deficit − unplaced)` for teacher [t] over [assignment],
  /// optionally with one extra placement at [extra] (the unit being costed).
  int _lb(
    String t,
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
    SlotCoord? extra,
  ) {
    var total = 0;
    var placed = 0;
    final byDay = <int, int>{};
    for (final e in unitsById.entries) {
      if (!e.value.teacherIds.contains(t)) continue;
      total++;
      final c = assignment[e.key];
      if (c == null) continue;
      placed++;
      byDay[c.day] = (byDay[c.day] ?? 0) + 1;
    }
    if (extra != null) {
      placed++;
      byDay[extra.day] = (byDay[extra.day] ?? 0) + 1;
    }
    var deficit = 0;
    for (final e in byDay.entries) {
      final dayTotal = e.value + _baseAt(t, e.key);
      if (dayTotal < min) deficit += min - dayTotal;
    }
    final lb = deficit - (total - placed);
    return lb > 0 ? lb : 0;
  }

  @override
  int costFor(
    PlacementUnit unit,
    SlotCoord coord,
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
  ) {
    var delta = 0;
    for (final t in unit.teacherIds) {
      if (!_inScope(t)) continue;
      delta += _lb(t, assignment, unitsById, coord) -
          _lb(t, assignment, unitsById, null);
    }
    return weight * delta;
  }

  /// Floor: a teacher with `T` units and **no base lessons** pays at least
  /// `max(0, d·min − T)` with `d` the fewest possible used days —
  /// `ceil(T / numSlots)` normally, or 1 when attribute footprints could let
  /// lessons share a slot. Teachers with base lessons get 0 (base can absorb
  /// any deficit — always sound).
  @override
  int lowerBound(
    int numDays,
    int numSlots,
    Map<String, PlacementUnit> unitsById,
  ) {
    final totals = <String, int>{};
    final hasFootprints = <String>{};
    for (final u in unitsById.values) {
      for (final t in u.teacherIds) {
        if (!_inScope(t)) continue;
        totals[t] = (totals[t] ?? 0) + 1;
        if (u.hasAttributeFootprints) hasFootprints.add(t);
      }
    }
    var sum = 0;
    totals.forEach((t, total) {
      if (total == 0) return;
      final base = baseCounts[t];
      if (base != null && base.values.any((n) => n > 0)) return;
      final d = hasFootprints.contains(t) ? 1 : (total + numSlots - 1) ~/ numSlots;
      final floor = d * min - total;
      if (floor > 0) sum += floor;
    });
    return weight * sum;
  }

  /// Ceiling: worst case is every unit alone on its own day with no base —
  /// `min − 1` shortfall per used day, at most `min(T, numDays)` used days.
  /// Base lessons only lower the real penalty, so this stays a true maximum.
  @override
  int upperBound(
    int numDays,
    int numSlots,
    Map<String, PlacementUnit> unitsById,
  ) {
    if (min <= 1) return 0;
    final totals = <String, int>{};
    for (final u in unitsById.values) {
      for (final t in u.teacherIds) {
        if (_inScope(t)) totals[t] = (totals[t] ?? 0) + 1;
      }
    }
    var sum = 0;
    for (final total in totals.values) {
      sum += (min - 1) * _atMost(total, numDays);
    }
    return weight * sum;
  }
}

/// Soft `MaxPerDay`: a **marginal** penalty — placing a [resourceId] unit on a
/// day that already holds `>= max` of its lessons costs [weight]. Monotone
/// non-decreasing (each later placement only adds), so the bound stays sound.
class SoftMaxPerDay extends SoftConstraint {
  const SoftMaxPerDay({
    required this.resourceId,
    required this.max,
    required this.label,
    this.weight = 1,
  });

  final String resourceId;
  final int max;
  final int weight;

  @override
  final String label;

  @override
  int costFor(PlacementUnit unit, SlotCoord coord,
      Map<String, SlotCoord> assignment, Map<String, PlacementUnit> unitsById) {
    if (!_involves(unit, resourceId)) return 0;
    var sameDay = 0;
    for (final entry in assignment.entries) {
      if (entry.value.day != coord.day) continue;
      final other = unitsById[entry.key];
      if (other != null && _involves(other, resourceId)) sameDay++;
    }
    return sameDay >= max ? weight : 0;
  }

  /// Ceiling: pack the resource's days full ([numSlots] each) — every day
  /// beyond position [max] costs, i.e. `numSlots − max` per full day.
  @override
  int upperBound(int numDays, int numSlots, Map<String, PlacementUnit> u) {
    final over = numSlots - max;
    if (over <= 0) return 0;
    final n = _involvedCount(u, resourceId);
    final remOver = (n % numSlots) - max;
    return weight * ((n ~/ numSlots) * over + (remOver < 0 ? 0 : remOver));
  }
}
