import 'dart:convert';

import 'package:dart_couch/dart_couch.dart';

import '../../models/models.dart';

/// Per-user wall layout persistence. One doc per user (id pattern
/// `userWallLayout-<sanitized-username>`), looked up by exact-match on the
/// `userWallLayoutByUsername` view (migration v5). The doc replicates with
/// the schuljahr db so a planner gets the same column order on every
/// device.
///
/// Stale anchor refs (renamed/deleted Klasse/Lehrer/Raum) are non-fatal:
/// `decodeOrder` simply drops anything that no longer resolves; sanity
/// checks ignore these refs entirely (`UserWallLayout` is layout state,
/// not authoritative data).
class UserWallLayoutRepository {
  UserWallLayoutRepository(this._db);

  final DartCouchDb _db;

  /// Deterministic doc id for [username]. The user name is base64-url
  /// encoded so unusual characters (`.`, `/`, etc. — CouchDB allows them
  /// in usernames) don't end up in the doc id.
  static String docIdFor(String username) {
    final slug = base64Url.encode(utf8.encode(username)).replaceAll('=', '');
    return 'userWallLayout-$slug';
  }

  /// Load the layout doc for [username], or `null` if none exists yet.
  /// Falls back to a view lookup when the deterministic id misses — this
  /// covers layouts created by other clients with a different encoding.
  Future<UserWallLayout?> load(String username) async {
    final byId = await _db.get(docIdFor(username));
    if (byId is UserWallLayout) return byId;
    final result = await _db.query(
      'stundenplanner/userWallLayoutByUsername',
      key: jsonEncode(username),
      includeDocs: true,
    );
    if (result == null) return null;
    for (final row in result.rows) {
      if (row.doc is UserWallLayout) return row.doc as UserWallLayout;
    }
    return null;
  }

  /// Persist [layout]. If the doc is new (`id == null`) the deterministic
  /// id is assigned. Returns the canonical doc with its new revision.
  Future<UserWallLayout> save(UserWallLayout layout) async {
    final toWrite = layout.id == null
        ? layout.copyWith(id: docIdFor(layout.username))
        : layout;
    return (await _db.put(toWrite)) as UserWallLayout;
  }

  /// Reactive stream of the layout for [username]; emits `null` until the
  /// user creates a layout doc, then the current value on every change.
  /// Built on the `userWallLayoutByUsername` view (keyed lookup) so the
  /// stream survives id-encoding mismatches.
  Stream<UserWallLayout?> watch(String username) => _db
      .useView(
        'stundenplanner/userWallLayoutByUsername',
        key: jsonEncode(username),
        includeDocs: true,
      )
      .map((result) {
        if (result == null) return null;
        for (final row in result.rows) {
          if (row.doc is UserWallLayout) return row.doc as UserWallLayout;
        }
        return null;
      });
}
