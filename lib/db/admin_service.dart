import 'dart:async';
import 'dart:convert';

import 'package:dart_couch/dart_couch.dart';
import 'package:logging/logging.dart';

import 'server_helpers.dart';

final _log = Logger('AdminService');

const String kSchuljahrPrefix = 'schuljahr_';

/// Slugify a user-entered Schuljahr label into a CouchDB-safe db name.
/// CouchDB names: lowercase, must start with letter, may contain
/// `a-z 0-9 _ $ ( ) + -`.
String schuljahrLabelToDbName(String label) {
  final lowered = label.trim().toLowerCase();
  final cleaned = lowered.replaceAll(RegExp(r'[^a-z0-9]+'), '_');
  final trimmed = cleaned.replaceAll(RegExp(r'^_+|_+$'), '');
  return '$kSchuljahrPrefix$trimmed';
}

/// Pretty label derived from a Schuljahr db name (strip prefix, '_' → '/').
String dbNameToSchuljahrLabel(String dbName) {
  if (!dbName.startsWith(kSchuljahrPrefix)) return dbName;
  return dbName.substring(kSchuljahrPrefix.length).replaceAll('_', '/');
}

/// Plain-data wrapper around the non-exported `UserResult` from dart_couch.
/// We only need name + rev + roles for the admin UI; carrying the raw
/// `UserResult` would force callers to depend on a library-private type.
class AdminUser {
  const AdminUser({
    required this.name,
    required this.rev,
    required this.roles,
  });
  final String name;
  final String rev;
  final List<String> roles;

  bool get isServerAdmin => roles.contains('_admin');
}

/// CouchDB `_security` shape we care about (members only — we never grant
/// per-db admin rights from the UI; that's server admins only).
class DbSecurity {
  const DbSecurity({required this.memberNames, required this.memberRoles});
  final List<String> memberNames;
  final List<String> memberRoles;

  Map<String, dynamic> toJson() => {
    'admins': const {'names': <String>[], 'roles': <String>[]},
    'members': {'names': memberNames, 'roles': memberRoles},
  };

  factory DbSecurity.fromJson(Map<String, dynamic> json) {
    final members = (json['members'] as Map<String, dynamic>?) ?? const {};
    return DbSecurity(
      memberNames: ((members['names'] as List?) ?? const [])
          .cast<String>()
          .toList(),
      memberRoles: ((members['roles'] as List?) ?? const [])
          .cast<String>()
          .toList(),
    );
  }
}

/// Thin admin layer over [HttpDartCouchServer]. Every call goes straight to
/// the HTTP API — there is no offline mode for admin operations, callers must
/// check connectivity first.
///
/// Accepts a [DartCouchServer] so callers don't have to care whether they
/// hold an `OfflineFirstServer` (whose `httpServer` field is unwrapped here)
/// or a direct `HttpDartCouchServer`. Resolution lives in [httpServerOf].
class AdminService {
  AdminService(DartCouchServer server) : _http = httpServerOf(server);

  final HttpDartCouchServer _http;

  /// True iff the current session has the `_admin` role.
  Future<bool> isServerAdmin() async {
    try {
      final s = await _http.session();
      return s.userCtx.roles.contains('_admin');
    } catch (e) {
      _log.warning('isServerAdmin failed: $e');
      return false;
    }
  }

  /// All Schuljahr-style db names the current user can read. Filters out
  /// system dbs, per-user dbs, and dbs that 401 on probe.
  Future<List<String>> listAccessibleSchuljahrDbs() async {
    final names = await _http.allDatabasesNames;
    final candidates = names.where(_isSchuljahrDb).toList();
    final accessible = <String>[];
    for (final name in candidates) {
      if (await _canReadDb(name)) accessible.add(name);
    }
    accessible.sort((a, b) => b.compareTo(a)); // reverse-alpha → newest on top
    return accessible;
  }

  /// All Schuljahr db names regardless of read access — admin view.
  Future<List<String>> listAllSchuljahrDbs() async {
    final names = await _http.allDatabasesNames;
    final result = names.where(_isSchuljahrDb).toList();
    result.sort((a, b) => b.compareTo(a));
    return result;
  }

  bool _isSchuljahrDb(String name) => name.startsWith(kSchuljahrPrefix);

  Future<bool> _canReadDb(String name) async {
    try {
      final res = await _http.httpGet(name);
      return res.statusCode == 200;
    } catch (e) {
      return false;
    }
  }

  /// Creates a new Schuljahr db. Runs migrations via `httpServer.db(name)`
  /// which the server applies on first access.
  Future<void> createSchuljahrDb(String dbName) async {
    if (!dbName.startsWith(kSchuljahrPrefix)) {
      throw ArgumentError('Schuljahr-DB-Name muss mit "$kSchuljahrPrefix" beginnen');
    }
    await _http.createDatabase(dbName);
    // Triggers migration so the new db is immediately usable.
    await _http.db(dbName);
  }

  Future<void> deleteSchuljahrDb(String dbName) async {
    await _http.deleteDatabase(dbName);
  }

  // ── _security ─────────────────────────────────────────────────────────────

  Future<DbSecurity> getSecurity(String dbName) async {
    final res = await _http.httpGet('$dbName/_security');
    if (res.statusCode != 200) {
      throw StateError('GET $dbName/_security: ${res.statusCode} ${res.body}');
    }
    final body = res.body.trim();
    if (body.isEmpty || body == '{}') {
      return const DbSecurity(memberNames: [], memberRoles: []);
    }
    return DbSecurity.fromJson(jsonDecode(body) as Map<String, dynamic>);
  }

  Future<void> setSecurity(String dbName, DbSecurity security) async {
    final res = await _http.httpPut(
      '$dbName/_security',
      body: jsonEncode(security.toJson()),
      headers: {'Content-Type': 'application/json'},
    );
    if (res.statusCode != 200) {
      throw StateError('PUT $dbName/_security: ${res.statusCode} ${res.body}');
    }
  }

  // ── Users ─────────────────────────────────────────────────────────────────

  Future<List<AdminUser>> listUsers() async {
    final raw = await _http.listUsers();
    final result = raw
        .map((u) => AdminUser(name: u.name, rev: u.rev, roles: u.roles))
        .toList();
    result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }

  Future<void> createUser(
    String username,
    String password, {
    List<String> roles = const [],
  }) async {
    await _http.createUser(username, password, roles: roles);
  }

  Future<void> deleteUser(String username) async {
    await _http.deleteUser(username);
  }

  // ── Password change ───────────────────────────────────────────────────────

  Future<void> changeUserPassword(String username, String newPassword) async {
    final user = await _http.getUser(username);
    if (user == null) {
      throw StateError('Benutzer "$username" existiert nicht.');
    }
    final userId = 'org.couchdb.user:$username';
    final body = <String, dynamic>{
      '_id': userId,
      '_rev': user.rev,
      'name': username,
      'type': 'user',
      'roles': user.roles,
      'password': newPassword,
    };
    final res = await _http.httpPut(
      '_users/$userId',
      body: jsonEncode(body),
      headers: {'Content-Type': 'application/json'},
    );
    if (res.statusCode != 201 && res.statusCode != 200) {
      throw StateError(
        'Passwort-Änderung fehlgeschlagen: ${res.statusCode} ${res.body}',
      );
    }
  }
}
