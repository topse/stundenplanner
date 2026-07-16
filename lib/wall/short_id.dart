/// Truncates a doc id to at most 8 characters for diagnostic logging.
///
/// Production ids are CouchDB-generated UUIDs, but ids from demo datasets,
/// imports, or test fixtures can be arbitrarily short — a bare
/// `id.substring(0, 8)` throws a [RangeError] on those, crashing the wall's
/// drag/drop hot paths from inside a log line. Always route log-side id
/// truncation through this helper. `null` renders as `'null'`, matching the
/// former `id?.substring(...)` interpolation.
String shortId(String? id) =>
    id == null ? 'null' : (id.length <= 8 ? id : id.substring(0, 8));
