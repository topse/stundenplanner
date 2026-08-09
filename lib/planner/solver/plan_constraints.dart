/// Concrete prompt-derived constraints (CLAUDE.md §"Automatic plan generation") — the
/// closed, typed vocabulary the natural-language layer compiles rules into. The
/// solver never runs free-form constraint code; every supported rule is one of
/// these. Each carries a German [PlanConstraint.label] for the confirmation UI
/// and the infeasibility report.
///
/// Two shapes, matching the two solver hooks:
/// * **Unary** ([ForbidSlot], [DayOff]) override `allowedFor` — a domain filter
///   applied once at setup, so the search never even considers the bad slots.
/// * **Relational** ([MaxPerDay], [NoGaps], [StartsAtFirstSlot], [Consecutive])
///   override `permits` — checked after each placement, rejecting as early as
///   the partial assignment allows.
///
/// `resourceId` everywhere is a teacher id *or* a class id; a constraint applies
/// to a [PlacementUnit] when that id is among the unit's teachers or classes.
library;

import 'timetable_model.dart';

bool _unitInvolves(PlacementUnit u, String resourceId) =>
    u.teacherIds.contains(resourceId) || u.klasseIds.contains(resourceId);

/// "Lehrer X / Klasse Y nicht an [days] in [slots]" — forbid a set of slots
/// (optionally only on specific [days]; null = every day) for a resource.
class ForbidSlot extends PlanConstraint {
  const ForbidSlot({
    required this.resourceId,
    required this.slots,
    this.days,
    required this.label,
  });

  final String resourceId;
  final Set<int> slots;

  /// Days the ban applies to; `null` = all days.
  final Set<int>? days;

  @override
  final String label;

  bool _forbidden(SlotCoord c) =>
      (days == null || days!.contains(c.day)) && slots.contains(c.slot);

  @override
  Iterable<SlotCoord> allowedFor(PlacementUnit unit, Iterable<SlotCoord> domain) =>
      _unitInvolves(unit, resourceId)
          ? domain.where((c) => !_forbidden(c))
          : domain;
}

/// "Lehrer X hat an Tag d frei" — no lesson for a teacher (or class) on a day.
class DayOff extends PlanConstraint {
  const DayOff({
    required this.resourceId,
    required this.day,
    required this.label,
  });

  final String resourceId;
  final int day;

  @override
  final String label;

  @override
  Iterable<SlotCoord> allowedFor(PlacementUnit unit, Iterable<SlotCoord> domain) =>
      _unitInvolves(unit, resourceId)
          ? domain.where((c) => c.day != day)
          : domain;
}

/// "Höchstens n Stunden pro Tag" for a resource (teacher or class).
class MaxPerDay extends PlanConstraint {
  const MaxPerDay({
    required this.resourceId,
    required this.max,
    required this.label,
  });

  final String resourceId;
  final int max;

  @override
  final String label;

  @override
  bool permits(
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
  ) {
    final perDay = <int, int>{};
    for (final entry in assignment.entries) {
      final unit = unitsById[entry.key];
      if (unit == null || !_unitInvolves(unit, resourceId)) continue;
      final n = (perDay[entry.value.day] ?? 0) + 1;
      if (n > max) return false;
      perDay[entry.value.day] = n;
    }
    return true;
  }
}

/// "Keine Freistunden" — a class's lessons on any day occupy a contiguous block
/// of slots (no free period between two lessons). Completion-checked **per
/// class**: a class is judged once every one of *its* units is placed
/// (intermediate states can't be ruled out, since an as-yet-unplaced unit may
/// fill the gap).
///
/// [classId] `null` = **every** class (the school-wide default), each judged
/// independently as it completes. Note this then scans all units on every
/// `permits` call — fine for single-school instances; the search is also
/// step-capped and only runs during explicit plan generation.
class NoGaps extends PlanConstraint {
  const NoGaps({this.classId, required this.label});

  final String? classId;

  @override
  final String label;

