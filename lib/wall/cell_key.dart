import 'column_anchor.dart';

/// Identifies a single cell on the timetable wall.
///
/// A cell is described by a [ColumnAnchor] (klasse / lehrer / raum) plus
/// (day, slot). The same Stunde is addressable under three different
/// [CellKey]s — one per anchor kind — so each anchor view sees the cell that
/// contains it.
///
/// The positional `CellKey(klasseId, day, slot)` constructor is preserved as
/// sugar for the klasse-anchored case so existing call sites keep compiling
/// while the codebase migrates to polymorphic anchors.
class CellKey {
  const CellKey.of(this.anchor, this.day, this.slot);

  CellKey(String klasseId, this.day, this.slot)
      : anchor = KlasseAnchor(klasseId);

  CellKey.klasse(String id, this.day, this.slot)
      : anchor = KlasseAnchor(id);

  CellKey.lehrer(String id, this.day, this.slot)
      : anchor = LehrerAnchor(id);

  CellKey.raum(String id, this.day, this.slot)
      : anchor = RaumAnchor(id);

  final ColumnAnchor anchor;
  final int day;
  final int slot;

  /// Convenience accessor for legacy klasse-only call sites. Returns the
  /// anchor's id — for [KlasseAnchor] cells that's the klasse id, matching
  /// pre-Phase-0 behaviour. For Lehrer/Raum cells the result is the teacher
  /// or room id; callers that pass it to `model.klasseFor(...)` will get a
  /// null klasse (the correct guard for "no klasse context here"). Callers
  /// that need true klasse semantics must explicitly check [isKlasse] first.
  String get klasseId => anchor.id;

  bool get isKlasse => anchor is KlasseAnchor;
  bool get isLehrer => anchor is LehrerAnchor;
  bool get isRaum => anchor is RaumAnchor;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CellKey &&
          anchor == other.anchor &&
          day == other.day &&
          slot == other.slot;

  @override
  int get hashCode => Object.hash(anchor, day, slot);

  @override
  String toString() => 'CellKey($anchor, day=$day, slot=$slot)';
}
