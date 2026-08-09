/// JSON codec for [SolverInput] and [SolverResult] — the wire format that lets
/// a solve cross a **Web Worker** boundary (CLAUDE.md §"Automatic plan
/// generation").
///
/// **Why this exists.** Native `Isolate.spawn` deep-copies the live
/// [SolverInput] for free: both isolates run the same compiled program, so
/// objects carrying *methods* (every [PlanConstraint] / [SoftConstraint]) copy
/// intact. Web Workers instead communicate by `postMessage`, whose structured
/// clone drops methods and closures — a cloned `ForbidSlot` would arrive as
/// inert data with no `allowedFor`. Dart has no isolates on the web at all
/// (neither dart2js *nor* dart2wasm — that is blocked on the WebAssembly
/// shared-everything-threads proposal), so a worker is the only route to real
/// parallelism there, and an explicit codec is the only way across.
///
/// **Where the boundary sits.** We serialize the *compiled* [SolverInput], not
/// the upstream `ConstraintSpec`s. The specs look tempting (they already have
/// `toJson`), but they don't cover the problem: the fixed-lesson `PinSlot` /
/// `KeepAtSlot` constraints are built directly in `buildPlanRequest`, and the
/// warm-adjust and chat-edit paths assemble their inputs without the compiler
/// at all. `SolverInput` is the one boundary every path funnels through.
///
/// **Purity.** This library imports nothing outside the solver (no `package:`,
/// no Flutter, `dart:convert` only for the debug verifier), so the worker
/// entrypoint compiles with a plain `dart compile js` / `dart compile wasm` —
/// no Flutter build involvement.
///
/// ## Adding a constraint — read this
/// An unknown discriminator throws [SolverCodecException] rather than being
/// skipped. **Silently dropping a hard constraint would hand back a plan that
/// violates the planner's own rule** while looking perfectly valid — a §⚑2
/// data-consistency failure the user could only catch by eye. Loud failure is
/// the only safe behaviour here.
///
/// To keep that from being a web-only landmine, the native path re-verifies the
/// round-trip in debug builds ([debugVerifySolverInputRoundTrip]), so a
/// constraint added without a codec entry fails in the ordinary native test
/// suite instead of silently in the deployed browser build.
library;

import 'dart:convert';

import 'plan_constraints.dart';
import 'soft_constraints.dart';
import 'timetable_model.dart';

/// Thrown when a payload can't be encoded or decoded — an unregistered
/// constraint class, an unknown discriminator, or a malformed field. Never
/// swallowed: see the library doc on why dropping a constraint is unsafe.
class SolverCodecException implements Exception {
  const SolverCodecException(this.message);

  final String message;

  @override
  String toString() => 'SolverCodecException: $message';
}

// ── primitives ───────────────────────────────────────────────────────────────

/// `SlotCoord` travels as a compact `[day, slot]` pair (these dominate the
/// payload — a room-availability rule alone can carry dozens).
List<int> _coord(SlotCoord c) => [c.day, c.slot];

SlotCoord _toCoord(Object? j, String field) {
  if (j is List && j.length == 2 && j[0] is int && j[1] is int) {
    return SlotCoord(j[0] as int, j[1] as int);
  }
  throw SolverCodecException('field "$field": expected [day, slot], got $j');
}

Map<String, Object?> _obj(Object? j, String field) => j is Map
    ? j.cast<String, Object?>()
    : throw SolverCodecException('field "$field": expected object, got $j');

List<Object?> _list(Object? j, String field) => j is List
    ? j
    : throw SolverCodecException('field "$field": expected list, got $j');

String _str(Map<String, Object?> m, String field) {
  final v = m[field];
  return v is String
      ? v
      : throw SolverCodecException('field "$field": expected string, got $v');
}

String? _strOrNull(Map<String, Object?> m, String field) {
  final v = m[field];
  if (v == null) return null;
  return v is String
      ? v
      : throw SolverCodecException('field "$field": expected string?, got $v');
}

