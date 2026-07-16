import 'cell_key.dart';

/// Describes a collapsible vertical run of N consecutive slots for a single
/// klasse × day. Today [TimetableDataModel.runAt] only emits 2-slot runs
/// (odd + even), but every consumer of [CellRun] is written against [slots] /
/// [keys] so flipping the detection rule to allow longer runs needs no other
/// code changes.
///
/// Invariant: [slots] is non-empty, ascending, and contiguous. The run always
/// starts at an odd slot (1-based: 1, 3, 5, …) and every contained slot pair
/// is content-identical (same teacher set, Fach set, coupling group) per
/// [_signaturesMatch].
class CellRun {
  CellRun({
    required this.klasseId,
    required this.day,
    required this.slots,
  }) : assert(slots.isNotEmpty, 'CellRun.slots must not be empty');

  final String klasseId;
  final int day;

  /// All slots covered by the run, ordered ascending and contiguous.
  /// Length 1 is not a CellRun in practice (`runAt` returns null for it),
  /// but the type tolerates it so a future single-slot codepath can reuse
  /// the same primitives.
  final List<int> slots;

  /// Convenience: cell keys for every slot, same order as [slots].
  List<CellKey> get keys =>
      [for (final s in slots) CellKey(klasseId, day, s)];

  /// First slot of the run; always odd (1, 3, 5, …).
  int get fromSlot => slots.first;

  /// Last slot of the run. For today's 2-slot runs this equals
  /// [fromSlot]+1; a longer run would have a larger value.
  int get toSlot => slots.last;

  CellKey get fromKey => CellKey(klasseId, day, fromSlot);
  CellKey get toKey => CellKey(klasseId, day, toSlot);

  bool containsSlot(int slot) => slots.contains(slot);

  @override
  bool operator ==(Object other) {
    if (other is! CellRun) return false;
    if (klasseId != other.klasseId || day != other.day) return false;
    if (slots.length != other.slots.length) return false;
    for (var i = 0; i < slots.length; i++) {
      if (slots[i] != other.slots[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(klasseId, day, Object.hashAll(slots));

  @override
  String toString() => 'CellRun($klasseId, day=$day, slots=${slots.join('+')})';
}
