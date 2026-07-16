import 'package:dart_couch/dart_couch.dart';

import 'overwrite_event.dart';
import 'remote_change.dart';

/// Tracks per-stunde locks held by an in-flight local edit (drag, dialog,
/// etc.) and buffers any change-feed entries that arrive while a doc is
/// locked. On [unlock], buffered entries are replayed via [onReplayEntry];
/// remote-origin entries also fire [onOverwrite] so the wall can surface a
/// SnackBar.
///
/// Lock semantics intentionally separated from the rest of the data model
/// so the bookkeeping can be reasoned about and tested in isolation.
class LockManager {
  LockManager({
    required this.onOverwrite,
    required this.onReplayEntry,
    required this.isLocalRev,
    required this.latestRev,
  });

  /// Notified when a buffered remote-origin change is replayed for a doc
  /// whose local edit is releasing — used to surface "your edit was
  /// overwritten" to the user.
  final void Function(OverwriteEvent event) onOverwrite;

  /// Replays a buffered [ChangeEntry] back into the model's normal change
  /// pipeline once the lock releases.
  final void Function(ChangeEntry entry) onReplayEntry;

  /// Returns true if `(docId, rev)` was enrolled by a local write within the
  /// origin-tracker's TTL window.
  final bool Function(String docId, String rev) isLocalRev;

  /// Extracts the latest rev from a [ChangeEntry] (matches the model's
  /// internal rev resolution rule).
  final String Function(ChangeEntry entry) latestRev;

  final Set<String> _lockedIds = {};
  final Map<String, List<ChangeEntry>> _buffers = {};

  void lock(String stundeId) {
    _lockedIds.add(stundeId);
  }

  bool isLocked(String stundeId) => _lockedIds.contains(stundeId);

  /// Buffer a change-feed entry for a currently locked doc. Caller is
  /// expected to have already checked [isLocked].
  void buffer(String stundeId, ChangeEntry entry) {
    _buffers.putIfAbsent(stundeId, () => []).add(entry);
  }

  /// Release the lock on [stundeId]. Any buffered entries are replayed in
  /// arrival order; remote-origin entries also fire [onOverwrite].
  void unlock(String stundeId) {
    _lockedIds.remove(stundeId);
    final buffered = _buffers.remove(stundeId);
    if (buffered == null || buffered.isEmpty) return;
    for (final entry in buffered) {
      final rev = latestRev(entry);
      if (!isLocalRev(entry.id, rev)) {
        onOverwrite(
          OverwriteEvent(
            stundeId: entry.id,
            kind: entry.deleted ? ChangeKind.deleted : ChangeKind.upserted,
          ),
        );
      }
      onReplayEntry(entry);
    }
  }

  void clear() {
    _lockedIds.clear();
    _buffers.clear();
  }
}