int _int(Map<String, Object?> m, String field) {
  final v = m[field];
  return v is int
      ? v
      : throw SolverCodecException('field "$field": expected int, got $v');
}

Set<int> _intSet(Map<String, Object?> m, String field) =>
    {for (final v in _list(m[field], field)) v as int};

/// Nullable int set — `null` and the *empty* set mean different things in the
/// vocabulary (`days: null` = every day, `days: {}` = no day), so the
/// distinction must survive the round trip.
Set<int>? _intSetOrNull(Map<String, Object?> m, String field) {
  final v = m[field];
  if (v == null) return null;
  return {for (final e in _list(v, field)) e as int};
}

Set<String> _strSet(Map<String, Object?> m, String field) =>
    {for (final v in _list(m[field], field)) v as String};

Set<SlotCoord> _coordSet(Map<String, Object?> m, String field) =>
    {for (final v in _list(m[field], field)) _toCoord(v, field)};

/// `Map<String, Map<int, int>>` (a `baseCounts` table) — JSON object keys are
/// strings, so the inner day keys are stringified and parsed back.
Map<String, Object?> _baseCounts(Map<String, Map<int, int>> v) => {
  for (final e in v.entries)
    e.key: {for (final d in e.value.entries) '${d.key}': d.value},
};

Map<String, Map<int, int>> _toBaseCounts(Object? j, String field) {
  final outer = _obj(j, field);
  return {
    for (final e in outer.entries)
      e.key: {
        for (final d in _obj(e.value, field).entries)
          int.parse(d.key): d.value as int,
      },
  };
}

Map<String, Object?> _footprint(AttributeFootprint f) => {
  for (final e in f.entries) e.key: e.value.toList(),
};

AttributeFootprint _toFootprint(Object? j, String field) {
  if (j == null) return const {};
  final m = _obj(j, field);
  return {
    for (final e in m.entries)
      e.key: {for (final v in _list(e.value, field)) v as String},
  };
}

// ── units & obstacles ────────────────────────────────────────────────────────

Map<String, Object?> _encodeMember(UnitMember m) => {
  'klasseId': m.klasseId,
  'teacherId': m.teacherId,
  'roomId': m.roomId,
  'footprint': _footprint(m.footprint),
};

UnitMember _decodeMember(Object? j) {
  final m = _obj(j, 'member');
  return UnitMember(
    klasseId: _str(m, 'klasseId'),
    teacherId: _str(m, 'teacherId'),
    roomId: _strOrNull(m, 'roomId'),
    footprint: _toFootprint(m['footprint'], 'footprint'),
  );
}

/// [PlacementUnit]'s derived resource sets are recomputed by its constructor,
/// so only `id` + `members` travel.
Map<String, Object?> encodeUnit(PlacementUnit u) => {
  'id': u.id,
  'members': [for (final m in u.members) _encodeMember(m)],
};

PlacementUnit decodeUnit(Object? j) {
  final m = _obj(j, 'unit');
  return PlacementUnit(
    id: _str(m, 'id'),
    members: [for (final e in _list(m['members'], 'members')) _decodeMember(e)],
  );
}

Map<String, Object?> encodeObstacle(FixedAssignment o) => {
  'klasseId': o.klasseId,
  'teacherId': o.teacherId,
  'roomId': o.roomId,
  'coord': _coord(o.coord),
  'footprint': _footprint(o.footprint),
};

FixedAssignment decodeObstacle(Object? j) {
  final m = _obj(j, 'obstacle');
  return FixedAssignment(
    klasseId: _str(m, 'klasseId'),
    teacherId: _str(m, 'teacherId'),
    roomId: _strOrNull(m, 'roomId'),
    coord: _toCoord(m['coord'], 'coord'),
    footprint: _toFootprint(m['footprint'], 'footprint'),
  );
}

// ── hard constraints ─────────────────────────────────────────────────────────

