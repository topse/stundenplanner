import 'dart:convert';

import 'package:dart_couch/dart_couch.dart';
import 'package:dart_couch_widgets/dart_couch_widgets.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watch_it/watch_it.dart';

final _log = Logger('Credentials');

class StundenplannerCredentialsManager extends CredentialsManagerBase {
  static const String storageKey = 'stundenplanner_credentials';

  @override
  LoginCredentials? getCredentials() {
    try {
      final raw = di<SharedPreferencesWithCache>().getString(storageKey);
      if (raw != null) {
        return LoginCredentials.fromJson(jsonDecode(raw));
      }
    } catch (e, st) {
      _log.warning('getCredentials: parse failed, treating as logged out', e, st);
    }
    return null;
  }

  @override
  void saveCredentials(LoginCredentials? credentials) {
    final prefs = di<SharedPreferencesWithCache>();
    if (credentials == null) {
      prefs.remove(storageKey);
    } else {
      prefs.setString(storageKey, jsonEncode(credentials.toJson()));
    }
  }
}
