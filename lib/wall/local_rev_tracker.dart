/// Distinguishes locally-originated revisions from remote ones for a TTL
/// window after the local write completes. The model uses this to suppress
/// self-blink (a local edit shouldn't make its own cell flash amber) and to
/// classify buffered change entries on lock release.
///
/// `(docId, rev)` is the natural primary key — Couch revs are unique per
/// doc, and the same rev never reappears for a different doc.
class LocalRevTracker {
  LocalRevTracker({
    required DateTime Function() clock,
    Duration ttl = const Duration(seconds: 5),
  }) : _clock = clock,
       _ttl = ttl;

  final DateTime Function() _clock;
  final Duration _ttl;
  final Map<(String, String), DateTime> _enrolledAt = {};

  /// Mark `(docId, rev)` as a locally-originated revision. Called by every
  /// write wrapper after the repository returns.
  void enroll(String docId, String rev) {
    _enrolledAt[(docId, rev)] = _clock();
  }

  /// True if `(docId, rev)` was enrolled within the TTL window. Expired
  /// entries are removed lazily on lookup.
  bool isLocal(String docId, String rev) {
    final enrolled = _enrolledAt[(docId, rev)];
    if (enrolled == null) return false;
    if (_clock().difference(enrolled) > _ttl) {
      _enrolledAt.remove((docId, rev));
      return false;
    }
    return true;
  }

  void clear() {
    _enrolledAt.clear();
  }
}