/// Encode one hard constraint. The `_` arm throws: a constraint class without a
/// codec entry must not reach a worker as a silent no-op (library doc).
Map<String, Object?> encodeHardConstraint(PlanConstraint c) => switch (c) {
  ForbidSlot v => {
    't': 'forbidSlot',
    'resourceId': v.resourceId,
    'slots': v.slots.toList(),
    'days': v.days?.toList(),
    'label': v.label,
  },
  DayOff v => {
    't': 'dayOff',
    'resourceId': v.resourceId,
    'day': v.day,
    'label': v.label,
  },
  MaxPerDay v => {
    't': 'maxPerDay',
    'resourceId': v.resourceId,
    'max': v.max,
    'label': v.label,
  },
  NoGaps v => {'t': 'noGaps', 'classId': v.classId, 'label': v.label},
  StartsAtFirstSlot v => {
    't': 'startsAtFirstSlot',
    'classId': v.classId,
    'exceptClassIds': v.exceptClassIds.toList(),
    'label': v.label,
  },
  OnlyDays v => {
    't': 'onlyDays',
    'resourceId': v.resourceId,
    'days': v.days.toList(),
    'label': v.label,
  },
  LatestSlot v => {
    't': 'latestSlot',
    'resourceId': v.resourceId,
    'latestSlot': v.latestSlot,
    'days': v.days?.toList(),
    'label': v.label,
  },
  EarliestSlot v => {
    't': 'earliestSlot',
    'resourceId': v.resourceId,
    'earliestSlot': v.earliestSlot,
    'days': v.days?.toList(),
    'label': v.label,
  },
  RoomAvailability v => {
    't': 'roomAvailability',
    'roomId': v.roomId,
    'allowed': [for (final c in v.allowed) _coord(c)],
    'label': v.label,
  },
  MaxGapsPerDay v => {
    't': 'maxGapsPerDay',
    'resourceId': v.resourceId,
    'maxGaps': v.maxGaps,
    'label': v.label,
  },
  MinPerDay v => {
    't': 'minPerDay',
    'classId': v.classId,
    'min': v.min,
    'label': v.label,
  },
  TeacherMinPerDay v => {
    't': 'teacherMinPerDay',
    'teacherId': v.teacherId,
    'min': v.min,
    'baseCounts': _baseCounts(v.baseCounts),
    'label': v.label,
  },
  PinSlot v => {
    't': 'pinSlot',
    'unitId': v.unitId,
    'coord': _coord(v.coord),
    'label': v.label,
  },
  Consecutive v => {
    't': 'consecutive',
    'unitIds': v.unitIds,
    'label': v.label,
  },
  _ => throw SolverCodecException(
    'hard constraint ${c.runtimeType} has no codec entry — add one in '
    'solver_codec.dart, or it will be lost crossing a Web Worker boundary',
  ),
};

