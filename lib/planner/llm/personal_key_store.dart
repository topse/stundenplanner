import 'package:shared_preferences/shared_preferences.dart';

/// Per-device storage for a *personal* LLM API key (CLAUDE.md §"Automatic plan generation"
/// §10.8). Kept off CouchDB on purpose: a personal cloud key must not replicate
/// to the whole school. Web-compatible (`shared_preferences` uses localStorage
/// on web).
///
/// An interface so tests inject an in-memory fake and never touch real
/// device storage.
abstract class PersonalLlmKeyStore {
  /// The stored key, or `null`/empty when none is set on this device.
  Future<String?> read();

  /// Persist [key]; a null/empty value clears the stored key.
  Future<void> write(String? key);
}

/// `shared_preferences`-backed [PersonalLlmKeyStore] used in the app.
class SharedPrefsLlmKeyStore implements PersonalLlmKeyStore {
  const SharedPrefsLlmKeyStore();

  static const _prefsKey = 'llm.personalApiKey';

  @override
  Future<String?> read() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_prefsKey);
    return (value == null || value.isEmpty) ? null : value;
  }

  @override
  Future<void> write(String? key) async {
    final prefs = await SharedPreferences.getInstance();
    if (key == null || key.isEmpty) {
      await prefs.remove(_prefsKey);
    } else {
      await prefs.setString(_prefsKey, key);
    }
  }
}
