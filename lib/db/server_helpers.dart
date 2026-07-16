import 'package:dart_couch/dart_couch.dart';

/// Returns the underlying [HttpDartCouchServer] for any supported server type.
/// `OfflineFirstServer` wraps one in its `httpServer` field; a direct
/// `HttpDartCouchServer` is its own. Used by admin / HTTP-only call sites that
/// don't care about offline-first behavior — they just need raw HTTP access.
HttpDartCouchServer httpServerOf(DartCouchServer s) =>
    s is OfflineFirstServer ? s.httpServer : s as HttpDartCouchServer;

/// Current logged-in username regardless of server implementation.
String? usernameOf(DartCouchServer s) {
  if (s is OfflineFirstServer) return s.username;
  if (s is HttpDartCouchServer) return s.username;
  return null;
}

/// Logout for either server type.
Future<void> logoutServer(DartCouchServer s) async {
  if (s is OfflineFirstServer) {
    await s.logout();
  } else if (s is HttpDartCouchServer) {
    await s.logout();
  }
}