PlanConstraint decodeHardConstraint(Object? j) {
  final m = _obj(j, 'hard constraint');
  final t = m['t'];
  return switch (t) {
    'forbidSlot' => ForbidSlot(
      resourceId: _str(m, 'resourceId'),
      slots: _intSet(m, 'slots'),
      days: _intSetOrNull(m, 'days'),
      label: _str(m, 'label'),
    ),
    'dayOff' => DayOff(
      resourceId: _str(m, 'resourceId'),
      day: _int(m, 'day'),
      label: _str(m, 'label'),
    ),
    'maxPerDay' => MaxPerDay(
      resourceId: _str(m, 'resourceId'),
      max: _int(m, 'max'),
      label: _str(m, 'label'),
    ),
    'noGaps' => NoGaps(
      classId: _strOrNull(m, 'classId'),
      label: _str(m, 'label'),
    ),
    'startsAtFirstSlot' => StartsAtFirstSlot(
      classId: _strOrNull(m, 'classId'),
      exceptClassIds: _strSet(m, 'exceptClassIds'),
      label: _str(m, 'label'),
    ),
    'onlyDays' => OnlyDays(
      resourceId: _str(m, 'resourceId'),
      days: _intSet(m, 'days'),
      label: _str(m, 'label'),
    ),
    'latestSlot' => LatestSlot(
      resourceId: _strOrNull(m, 'resourceId'),
      latestSlot: _int(m, 'latestSlot'),
      days: _intSetOrNull(m, 'days'),
      label: _str(m, 'label'),
    ),
    'earliestSlot' => EarliestSlot(
      resourceId: _strOrNull(m, 'resourceId'),
      earliestSlot: _int(m, 'earliestSlot'),
      days: _intSetOrNull(m, 'days'),
      label: _str(m, 'label'),
    ),
    'roomAvailability' => RoomAvailability(
      roomId: _str(m, 'roomId'),
      allowed: _coordSet(m, 'allowed'),
      label: _str(m, 'label'),
    ),
    'maxGapsPerDay' => MaxGapsPerDay(
      resourceId: _strOrNull(m, 'resourceId'),
      maxGaps: _int(m, 'maxGaps'),
      label: _str(m, 'label'),
    ),
    'minPerDay' => MinPerDay(
      classId: _strOrNull(m, 'classId'),
      min: _int(m, 'min'),
      label: _str(m, 'label'),
    ),
    'teacherMinPerDay' => TeacherMinPerDay(
      teacherId: _strOrNull(m, 'teacherId'),
      min: _int(m, 'min'),
      baseCounts: _toBaseCounts(m['baseCounts'], 'baseCounts'),
      label: _str(m, 'label'),
    ),
    'pinSlot' => PinSlot(
      unitId: _str(m, 'unitId'),
      coord: _toCoord(m['coord'], 'coord'),
      label: _str(m, 'label'),
    ),
    'consecutive' => Consecutive(
      unitIds: [for (final v in _list(m['unitIds'], 'unitIds')) v as String],
      label: _str(m, 'label'),
    ),
    _ => throw SolverCodecException('unknown hard constraint type "$t"'),
  };
}

// ── soft constraints ─────────────────────────────────────────────────────────

Map<String, Object?> encodeSoftConstraint(SoftConstraint c) => switch (c) {
  PreferEarlySlots v => {
    't': 'preferEarlySlots',
    'weight': v.weight,
    'klasseId': v.klasseId,
    'teacherId': v.teacherId,
    'label': v.label,
  },
  KeepAtSlot v => {
    't': 'keepAtSlot',
    'unitId': v.unitId,
    'coord': _coord(v.coord),
    'weight': v.weight,
    'label': v.label,
  },
  AvoidDay v => {
    't': 'avoidDay',
    'resourceId': v.resourceId,
    'day': v.day,
    'weight': v.weight,
    'label': v.label,
  },
  SpreadAcrossDays v => {
    't': 'spreadAcrossDays',
    'weight': v.weight,
    'klasseId': v.klasseId,
    'teacherId': v.teacherId,
    'label': v.label,
  },
  SoftConsecutive v => {
    't': 'softConsecutive',
    'unitIds': v.unitIds,
    'weight': v.weight,
    'label': v.label,
  },
  SoftForbidSlot v => {
    't': 'softForbidSlot',
    'resourceId': v.resourceId,
    'slots': v.slots.toList(),
    'days': v.days?.toList(),
    'weight': v.weight,
    'label': v.label,
  },
  SoftOnlyDays v => {
    't': 'softOnlyDays',
    'resourceId': v.resourceId,
    'days': v.days.toList(),
    'weight': v.weight,
    'label': v.label,
  },
  SoftLatestSlot v => {
    't': 'softLatestSlot',
    'resourceId': v.resourceId,
    'latestSlot': v.latestSlot,
    'days': v.days?.toList(),
    'weight': v.weight,
    'label': v.label,
  },
  SoftEarliestSlot v => {
    't': 'softEarliestSlot',
    'resourceId': v.resourceId,
    'earliestSlot': v.earliestSlot,
    'days': v.days?.toList(),
    'weight': v.weight,
    'label': v.label,
  },
  SoftRoomAvailability v => {
    't': 'softRoomAvailability',
    'roomId': v.roomId,
    'allowed': [for (final c in v.allowed) _coord(c)],
    'weight': v.weight,
    'label': v.label,
  },
  SoftTeacherMinPerDay v => {
    't': 'softTeacherMinPerDay',
    'teacherId': v.teacherId,
    'min': v.min,
    'baseCounts': _baseCounts(v.baseCounts),
    'weight': v.weight,
    'label': v.label,
  },
  SoftMaxPerDay v => {
    't': 'softMaxPerDay',
    'resourceId': v.resourceId,
    'max': v.max,
    'weight': v.weight,
    'label': v.label,
  },
  _ => throw SolverCodecException(
    'soft constraint ${c.runtimeType} has no codec entry — add one in '
    'solver_codec.dart, or it will be lost crossing a Web Worker boundary',
  ),
};