  @override
  bool permits(
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
  ) {
    // class → day → placed slots; plus each class's total unit count.
    final byClassDay = <String, Map<int, List<int>>>{};
    final totalByClass = <String, int>{};
    final incomplete = <String>{};
    for (final entry in unitsById.entries) {
      for (final cls in entry.value.klasseIds) {
        if (classId != null && cls != classId) continue;
        totalByClass[cls] = (totalByClass[cls] ?? 0) + 1;
        final coord = assignment[entry.key];
        if (coord == null) {
          incomplete.add(cls);
          continue;
        }
        ((byClassDay[cls] ??= {})[coord.day] ??= []).add(coord.slot);
      }
    }
    for (final cls in byClassDay.keys) {
      final days = byClassDay[cls]!;
      // Partial prune (sound): contiguity forces each day's final occupied set
      // to span its current [min,max], so Σ spans is a lower bound on the
      // class's total occupied slots = its unit count. If that already exceeds
      // the class total, the interior slots can never all be filled and the
      // branch is dead — caught long before the class is fully placed (without
      // this the rule pruned nothing until the leaf and the search thrashed).
      var requiredCells = 0;
      for (final slots in days.values) {
        slots.sort();
        requiredCells += slots.last - slots.first + 1;
      }
      if (requiredCells > totalByClass[cls]!) return false;
      if (incomplete.contains(cls)) continue; // completion check below only
      for (final slots in days.values) {
        // Distinct by class all-different, so contiguous ⇔ span == count.
        if (slots.last - slots.first + 1 != slots.length) return false;
      }
    }
    return true;
  }
}

/// "Unterricht beginnt jeden Tag in der 1. Stunde" — every day a class has any
/// lesson, its earliest lesson is at slot 0. Completion-checked per class like
/// [NoGaps]. [classId] `null` = **every** class except those in
/// [exceptClassIds] ("…wenn nicht ausdrücklich ausgenommen").
class StartsAtFirstSlot extends PlanConstraint {
  const StartsAtFirstSlot({
    this.classId,
    this.exceptClassIds = const {},
    required this.label,
  });

  final String? classId;
  final Set<String> exceptClassIds;

  @override
  final String label;

  bool _inScope(String cls) => classId != null
      ? cls == classId
      : !exceptClassIds.contains(cls);

  @override
  bool permits(
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
  ) {
    // class → day → (placed count, slot-0 already placed?); + class totals.
    final byClassDay = <String, Map<int, ({int count, bool hasSlot0})>>{};
    final totalByClass = <String, int>{};
    final incomplete = <String>{};
    for (final entry in unitsById.entries) {
      for (final cls in entry.value.klasseIds) {
        if (!_inScope(cls)) continue;
        totalByClass[cls] = (totalByClass[cls] ?? 0) + 1;
        final coord = assignment[entry.key];
        if (coord == null) {
          incomplete.add(cls);
          continue;
        }
        final byDay = byClassDay[cls] ??= {};
        final prev = byDay[coord.day] ?? (count: 0, hasSlot0: false);
        byDay[coord.day] = (
          count: prev.count + 1,
          hasSlot0: prev.hasSlot0 || coord.slot == 0,
        );
      }
    }
    for (final cls in byClassDay.keys) {
      final days = byClassDay[cls]!;
      // Partial prune (sound): every day the class uses must contain slot 0, so
      // a day whose placed lessons don't yet include it needs one extra cell
      // for it. Σ over used days is a lower bound on the class total; exceeding
      // it means slot 0 can't be reached on every used day — dead branch.
      var requiredCells = 0;
      for (final d in days.values) {
        requiredCells += d.count + (d.hasSlot0 ? 0 : 1);
      }
      if (requiredCells > totalByClass[cls]!) return false;
      if (incomplete.contains(cls)) continue; // completion check below only
      for (final d in days.values) {
        if (!d.hasSlot0) return false; // a used day's earliest lesson isn't 0
      }
    }
    return true;
  }
}

/// "Nur an [days]" — a resource (teacher / class) may be scheduled only on the
/// given days. Unary domain filter (the inverse of several [DayOff]s).
class OnlyDays extends PlanConstraint {
  const OnlyDays({required this.resourceId, required this.days, required this.label});

  final String resourceId;
  final Set<int> days;

  @override
  final String label;

  @override
  Iterable<SlotCoord> allowedFor(PlacementUnit unit, Iterable<SlotCoord> domain) =>
      _unitInvolves(unit, resourceId)
          ? domain.where((c) => days.contains(c.day))
          : domain;
}

/// "Nicht später als [latestSlot]" (0-based, inclusive) for a resource, on
/// [days] (null = every day). Unary domain filter. [resourceId] `null` =
/// whole school (every unit — the slot is blocked outright for everyone).
class LatestSlot extends PlanConstraint {
  const LatestSlot({
    this.resourceId,
    required this.latestSlot,
    this.days,
    required this.label,
  });

