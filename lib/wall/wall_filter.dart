import 'package:flutter/material.dart';

/// Wall-level search & filter state. Held by `_WallBody` and exposed via
/// `_WallUiState.filter`. Purely in-memory — resets when the wall remounts
/// (Schuljahr change, app reload).
///
/// Three independent dimensions:
///  * [teacherIds]: highlight matching stunden; klasse-filter pulls in their
///    klassen when [affectedKlassenOnly] is true.
///  * [roomIds]: highlight stunden whose *effective* room is in the set;
///    klasse-filter pulls in matching klassen when [affectedKlassenOnly] is
///    true.
///  * [klasseIds]: hard restriction on which klasse columns render.
///
/// See [CLAUDE.md] / `THEMENSPEICHER.md` for the full UX contract.
@immutable
class FilterState {
  const FilterState({
    this.teacherIds = const {},
    this.roomIds = const {},
    this.klasseIds = const {},
    this.affectedKlassenOnly = false,
  });

  final Set<String> teacherIds;
  final Set<String> roomIds;
  final Set<String> klasseIds;

  /// "Betroffene Klassen" toggle. When true, the visible klasse set widens
  /// to include every klasse referenced by [teacherIds] or [roomIds] (in
  /// addition to anything in [klasseIds]). When false, the teacher and room
  /// filters are *display-only* — they highlight stunden but never expand
  /// or shrink the visible klasse columns; the only column-level restriction
  /// is then [klasseIds].
  final bool affectedKlassenOnly;

  bool get isEmpty =>
      teacherIds.isEmpty && roomIds.isEmpty && klasseIds.isEmpty;

  /// True iff any of the highlight axes (teachers, rooms) is non-empty.
  /// Stunden that don't match an active axis fade to a dimmed appearance
  /// while this is true.
  bool get hasHighlightAxes => teacherIds.isNotEmpty || roomIds.isNotEmpty;

  FilterState copyWith({
    Set<String>? teacherIds,
    Set<String>? roomIds,
    Set<String>? klasseIds,
    bool? affectedKlassenOnly,
  }) {
    return FilterState(
      teacherIds: teacherIds ?? this.teacherIds,
      roomIds: roomIds ?? this.roomIds,
      klasseIds: klasseIds ?? this.klasseIds,
      affectedKlassenOnly: affectedKlassenOnly ?? this.affectedKlassenOnly,
    );
  }

  FilterState withTeacher(String id, {required bool include}) {
    final next = {...teacherIds};
    if (include) {
      next.add(id);
    } else {
      next.remove(id);
    }
    return copyWith(teacherIds: next);
  }

  FilterState withRoom(String id, {required bool include}) {
    final next = {...roomIds};
    if (include) {
      next.add(id);
    } else {
      next.remove(id);
    }
    return copyWith(roomIds: next);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FilterState &&
          affectedKlassenOnly == other.affectedKlassenOnly &&
          _setEq(teacherIds, other.teacherIds) &&
          _setEq(roomIds, other.roomIds) &&
          _setEq(klasseIds, other.klasseIds);

  @override
  int get hashCode => Object.hash(
        Object.hashAllUnordered(teacherIds),
        Object.hashAllUnordered(roomIds),
        Object.hashAllUnordered(klasseIds),
        affectedKlassenOnly,
      );

  static bool _setEq(Set<String> a, Set<String> b) {
    if (a.length != b.length) return false;
    for (final e in a) {
      if (!b.contains(e)) return false;
    }
    return true;
  }
}

/// Palette used to assign a distinct outline colour to each teacher in the
/// active teacher filter. Picked for readability on the existing teacher
/// background colours — saturated mid-tones with enough contrast against
/// both light and dark teacher cards.
const List<Color> kFilterPalette = [
  Color(0xFFEC407A), // pink
  Color(0xFF42A5F5), // blue
  Color(0xFF66BB6A), // green
  Color(0xFFFFA726), // orange
  Color(0xFFAB47BC), // purple
  Color(0xFF26C6DA), // cyan
  Color(0xFFFFCA28), // amber
  Color(0xFF8D6E63), // brown
];

/// Maps the active teacher filter set to colours from [kFilterPalette].
/// Sorted teacher ids for stable assignment as the user toggles teachers
/// in and out.
Map<String, Color> teacherFilterColors(Set<String> teacherIds) {
  final sorted = teacherIds.toList()..sort();
  return {
    for (var i = 0; i < sorted.length; i++)
      sorted[i]: kFilterPalette[i % kFilterPalette.length],
  };
}

/// Shared accent colour for the room filter highlight border — a single
/// hue is enough because rooms don't carry per-room colour identity the
/// way teachers do.
const Color kRoomFilterColor = Color(0xFF1E88E5);

/// Result of evaluating a [FilterState] against a single stunde's
/// (teacherId, effective roomId).
class FilterMatch {
  const FilterMatch({required this.highlightColor, required this.dimmed});

  /// Non-null when this stunde matches at least one active highlight axis
  /// (teacher or room). Used as the filter outline colour: per-teacher
  /// when the match is teacher-driven (so multi-teacher filters stay
  /// distinguishable), otherwise [kRoomFilterColor].
  final Color? highlightColor;

  /// True when an axis is active and this stunde does *not* match — the
  /// Plättchen is rendered at reduced opacity so the wall reads as
  /// "matching plättchen lit up against a faded background".
  final bool dimmed;
}

FilterMatch evaluateFilter({
  required FilterState filter,
  required String teacherId,
  required String? effectiveRoomId,
}) {
  if (!filter.hasHighlightAxes) {
    return const FilterMatch(highlightColor: null, dimmed: false);
  }
  final teacherHit = filter.teacherIds.contains(teacherId);
  final roomHit =
      effectiveRoomId != null && filter.roomIds.contains(effectiveRoomId);
  if (!teacherHit && !roomHit) {
    return const FilterMatch(highlightColor: null, dimmed: true);
  }
  if (teacherHit) {
    final colors = teacherFilterColors(filter.teacherIds);
    return FilterMatch(
      highlightColor: colors[teacherId] ?? kFilterPalette.first,
      dimmed: false,
    );
  }
  return const FilterMatch(highlightColor: kRoomFilterColor, dimmed: false);
}