SoftConstraint decodeSoftConstraint(Object? j) {
  final m = _obj(j, 'soft constraint');
  final t = m['t'];
  return switch (t) {
    'preferEarlySlots' => PreferEarlySlots(
      weight: _int(m, 'weight'),
      klasseId: _strOrNull(m, 'klasseId'),
      teacherId: _strOrNull(m, 'teacherId'),
      label: _str(m, 'label'),
    ),
    'keepAtSlot' => KeepAtSlot(
      unitId: _str(m, 'unitId'),
      coord: _toCoord(m['coord'], 'coord'),
      weight: _int(m, 'weight'),
      label: _str(m, 'label'),
    ),
    'avoidDay' => AvoidDay(
      resourceId: _str(m, 'resourceId'),
      day: _int(m, 'day'),
      weight: _int(m, 'weight'),
      label: _str(m, 'label'),
    ),
    'spreadAcrossDays' => SpreadAcrossDays(
      weight: _int(m, 'weight'),
      klasseId: _strOrNull(m, 'klasseId'),
      teacherId: _strOrNull(m, 'teacherId'),
      label: _str(m, 'label'),
    ),
    'softConsecutive' => SoftConsecutive(
      unitIds: [for (final v in _list(m['unitIds'], 'unitIds')) v as String],
      weight: _int(m, 'weight'),
      label: _str(m, 'label'),
    ),
    'softForbidSlot' => SoftForbidSlot(
      resourceId: _str(m, 'resourceId'),
      slots: _intSet(m, 'slots'),
      days: _intSetOrNull(m, 'days'),
      weight: _int(m, 'weight'),
      label: _str(m, 'label'),
    ),
    'softOnlyDays' => SoftOnlyDays(
      resourceId: _str(m, 'resourceId'),
      days: _intSet(m, 'days'),
      weight: _int(m, 'weight'),
      label: _str(m, 'label'),
    ),
    'softLatestSlot' => SoftLatestSlot(
      resourceId: _strOrNull(m, 'resourceId'),
      latestSlot: _int(m, 'latestSlot'),
      days: _intSetOrNull(m, 'days'),
      weight: _int(m, 'weight'),
      label: _str(m, 'label'),
    ),
    'softEarliestSlot' => SoftEarliestSlot(
      resourceId: _strOrNull(m, 'resourceId'),
      earliestSlot: _int(m, 'earliestSlot'),
      days: _intSetOrNull(m, 'days'),
      weight: _int(m, 'weight'),
      label: _str(m, 'label'),
    ),
    'softRoomAvailability' => SoftRoomAvailability(
      roomId: _str(m, 'roomId'),
      allowed: _coordSet(m, 'allowed'),
      weight: _int(m, 'weight'),
      label: _str(m, 'label'),
    ),
    'softTeacherMinPerDay' => SoftTeacherMinPerDay(
      teacherId: _strOrNull(m, 'teacherId'),
      min: _int(m, 'min'),
      baseCounts: _toBaseCounts(m['baseCounts'], 'baseCounts'),
      weight: _int(m, 'weight'),
      label: _str(m, 'label'),
    ),
    'softMaxPerDay' => SoftMaxPerDay(
      resourceId: _str(m, 'resourceId'),
      max: _int(m, 'max'),
      weight: _int(m, 'weight'),
      label: _str(m, 'label'),
    ),
    _ => throw SolverCodecException('unknown soft constraint type "$t"'),
  };
}

