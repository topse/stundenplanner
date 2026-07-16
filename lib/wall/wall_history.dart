import 'package:flutter/foundation.dart';

import '../models/models.dart';

/// One doc-level change made by a wall gesture: the [Stunde] before the write
/// and after it. `null` on either side encodes creation / deletion:
///
/// - `before == null` → the doc was **created** by the gesture.
/// - `after  == null` → the doc was **deleted** by the gesture.
/// - both set         → the doc was **modified**.
///
/// Undo drives the live doc back toward [before]; redo drives it toward
/// [after]. Because every wall mutation is ultimately a set of Stunde
/// upserts/deletes, this single delta type is a complete description of any
/// gesture's inverse — no per-operation command subclasses are needed (see
/// CLAUDE.md "doc-level journal" rationale).
@immutable
class StundeDelta {
  const StundeDelta({required this.id, this.before, this.after});

  final String id;
  final Stunde? before;
  final Stunde? after;
}

/// One user gesture = one entry on the undo stack. A gesture may touch several
/// docs (swap, replace, couple, coupled-move), so [deltas] holds one
/// [StundeDelta] per affected id, in first-touch order.
@immutable
class WallHistoryEntry {
  const WallHistoryEntry(this.label, this.deltas);

  final String label;
  final List<StundeDelta> deltas;
}

/// Mutable accumulator for the gesture currently being recorded. Collapses
/// repeated writes to the same id within one gesture into a single delta
/// (first-seen `before`, last-seen `after`).
class _OpenTransaction {
  _OpenTransaction(this.label);

  final String label;
  final Map<String, StundeDelta> _byId = {};

  void record(String id, Stunde? before, Stunde? after) {
    final existing = _byId[id];
    _byId[id] = StundeDelta(
      id: id,
      // Keep the original pre-gesture state once we've seen this id.
      before: existing != null ? existing.before : before,
      after: after,
    );
  }

  bool get isEmpty => _byId.isEmpty;

  WallHistoryEntry toEntry() =>
      WallHistoryEntry(label, _byId.values.toList(growable: false));
}

/// Undo/redo journal for wall Stunde edits.
///
/// Recording model:
/// - A **transaction** ([begin]/[end], reentrant via depth counting) brackets
///   one user gesture. The model opens one inside every public write wrapper
///   and inside [withSuppressedSanityChecks], so compound gestures (which all
///   funnel through `withSuppressedSanityChecks`) commit as a single entry.
/// - [record] accumulates the per-doc before/after images into the open
///   transaction. It is a no-op when no transaction is open — which is exactly
///   what happens during undo/redo replay and boot-time healing, so those
///   never pollute the history.
/// - [suspend]/[resume] hard-disable recording around init, fail-safe reload
///   and replay.
///
/// Collision with external edits: [noteRemoteChange] clears **both** stacks
/// when a replicated change touches any id referenced by the history. Undoing
/// across someone else's concurrent edit has no well-defined meaning, so the
/// honest, predictable thing is to drop the now-ambiguous history (see
/// THEMENSPEICHER strategy note).
class WallHistory {
  WallHistory({this.maxEntries = 50});

  /// Hard cap on retained gestures per stack — bounds memory on a wall left
  /// open all day. Oldest entries fall off the bottom of the undo stack.
  final int maxEntries;

  final List<WallHistoryEntry> _undo = [];
  final List<WallHistoryEntry> _redo = [];

  /// Ids referenced anywhere in either stack — the fast path for
  /// [noteRemoteChange]. Rebuilt on every stack mutation.
  final Set<String> _referencedIds = {};

  final ValueNotifier<bool> _canUndo = ValueNotifier(false);
  final ValueNotifier<bool> _canRedo = ValueNotifier(false);

  ValueListenable<bool> get canUndo => _canUndo;
  ValueListenable<bool> get canRedo => _canRedo;

  _OpenTransaction? _open;
  int _depth = 0;

  /// Recording is disabled while this is > 0. A counter (not a bool) so the
  /// nested case — replay → fail-safe reload → boot heal — each suspend/resume
  /// pair balances without an inner `resume` prematurely re-enabling the outer.
  int _suspend = 0;
  bool get _suspended => _suspend > 0;

  // ── Recording ──────────────────────────────────────────────────────────

  void suspend() => _suspend++;
  void resume() {
    if (_suspend > 0) _suspend--;
  }

  /// Open (or re-enter) the transaction for the current gesture. No-op while
  /// suspended so replay/heal writes are never recorded.
  void begin(String label) {
    if (_suspended) return;
    _depth++;
    _open ??= _OpenTransaction(label);
  }

  void record(String id, Stunde? before, Stunde? after) {
    _open?.record(id, before, after);
  }

  /// Discard the in-progress transaction without committing it. Used when an
  /// optimistic write fails and triggers a fail-safe reload — the gesture's
  /// recorded deltas describe state that no longer exists, so a pending [end]
  /// must not turn them into an undo entry. [end] still balances the depth.
  void abortOpen() => _open = null;

  /// Close the current transaction. On the outermost close, commits a single
  /// [WallHistoryEntry] (when anything was recorded) and clears the redo
  /// stack — a fresh edit forks the timeline.
  void end() {
    if (_suspended || _depth == 0) return;
    _depth--;
    if (_depth > 0) return;
    final txn = _open;
    _open = null;
    if (txn == null || txn.isEmpty) return;
    _undo.add(txn.toEntry());
    if (_undo.length > maxEntries) _undo.removeAt(0);
    _redo.clear();
    _refresh();
  }

  // ── Replay support ─────────────────────────────────────────────────────

  WallHistoryEntry? popUndo() {
    if (_undo.isEmpty) return null;
    final e = _undo.removeLast();
    _refresh();
    return e;
  }

  WallHistoryEntry? popRedo() {
    if (_redo.isEmpty) return null;
    final e = _redo.removeLast();
    _refresh();
    return e;
  }

  void pushUndo(WallHistoryEntry e) {
    _undo.add(e);
    _refresh();
  }

  void pushRedo(WallHistoryEntry e) {
    _redo.add(e);
    _refresh();
  }

  // ── Invalidation ─────────────────────────────────────────────────────────

  /// Drop the entire history when a remote change touches a doc we have
  /// queued for undo/redo. Cheap id-set membership check; called per remote
  /// Stunde change.
  void noteRemoteChange(String id) {
    if (_referencedIds.contains(id)) clear();
  }

  void clear() {
    if (_undo.isEmpty && _redo.isEmpty) return;
    _undo.clear();
    _redo.clear();
    _refresh();
  }

  void _refresh() {
    _referencedIds
      ..clear()
      ..addAll([
        for (final e in _undo) ...e.deltas.map((d) => d.id),
        for (final e in _redo) ...e.deltas.map((d) => d.id),
      ]);
    _canUndo.value = _undo.isNotEmpty;
    _canRedo.value = _redo.isNotEmpty;
  }

  void dispose() {
    _canUndo.dispose();
    _canRedo.dispose();
  }
}