  /// `null` = whole school.
  final String? resourceId;
  final int latestSlot;
  final Set<int>? days;

  @override
  final String label;

  @override
  Iterable<SlotCoord> allowedFor(PlacementUnit unit, Iterable<SlotCoord> domain) =>
      (resourceId == null || _unitInvolves(unit, resourceId!))
          ? domain.where(
              (c) => (days != null && !days!.contains(c.day)) || c.slot <= latestSlot)
          : domain;
}

/// "Nicht früher als [earliestSlot]" (0-based, inclusive) for a resource, on
/// [days] (null = every day). Unary domain filter. [resourceId] `null` =
/// whole school (every unit — the slot is blocked outright for everyone).
/// Symmetric counterpart of [LatestSlot].
class EarliestSlot extends PlanConstraint {
  const EarliestSlot({
    this.resourceId,
    required this.earliestSlot,
    this.days,
    required this.label,
  });

  /// `null` = whole school.
  final String? resourceId;
  final int earliestSlot;
  final Set<int>? days;

  @override
  final String label;

  @override
  Iterable<SlotCoord> allowedFor(PlacementUnit unit, Iterable<SlotCoord> domain) =>
      (resourceId == null || _unitInvolves(unit, resourceId!))
          ? domain.where(
              (c) => (days != null && !days!.contains(c.day)) || c.slot >= earliestSlot)
          : domain;
}

/// "Raum X nur zu diesen Zeiten" — a room may only be used at the [allowed]
/// `(day, slot)` coordinates. Applies to any unit whose *effective* room (the
/// adapter already resolved inheritance) is [roomId]. Unary domain filter.
///
/// [allowed] is the **union** of every [RoomAvailabilitySpec] for this room —
/// the compiler merges them, because applying separate "only Di 3./4." and
/// "only Mi 1./2." filters in sequence would AND down to nothing.
class RoomAvailability extends PlanConstraint {
  const RoomAvailability({
    required this.roomId,
    required this.allowed,
    required this.label,
  });

  final String roomId;
  final Set<SlotCoord> allowed;

  @override
  final String label;

  @override
  Iterable<SlotCoord> allowedFor(PlacementUnit unit, Iterable<SlotCoord> domain) =>
      unit.roomIds.contains(roomId)
          ? domain.where(allowed.contains)
          : domain;
}

/// "Höchstens [maxGaps] Freistunden pro Tag" for a teacher (or class). A
/// *Freistunde* is a free period sandwiched between two lessons on the same day,
/// so the count for a day is `(span − lessons)` = `(maxSlot − minSlot + 1) −
/// count`. Partial assignments are pruned by a sound lower bound: each of the
/// resource's still-unplaced units fills at most one hole on one day, so when
/// the summed excess `Σ_day max(0, gaps − maxGaps)` exceeds the unplaced count
/// the branch can never recover — without this the constraint judged only
/// fully-placed resources, pruned nothing until the very end of each branch,
/// and the search exhausted its step budget on instances that were perfectly
/// solvable.
///
/// [resourceId] `null` = **every** teacher (the school-wide default). The
/// all-teachers form scans per teacher each `permits` call — acceptable for the
/// single-school instances we target; can be disabled if a large solve is slow.
class MaxGapsPerDay extends PlanConstraint {
  const MaxGapsPerDay({this.resourceId, required this.maxGaps, required this.label});

  final String? resourceId;
  final int maxGaps;

  @override
  final String label;

  @override
  bool permits(
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
  ) {
    if (resourceId != null) {
      return _okFor(
          assignment, unitsById, (u) => _unitInvolves(u, resourceId!));
    }
    final teachers = <String>{};
    for (final u in unitsById.values) {
      teachers.addAll(u.teacherIds);
    }
    for (final t in teachers) {
      if (!_okFor(assignment, unitsById, (u) => u.teacherIds.contains(t))) {
        return false;
      }
    }
    return true;
  }

