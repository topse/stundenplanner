import 'package:flutter/foundation.dart';

/// A column on the wall is anchored by one of three kinds of entity.
///
/// The same Stunde is a member of three cells simultaneously: its klasse-cell,
/// its lehrer-cell, and its raum-cell. The wall renders whichever anchors are
/// currently in the layout list (`_WallBody._layout`); the toolbar's three
/// preset buttons just replace that list with the all-klassen / all-lehrer /
/// all-räume snapshot. Hybrid layouts (Phase 4) drop in for free.
sealed class ColumnAnchor {
  const ColumnAnchor(this.id);

  final String id;

  /// Short discriminator for debug strings / logs and for persistence in
  /// `UserWallLayout.anchorOrder` (Phase 2).
  String get kind;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ColumnAnchor &&
          runtimeType == other.runtimeType &&
          id == other.id;

  @override
  int get hashCode => Object.hash(runtimeType, id);

  @override
  String toString() => '$kind:$id';
}

class KlasseAnchor extends ColumnAnchor {
  const KlasseAnchor(super.id);

  @override
  String get kind => 'klasse';
}

class LehrerAnchor extends ColumnAnchor {
  const LehrerAnchor(super.id);

  @override
  String get kind => 'lehrer';
}

class RaumAnchor extends ColumnAnchor {
  const RaumAnchor(super.id);

  @override
  String get kind => 'raum';
}

/// Which of the four toolbar buttons is currently driving [`_WallBody._layout`].
/// Tracked separately from the layout list so the Custom preset's
/// header-menu actions (Replace / Insert / Remove) only surface in
/// Custom mode — a Custom layout that happens to be all-klassen would
/// otherwise be indistinguishable from the Klassen kind-preset.
///
/// Not persisted (per Phase 4 decision); wall opens on [klassen] on
/// every remount. Toolbar buttons set this together with `_layout`.
enum WallPreset { klassen, lehrer, raeume, custom }

/// Move [anchor] within the layout list held by [notifier] so that, after
/// the move, it occupies position [targetIndex] in the *currently visible
/// list* (i.e. the same index the user dropped onto). The list is replaced
/// with a fresh copy; if [anchor] isn't present in the current list the
/// call is a no-op. Phase 2 T2-5 also persists the new list through
/// `UserWallLayoutRepository`; in the meantime this is in-memory only.
void reorderLayoutAnchor(
  ValueNotifier<List<ColumnAnchor>> notifier,
  ColumnAnchor anchor,
  int targetIndex,
) {
  final current = notifier.value;
  final from = current.indexOf(anchor);
  if (from < 0) return;
  if (from == targetIndex) return;
  // Clamp into a valid range. The drop target is the *destination column*
  // the user dropped onto; when moving an entry forward in the list we
  // remove it first so the indices shift by one — `_KlasseColumn._index`
  // already accounts for that by always passing the visual drop slot.
  final next = List<ColumnAnchor>.of(current)..removeAt(from);
  final insertAt = targetIndex > current.length
      ? next.length
      : (targetIndex > from ? targetIndex - 1 : targetIndex);
  next.insert(insertAt.clamp(0, next.length), anchor);
  notifier.value = List<ColumnAnchor>.unmodifiable(next);
}
