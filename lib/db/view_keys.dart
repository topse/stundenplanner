import 'dart:convert';

/// JSON-encode a composite view key for use with `db.useView` / `db.query`,
/// which take `startkey` / `endkey` / `key` as JSON-encoded strings.
String encodeKey(Object? key) => jsonEncode(key);

/// End-key sentinel used as the "infinity" element in a composite key range.
/// In CouchDB, an empty object `{}` sorts after any other JSON value, so a
/// query with `endkey: [id, {}]` covers everything prefixed by `id`.
const Map<String, dynamic> keyHigh = <String, dynamic>{};

/// `stundenByKlasse` key range covering all Stunden for a given class.
({String startkey, String endkey}) stundenByKlasseRange(String klasseId) => (
      startkey: encodeKey([klasseId]),
      endkey: encodeKey([klasseId, keyHigh]),
    );

/// `stundenByTeacherSlot` single-key lookup.
String stundenByTeacherSlotKey(String teacherId, int day, int slot) =>
    encodeKey([teacherId, day, slot]);

/// `stundenByTeacherSlot` key range covering every booking for a given teacher
/// (any day, any slot). Used for referential-integrity checks before deletion.
({String startkey, String endkey}) stundenByTeacherRange(String teacherId) => (
      startkey: encodeKey([teacherId]),
      endkey: encodeKey([teacherId, keyHigh]),
    );