  bool _okFor(
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
    bool Function(PlacementUnit) involves,
  ) {
    final byDay = <int, List<int>>{};
    var unplaced = 0;
    for (final entry in unitsById.entries) {
      if (!involves(entry.value)) continue;
      final coord = assignment[entry.key];
      if (coord == null) {
        unplaced++;
        continue;
      }
      (byDay[coord.day] ??= []).add(coord.slot);
    }
    // Lower bound: an unplaced unit fills at most one hole on one day (it can
    // also land elsewhere or widen a span, which only makes things worse), so
    // the days' summed gap excess must be repairable by the unplaced units.
    var repairNeed = 0;
    for (final slots in byDay.values) {
      slots.sort();
      final gaps = slots.last - slots.first + 1 - slots.length;
      if (gaps > maxGaps) repairNeed += gaps - maxGaps;
      if (repairNeed > unplaced) return false;
    }
    return true;
  }
}

/// "Mindestens [min] Stunden pro Tag" for a class — on every day the class has
/// any lesson at all, it has at least [min] (no 1–2-hour mini days). The
/// effective minimum is capped at the class's **total unit count**, so a class
/// with fewer than [min] weekly hours must bundle them on one day instead of
/// being unsatisfiable. Completion-checked per class like [NoGaps], with the
/// same partial-assignment prune shape as [MaxGapsPerDay]: each still-unplaced
/// unit of the class can fill at most one deficit hour, so when the summed
/// deficit over used days exceeds the unplaced count the branch is dead.
///
/// Like the other completion-checked class rules this judges only the solver's
/// *units* — in fill-only mode existing fixed lessons are obstacles, not units,
/// and don't count toward the minimum.
///
/// [classId] `null` = **every** class (the school-wide default).
class MinPerDay extends PlanConstraint {
  const MinPerDay({this.classId, required this.min, required this.label});

  final String? classId;
  final int min;

  @override
  final String label;

  @override
  bool permits(
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
  ) {
    // class → day → lesson count, plus per-class total/unplaced unit counts.
    final byClassDay = <String, Map<int, int>>{};
    final totalByClass = <String, int>{};
    final unplacedByClass = <String, int>{};
    for (final entry in unitsById.entries) {
      for (final cls in entry.value.klasseIds) {
        if (classId != null && cls != classId) continue;
        totalByClass[cls] = (totalByClass[cls] ?? 0) + 1;
        final coord = assignment[entry.key];
        if (coord == null) {
          unplacedByClass[cls] = (unplacedByClass[cls] ?? 0) + 1;
          continue;
        }
        final byDay = byClassDay[cls] ??= {};
        byDay[coord.day] = (byDay[coord.day] ?? 0) + 1;
      }
    }
    for (final cls in byClassDay.keys) {
      final total = totalByClass[cls]!;
      final effectiveMin = min < total ? min : total;
      // Lower bound: an unplaced unit fills at most one deficit hour (landing
      // on a fresh day only creates more deficit), so the summed shortfall
      // must be coverable by the class's unplaced units.
      var deficit = 0;
      for (final n in byClassDay[cls]!.values) {
        if (n < effectiveMin) deficit += effectiveMin - n;
      }
      if (deficit > (unplacedByClass[cls] ?? 0)) return false;
    }
    return true;
  }
}

/// "Mindestens [min] Stunden pro Tag" for a **teacher** — on every day the
/// teacher teaches at least one solver *unit*, their day total reaches [min].
/// The day total counts the teacher's placed units **plus** [baseCounts]
/// (existing lessons the solver plans around — the unselected classes'
/// obstacles — baked in by the compiler): a teacher whose remaining classes
/// already give them 3 Stunden on Monday only needs 1 unit there. Days with
/// only base lessons and no unit are *not* judged — the solver can't move
/// obstacles, so holding it responsible for them would make pre-existing thin
/// days infeasible through no fault of the plan.
///
/// **Deliberately uncapped** (unlike [MinPerDay]'s per-class cap): a teacher
/// with fewer weekly Stunden than [min] — or whose Stunden are diffused over
/// too many required days — genuinely cannot satisfy the rule, and the user
/// asked to be told that up front rather than have the rule silently relax.
/// The `teacherMinPerDayInfeasibility` preflight (run inside
/// `capacityInfeasibility`) names this rule before any search starts.
///
/// Completion-checked per teacher like [MinPerDay], with the same sound
/// partial prune: each still-unplaced unit of the teacher fills at most one
/// deficit hour, so when the summed deficit over unit-used days exceeds the
/// unplaced count the branch is dead.
///
/// [teacherId] `null` = **every** teacher (the school-wide default).
class TeacherMinPerDay extends PlanConstraint {
  const TeacherMinPerDay({
    this.teacherId,
    required this.min,
    this.baseCounts = const {},
    required this.label,
  });

