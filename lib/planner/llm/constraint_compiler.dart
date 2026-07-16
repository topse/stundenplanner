import '../solver/plan_constraints.dart';
import '../solver/soft_constraints.dart';
import '../solver/timetable_model.dart';
import 'constraint_spec.dart';

/// The two solver-side constraint sets a spec list compiles into: [hard]
/// (`PlanConstraint`, must hold) and [soft] (`SoftConstraint`, minimised). They
/// feed `SolverInput.constraints` / `.softConstraints` respectively.
typedef CompiledConstraints = ({
  List<PlanConstraint> hard,
  List<SoftConstraint> soft,
});

/// Compile validated [ConstraintSpec]s into solver constraints
/// (CLAUDE.md §"Automatic plan generation" / §3.4). The split exists because specs
/// reference *domain entities* while solver constraints reference *placement
/// units*: a `consecutive` spec names a blueprint, which only becomes concrete
/// unit ids after `BlueprintSolverAdapter.buildInput` has minted them.
///
/// [unitIdsByBlueprint] maps a blueprint id to the unit ids produced for it
/// (`"<blueprintId>#0"`, `"#1"`, …, in occurrence order). A `consecutive(bp, n)`
/// spec binds to the first `n` of those. A spec whose blueprint produced fewer
/// than `n` units (or none — e.g. fully satisfied in fill-only mode) is dropped,
/// since the constraint can't apply.
///
/// [teacherObstacleDayCounts] (teacher id → 0-based day → obstacle lesson
/// count) is the request builder's summary of the *fixed assignments* the
/// solve plans around — a teacher's existing lessons in unselected classes.
/// The `teacherMinPerDay` rule counts them toward the teacher's day total
/// (both forms), so a day already carrying 3 obstacle Stunden only needs one
/// placed unit to reach a minimum of 4. Callers without obstacles (the
/// chat-edit re-solve places the whole wall as units) omit it.
CompiledConstraints compileConstraintSpecs(
  Iterable<ConstraintSpec> specs, {
  required Map<String, List<String>> unitIdsByBlueprint,
  required EntityCatalog catalog,
  Map<String, Map<int, int>> teacherObstacleDayCounts = const {},
}) {
  final hard = <PlanConstraint>[];
  final soft = <SoftConstraint>[];

  // Room availability is unioned per room first: separate "nur Di 3./4." and
  // "nur Mi 1./2." domain filters applied in sequence would AND down to nothing,
  // so every spec for one room becomes a single constraint over the union of its
  // (day × slot) windows. Hard and soft are unioned independently.
  final hardRoomWindows = <String, Set<SlotCoord>>{};
  final softRoomWindows = <String, Set<SlotCoord>>{};
  final softRoomWeight = <String, int>{};
  for (final spec in specs) {
    if (spec is RoomAvailabilitySpec) {
      final target = spec.soft ? softRoomWindows : hardRoomWindows;
      final allowed = target[spec.roomId] ??= <SlotCoord>{};
      for (final d in spec.days) {
        for (final s in spec.slots) {
          allowed.add(SlotCoord(d, s));
        }
      }
      if (spec.soft) softRoomWeight[spec.roomId] = spec.weight;
    }
  }
  hardRoomWindows.forEach((roomId, allowed) {
    hard.add(RoomAvailability(
      roomId: roomId,
      allowed: allowed,
      label: _roomAvailabilityLabel(roomId, allowed, catalog, false),
    ));
  });
  softRoomWindows.forEach((roomId, allowed) {
    soft.add(SoftRoomAvailability(
      roomId: roomId,
      allowed: allowed,
      weight: softRoomWeight[roomId] ?? 1,
      label: _roomAvailabilityLabel(roomId, allowed, catalog, true),
    ));
  });

  for (final spec in specs) {
    switch (spec) {
      case ForbidSlotSpec():
        if (spec.soft) {
          soft.add(SoftForbidSlot(
            resourceId: spec.resourceId,
            slots: spec.slots,
            days: spec.days,
            weight: spec.weight,
            label: spec.label(catalog),
          ));
        } else {
          hard.add(ForbidSlot(
            resourceId: spec.resourceId,
            slots: spec.slots,
            days: spec.days,
            label: spec.label(catalog),
          ));
        }
      case DayOffSpec():
        if (spec.soft) {
          // Soft "frei" = AvoidDay (the existing soft day penalty).
          soft.add(AvoidDay(
            resourceId: spec.resourceId,
            day: spec.day,
            weight: spec.weight,
            label: spec.label(catalog),
          ));
        } else {
          hard.add(DayOff(
            resourceId: spec.resourceId,
            day: spec.day,
            label: spec.label(catalog),
          ));
        }
      case MaxPerDaySpec():
        if (spec.soft) {
          soft.add(SoftMaxPerDay(
            resourceId: spec.resourceId,
            max: spec.max,
            weight: spec.weight,
            label: spec.label(catalog),
          ));
        } else {
          hard.add(MaxPerDay(
            resourceId: spec.resourceId,
            max: spec.max,
            label: spec.label(catalog),
          ));
        }
      case NoGapsSpec():
        hard.add(NoGaps(classId: spec.classId, label: spec.label(catalog)));
      case StartsAtFirstSlotSpec():
        hard.add(StartsAtFirstSlot(
          classId: spec.classId,
          exceptClassIds: spec.exceptClassIds,
          label: spec.label(catalog),
        ));
      case ConsecutiveSpec():
        final units = unitIdsByBlueprint[spec.blueprintId] ?? const [];
        if (units.length < spec.count) break; // can't bind — drop silently
        hard.add(Consecutive(
          unitIds: units.take(spec.count).toList(),
          label: spec.label(catalog),
        ));
      case DoppelstundenSpec():
        // Bind each blueprint's units into back-to-back blocks of 2 (one block
        // of 3 when the count is odd). Each block becomes a hard Consecutive.
        final bpIds = spec.blueprintId == null
            ? unitIdsByBlueprint.keys
            : [spec.blueprintId!];
        for (final bp in bpIds) {
          final ids = unitIdsByBlueprint[bp];
          if (ids == null) continue;
          for (final block in _doppelstundenBlocks(ids)) {
            hard.add(Consecutive(unitIds: block, label: spec.label(catalog)));
          }
        }
      case OnlyDaysSpec():
        if (spec.soft) {
          soft.add(SoftOnlyDays(
            resourceId: spec.resourceId,
            days: spec.days,
            weight: spec.weight,
            label: spec.label(catalog),
          ));
        } else {
          hard.add(OnlyDays(
            resourceId: spec.resourceId,
            days: spec.days,
            label: spec.label(catalog),
          ));
        }
      case LatestSlotSpec():
        if (spec.soft) {
          soft.add(SoftLatestSlot(
            resourceId: spec.resourceId,
            latestSlot: spec.latestSlot,
            days: spec.days,
            weight: spec.weight,
            label: spec.label(catalog),
          ));
        } else {
          hard.add(LatestSlot(
            resourceId: spec.resourceId,
            latestSlot: spec.latestSlot,
            days: spec.days,
            label: spec.label(catalog),
          ));
        }
      case RoomAvailabilitySpec():
        break; // unioned per room above
      case MaxGapsPerDaySpec():
        hard.add(MaxGapsPerDay(
          resourceId: spec.resourceId,
          maxGaps: spec.maxGaps,
          label: spec.label(catalog),
        ));
      case MinPerDaySpec():
        hard.add(MinPerDay(
          classId: spec.classId,
          min: spec.min,
          label: spec.label(catalog),
        ));
      case PreferEarlySlotsSpec():
        soft.add(PreferEarlySlots(
          label: spec.label(catalog),
          weight: spec.weight,
          klasseId: spec.classId,
          teacherId: spec.teacherId,
        ));
      case AvoidDaySpec():
        soft.add(AvoidDay(
          resourceId: spec.resourceId,
          day: spec.day,
          weight: spec.weight,
          label: spec.label(catalog),
        ));
      case SpreadEvenlySpec():
        soft.add(SpreadAcrossDays(
          label: spec.label(catalog),
          weight: spec.weight,
          klasseId: spec.classId,
          teacherId: spec.teacherId,
        ));
      case TeacherMinPerDaySpec():
        if (spec.soft) {
          soft.add(SoftTeacherMinPerDay(
            teacherId: spec.teacherId,
            min: spec.min,
            baseCounts: teacherObstacleDayCounts,
            weight: spec.weight,
            label: spec.label(catalog),
          ));
        } else {
          hard.add(TeacherMinPerDay(
            teacherId: spec.teacherId,
            min: spec.min,
            baseCounts: teacherObstacleDayCounts,
            label: spec.label(catalog),
          ));
        }
      case FixedStundenSpec():
        // Compiled by the request builders, not here: the rule binds to the
        // wall's current fixed placements (PinSlot / KeepAtSlot per fixed
        // unit), which this compiler has no access to. See `buildPlanRequest`
        // / `solveAdjust` / `resolveEditOps`.
        break;
    }
  }
  return (hard: hard, soft: soft);
}

