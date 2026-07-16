/// In-memory integrity error raised when the model's derived indices
/// diverge from `_stundenById`, the model's authoritative in-memory map.
///
/// This is *different* from [SanityViolation] (in `db/sanity_checks.dart`),
/// which checks DB-level invariants on the on-disk doc set. An
/// [IntegrityViolation] indicates that the in-memory bookkeeping inside
/// [TimetableDataModel] has drifted — almost always a bug in
/// `_indexStunde` / `_deindexStunde` or one of the recompute paths.
///
/// The model catches a violation, logs it loudly, and triggers
/// `_failSafeReload` which rebuilds every index from the DB. The
/// exception itself is re-thrown into the change-feed handler's
/// `try`/`catch` so a debugger / crash reporter sees the original
/// stack — the resync alone would hide the bug.
class IntegrityViolation extends Error {
  IntegrityViolation(this.kind, this.message);

  /// Short tag identifying *which* invariant fired. Keep these stable;
  /// they're how we'll grep logs to spot recurring drifts.
  final String kind;

  /// Free-form description of the offending state — include enough
  /// detail (ids, counts, expected vs. actual) to turn a stack trace
  /// into a fix without a repro.
  final String message;

  @override
  String toString() => 'IntegrityViolation[$kind]: $message';
}