// ── SolverInput / SolverResult ───────────────────────────────────────────────

Map<String, Object?> encodeSolverInput(SolverInput input) => {
  'numDays': input.numDays,
  'numSlots': input.numSlots,
  'units': [for (final u in input.units) encodeUnit(u)],
  'obstacles': [for (final o in input.obstacles) encodeObstacle(o)],
  'constraints': [
    for (final c in input.constraints) encodeHardConstraint(c),
  ],
  'softConstraints': [
    for (final c in input.softConstraints) encodeSoftConstraint(c),
  ],
};

SolverInput decodeSolverInput(Object? j) {
  final m = _obj(j, 'SolverInput');
  return SolverInput(
    numDays: _int(m, 'numDays'),
    numSlots: _int(m, 'numSlots'),
    units: [for (final u in _list(m['units'], 'units')) decodeUnit(u)],
    obstacles: [
      for (final o in _list(m['obstacles'], 'obstacles')) decodeObstacle(o),
    ],
    constraints: [
      for (final c in _list(m['constraints'], 'constraints'))
        decodeHardConstraint(c),
    ],
    softConstraints: [
      for (final c in _list(m['softConstraints'], 'softConstraints'))
        decodeSoftConstraint(c),
    ],
  );
}

/// Placement map `unitId → SlotCoord` — the payload of every incumbent
/// heartbeat as well as the final [SolverResult], so it stays compact.
Map<String, Object?> encodePlacements(Map<String, SlotCoord> placements) => {
  for (final e in placements.entries) e.key: _coord(e.value),
};

Map<String, SlotCoord> decodePlacements(Object? j) {
  final m = _obj(j, 'placements');
  return {
    for (final e in m.entries) e.key: _toCoord(e.value, 'placements[${e.key}]'),
  };
}

Map<String, Object?> encodeSolverResult(SolverResult r) => {
  'feasible': r.feasible,
  'placements': encodePlacements(r.placements),
};

SolverResult decodeSolverResult(Object? j) {
  final m = _obj(j, 'SolverResult');
  final feasible = m['feasible'];
  if (feasible is! bool) {
    throw SolverCodecException('field "feasible": expected bool, got $feasible');
  }
  return feasible
      ? SolverResult.feasible(decodePlacements(m['placements']))
      : const SolverResult.infeasible();
}

// ── debug guard ──────────────────────────────────────────────────────────────

/// Assert that [input] survives an encode → decode → encode cycle unchanged.
///
/// Called on the **native** solve path under `assert` (see
/// `plan_solve_isolate.dart`), where the codec is not otherwise needed —
/// `Isolate.spawn` copies the live objects. That is exactly why the guard
/// belongs there: without it, a newly added constraint class with no codec
/// entry would pass every native test and only surface as a *silently wrong
/// plan* in the deployed web build. Here it throws in the ordinary test suite
/// instead.
///
/// Comparing re-encoded JSON (rather than the objects, which have no `==`)
/// catches both a missing class and a dropped field.
void debugVerifySolverInputRoundTrip(SolverInput input) {
  final once = jsonEncode(encodeSolverInput(input));
  final twice = jsonEncode(encodeSolverInput(decodeSolverInput(jsonDecode(once))));
  if (once != twice) {
    throw SolverCodecException(
      'SolverInput did not survive a JSON round trip — a constraint is losing '
      'a field in solver_codec.dart. This would corrupt the plan on the web '
      '(Web Worker) path.\nbefore: $once\nafter:  $twice',
    );
  }
}