const _dayAbbrev = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

/// German label for a merged room-availability constraint, grouping the union of
/// allowed coords by day: "Raum Sporthalle: nur Di 3./4., Mi 1./2.".
String _roomAvailabilityLabel(
  String roomId,
  Set<SlotCoord> allowed,
  EntityCatalog catalog,
  bool soft,
) {
  final byDay = <int, List<int>>{};
  for (final c in allowed) {
    (byDay[c.day] ??= []).add(c.slot);
  }
  final parts = (byDay.keys.toList()..sort()).map((d) {
    final slots = byDay[d]!..sort();
    final abbrev = (d >= 0 && d < _dayAbbrev.length) ? _dayAbbrev[d] : 'Tag $d';
    return '$abbrev ${slots.map((s) => '${s + 1}.').join('/')}';
  }).join(', ');
  return 'Raum ${catalog.roomName(roomId)}: ${soft ? 'möglichst ' : ''}nur $parts';
}

/// Partition a blueprint's [ids] into back-to-back blocks: all pairs of 2, with
/// one block of **3** when the count is odd (the Dreierblock that absorbs the
/// odd lesson). A count of 1 yields no block (an unavoidable single).
List<List<String>> _doppelstundenBlocks(List<String> ids) {
  final blocks = <List<String>>[];
  var i = 0;
  if (ids.length.isOdd && ids.length >= 3) {
    blocks.add(ids.sublist(0, 3));
    i = 3;
  }
  while (i + 2 <= ids.length) {
    blocks.add(ids.sublist(i, i + 2));
    i += 2;
  }
  return blocks;
}