  final String? teacherId;
  final int min;

  /// teacher id → day (0-based) → count of *obstacle* lessons (fixed
  /// assignments the solver plans around) the teacher already has there.
  final Map<String, Map<int, int>> baseCounts;

  @override
  final String label;

  int _baseAt(String teacher, int day) => baseCounts[teacher]?[day] ?? 0;

  @override
  bool permits(
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
  ) {
    // teacher → day → placed unit count, plus per-teacher unplaced counts.
    final byTeacherDay = <String, Map<int, int>>{};
    final unplacedByTeacher = <String, int>{};
    for (final entry in unitsById.entries) {
      for (final t in entry.value.teacherIds) {
        if (teacherId != null && t != teacherId) continue;
        final coord = assignment[entry.key];
        if (coord == null) {
          unplacedByTeacher[t] = (unplacedByTeacher[t] ?? 0) + 1;
          continue;
        }
        final byDay = byTeacherDay[t] ??= {};
        byDay[coord.day] = (byDay[coord.day] ?? 0) + 1;
      }
    }
    for (final t in byTeacherDay.keys) {
      // Sound partial prune: an unplaced unit fills at most one deficit hour
      // (landing on a fresh thin day only creates more deficit), so the
      // summed shortfall over unit-used days must be coverable by the
      // teacher's unplaced units. At completion (unplaced == 0) this *is*
      // the final check.
      var deficit = 0;
      for (final e in byTeacherDay[t]!.entries) {
        final total = e.value + _baseAt(t, e.key);
        if (total < min) deficit += min - total;
      }
      if (deficit > (unplacedByTeacher[t] ?? 0)) return false;
    }
    return true;
  }
}

/// Pin one placement unit (by [unitId]) to a single [coord] — a hard "diese
/// Stunde kommt auf genau diesen Slot". Used by chat-to-edit (§7) to honour an
/// explicit "verschiebe X auf Y". A unary domain filter scoped by unit id, so a
/// pinned unit's domain collapses to one slot and everything else flows around
/// it via the normal hard constraints.
class PinSlot extends PlanConstraint {
  const PinSlot({
    required this.unitId,
    required this.coord,
    required this.label,
  });

  final String unitId;
  final SlotCoord coord;

  @override
  final String label;

  @override
  Iterable<SlotCoord> allowedFor(PlacementUnit unit, Iterable<SlotCoord> domain) =>
      unit.id == unitId ? domain.where((c) => c == coord) : domain;
}

/// "Diese N Stunden am Stück" — the listed units must share a day and occupy
/// consecutive slots. Prunes early on a day mismatch (two listed units already
/// on different days), and checks contiguity once all are placed.
class Consecutive extends PlanConstraint {
  const Consecutive({required this.unitIds, required this.label});

  final List<String> unitIds;

  @override
  final String label;

  @override
  bool permits(
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
  ) {
    final coords = <SlotCoord>[];
    for (final id in unitIds) {
      final c = assignment[id];
      if (c != null) coords.add(c);
    }
    if (coords.isEmpty) return true;
    // All assigned members must already share a day.
    final days = {for (final c in coords) c.day};
    if (days.length > 1) return false;
    if (coords.length < unitIds.length) return true; // not all placed yet
    final slots = [for (final c in coords) c.slot]..sort();
    return slots.last - slots.first + 1 == slots.length;
  }

  @override
  Set<String> get propagatesFor => unitIds.toSet();

  /// Placing one member at [coord] forces every co-member onto the **same day**
  /// within `N-1` slots of it (the members occupy a contiguous run of length
  /// `N = unitIds.length`, so any two are at most `N-1` apart) — and never the
  /// same slot (distinct units). This collapses the partner's domain to a
  /// handful of slots the instant one member lands, so MRV seats it next instead
  /// of the search wandering off and thrashing. Sound: every dropped slot is one
  /// no valid completion could use.
  @override
  Iterable<SlotCoord> propagate(
    String placedId,
    SlotCoord coord,
    String targetId,
    Iterable<SlotCoord> domain,
  ) {
    if (!unitIds.contains(placedId) || !unitIds.contains(targetId)) {
      return domain;
    }
    final reach = unitIds.length - 1;
    return domain.where(
      (c) => c.day == coord.day && c != coord && (c.slot - coord.slot).abs() <= reach,
    );
  }
}
