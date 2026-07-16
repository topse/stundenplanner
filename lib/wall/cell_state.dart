import 'package:flutter/foundation.dart' show listEquals;

import '../models/models.dart';
import 'cell_key.dart';

/// Immutable snapshot of one timetable cell.
///
/// Value-equality: two instances are equal iff their stunden lists, conflict
/// flag, and coupling-partner sets match.
class CellState {
  const CellState({
    this.stunden = const [],
    this.hasConflict = false,
    this.couplingPartnerCells = const {},
  });

  static const empty = CellState();

  /// The stunden occupying this cell (usually 0–2).
  final List<Stunde> stunden;

  /// True when any teacher in this cell is also booked in the same (day, slot)
  /// in another Klasse.
  final bool hasConflict;

  /// CellKeys of the coupling partners (other cells whose stunden share the
  /// same `couplingGroupId`).
  final Set<CellKey> couplingPartnerCells;

  bool get isEmpty => stunden.isEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CellState &&
          hasConflict == other.hasConflict &&
          listEquals(stunden, other.stunden) &&
          _setEquals(couplingPartnerCells, other.couplingPartnerCells);

  @override
  int get hashCode => Object.hash(
        Object.hashAll(stunden),
        hasConflict,
        Object.hashAllUnordered(couplingPartnerCells),
      );

  static bool _setEquals<T>(Set<T> a, Set<T> b) {
    if (a.length != b.length) return false;
    return a.containsAll(b);
  }
}
