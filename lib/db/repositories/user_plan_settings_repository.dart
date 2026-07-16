import 'dart:convert';

import 'package:dart_couch/dart_couch.dart';

import '../../models/models.dart';

/// Per-user persistence for the automatic "Plan generieren" dialog state
/// ([UserPlanSettings]). One doc per user, addressed by a deterministic id
/// ([docIdFor]) so a plain `get` resolves it — no view is needed because only
/// the owning user writes the doc and it is read once when the dialog opens.
///
/// Mirrors [UserWallLayoutRepository] minus the view fallback: that repo needs
/// the view to survive id-encoding mismatches across clients editing the same
/// layout, whereas these settings are single-writer and id-stable.
class UserPlanSettingsRepository {
  UserPlanSettingsRepository(this._db);

  final DartCouchDb _db;

  /// Deterministic doc id for [username]. Base64-url encoded so unusual
  /// characters in usernames (`.`, `/`, …) don't end up in the id.
  static String docIdFor(String username) {
    final slug = base64Url.encode(utf8.encode(username)).replaceAll('=', '');
    return 'userPlanSettings-$slug';
  }

  /// Load the settings doc for [username], or `null` if none exists yet.
  Future<UserPlanSettings?> load(String username) async {
    final doc = await _db.get(docIdFor(username));
    return doc is UserPlanSettings ? doc : null;
  }

  /// Persist [settings]. Assigns the deterministic id when the doc is new.
  /// Returns the canonical doc with its new revision.
  Future<UserPlanSettings> save(UserPlanSettings settings) async {
    final toWrite = settings.id == null
        ? settings.copyWith(id: docIdFor(settings.username))
        : settings;
    return (await _db.put(toWrite)) as UserPlanSettings;
  }
}
