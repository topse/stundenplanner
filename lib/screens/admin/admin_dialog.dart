import 'dart:convert';

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:watch_it/watch_it.dart';

import '../../db/admin_service.dart';
import '../../db/backup_file_io.dart';
import '../../db/backup_restore_service.dart';
import '../../db/server_helpers.dart';
import '../../db/stundenplanner_migration.dart';
import '../backup_restore_screen.dart';
import '../password_change_dialog.dart';

final _log = Logger('AdminDialog');

/// Administration screen — only accessible to server admins. Phase 1
/// contains the **Schuljahre** tab; user management lands in Phase 2.
class AdminDialog extends StatefulWidget {
  const AdminDialog({super.key});

  @override
  State<AdminDialog> createState() => _AdminDialogState();
}

class _Progress {
  const _Progress({
    required this.title,
    required this.message,
    required this.done,
    required this.total,
    this.error,
  });
  final String title;
  final String message;
  final int done;
  final int total;
  final String? error;

  _Progress copyWith({String? message, int? done, int? total, String? error}) =>
      _Progress(
        title: title,
        message: message ?? this.message,
        done: done ?? this.done,
        total: total ?? this.total,
        error: error,
      );
}

class _AdminDialogState extends State<AdminDialog>
    with SingleTickerProviderStateMixin {
  late final AdminService _admin = AdminService(di<DartCouchServer>());
  late final TabController _tab = TabController(length: 2, vsync: this);
  Future<List<String>>? _schuljahreFuture;
  Future<List<AdminUser>>? _usersFuture;
  _Progress? _progress;

  // The server's `_all_dbs` is eventually consistent (read-your-writes lag),
  // so a `listAllSchuljahrDbs()` fired right after a create/delete often still
  // reflects the pre-write state. These sets force the just-created names in
  // (and the just-deleted ones out) until the server catches up; each load
  // reconciles them against the fetched list and drops entries the server now
  // agrees with, so they can't go permanently stale.
  final Set<String> _optimisticAdds = {};
  final Set<String> _optimisticRemoves = {};

  @override
  void initState() {
    super.initState();
    _reload();
    _tab.addListener(() {
      // Re-render the FAB when switching tabs.
      if (!_tab.indexIsChanging) setState(() {});
    });
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  void _reload() {
    setState(() {
      _schuljahreFuture = _loadSchuljahre();
      _usersFuture = _admin.listUsers();
    });
  }

  /// Fetch the server's Schuljahr db list, then reconcile it with the
  /// optimistic add/remove sets so a just-created (or just-deleted) db shows
  /// the right state immediately despite `_all_dbs` lag. Once the server's
  /// answer matches an optimistic entry, that entry is dropped.
  Future<List<String>> _loadSchuljahre() async {
    final fetched = (await _admin.listAllSchuljahrDbs()).toSet();
    _optimisticAdds.removeWhere(fetched.contains);
    _optimisticRemoves.removeWhere((name) => !fetched.contains(name));
    final merged = {...fetched, ..._optimisticAdds}
      ..removeAll(_optimisticRemoves);
    return merged.toList()..sort((a, b) => b.compareTo(a));
  }

  bool _isOnline() {
    final cs = httpServerOf(di<DartCouchServer>()).connectionState.value;
    return cs == DartCouchConnectionState.connected;
  }

  Future<void> _ensureOnlineOrPop() async {
    if (_isOnline()) return;
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Offline'),
        content: const Text(
          'Die Administration benötigt eine Online-Verbindung zum Server.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final showFab = _progress == null;
    final onUsersTab = _tab.index == 1;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Administration'),
        bottom: _progress != null
            ? null
            : TabBar(
                controller: _tab,
                tabs: const [
                  Tab(icon: Icon(Icons.school), text: 'Schuljahre'),
                  Tab(icon: Icon(Icons.people), text: 'Benutzer'),
                ],
              ),
        actions: [
          IconButton(
            tooltip: 'Aktualisieren',
            icon: const Icon(Icons.refresh),
            onPressed: _reload,
          ),
        ],
      ),
      body: _progress != null
          ? BackupRestoreScreen(
              title: _progress!.title,
              message: _progress!.message,
              done: _progress!.done,
              total: _progress!.total,
              error: _progress!.error,
            )
          : TabBarView(
              controller: _tab,
              children: [
                _SchuljahreTab(
                  future: _schuljahreFuture!,
                  onCreate: _createSchuljahr,
                  onDelete: _deleteSchuljahr,
                  onBackup: _backupSchuljahr,
                  onRestore: _restoreSchuljahr,
                  onDuplicate: _duplicateSchuljahr,
                  onRights: _editUserRights,
                ),
                _UsersTab(
                  future: _usersFuture!,
                  onCreate: _createUser,
                  onDelete: _deleteUser,
                  onChangePassword: _changePassword,
                ),
              ],
            ),
      floatingActionButton: !showFab
          ? null
          : FloatingActionButton.extended(
              onPressed: onUsersTab ? _createUser : _createSchuljahr,
              icon: const Icon(Icons.add),
              label: Text(onUsersTab ? 'Neuer Benutzer' : 'Neues Schuljahr'),
            ),
    );
  }

  // ── Create ────────────────────────────────────────────────────────────────

  Future<void> _createSchuljahr() async {
    await _ensureOnlineOrPop();
    if (!mounted) return;
    final label = await _askForLabel(
      title: 'Neues Schuljahr',
      hint: 'z. B. 2025/2026',
    );
    if (label == null || label.isEmpty) return;
    final dbName = schuljahrLabelToDbName(label);
    try {
      await _admin.createSchuljahrDb(dbName);
      _optimisticRemoves.remove(dbName);
      _optimisticAdds.add(dbName);
      _snack('Schuljahr "$label" erstellt.');
      _reload();
    } catch (e) {
      _log.severe('createSchuljahr failed', e);
      _snack('Fehler beim Erstellen: $e');
    }
  }

  // ── Delete ────────────────────────────────────────────────────────────────

  Future<void> _deleteSchuljahr(String dbName) async {
    final ok = await _confirm(
      title: 'Schuljahr löschen?',
      content:
          'Die Datenbank "${dbNameToSchuljahrLabel(dbName)}" wird unwiderruflich gelöscht.',
      confirmLabel: 'Löschen',
      destructive: true,
    );
    if (!ok) return;
    try {
      await _admin.deleteSchuljahrDb(dbName);
      _optimisticAdds.remove(dbName);
      _optimisticRemoves.add(dbName);
      _snack('Schuljahr gelöscht.');
      _reload();
    } catch (e) {
      _log.severe('deleteSchuljahr failed', e);
      _snack('Fehler: $e');
    }
  }

  // ── Backup ────────────────────────────────────────────────────────────────

  Future<void> _backupSchuljahr(String dbName) async {
    final http = httpServerOf(di<DartCouchServer>());
    final remote = await http.db(dbName);
    if (remote == null) {
      _snack('Datenbank nicht erreichbar.');
      return;
    }
    final ts =
        DateTime.now().toIso8601String().replaceAll(':', '-').substring(0, 19);
    final filename = '${dbName}_backup_$ts.json';

    setState(() {
      _progress = const _Progress(
        title: 'Sicherung wird erstellt',
        message: 'Dokumente werden gelesen…',
        done: 0,
        total: 0,
      );
    });

    try {
      final backup = await BackupRestoreService.createBackup(
        remote,
        onProgress: (done, total) {
          if (!mounted) return;
          setState(() {
            _progress = _progress!.copyWith(done: done, total: total);
          });
        },
      );
      final json = const JsonEncoder.withIndent('  ').convert(backup.toJson());
      await saveBackupFile(json, filename);
      if (mounted) setState(() => _progress = null);
      _snack('Sicherung gespeichert.');
    } catch (e) {
      _log.severe('backup failed', e);
      await _showProgressError(e);
    }
  }

  // ── Restore (overwrites target) ───────────────────────────────────────────

  Future<void> _restoreSchuljahr(String dbName) async {
    final ok = await _confirm(
      title: 'Wiederherstellen?',
      content:
          'Der aktuelle Inhalt von "${dbNameToSchuljahrLabel(dbName)}" wird vollständig durch die Sicherung ersetzt. Diese Aktion kann nicht rückgängig gemacht werden.',
      confirmLabel: 'Wiederherstellen',
      destructive: true,
    );
    if (!ok) return;
    final jsonContent = await pickAndReadBackupFile();
    if (jsonContent == null) return;
    BackupData backup;
    try {
      backup =
          BackupData.fromJson(jsonDecode(jsonContent) as Map<String, dynamic>);
    } catch (e) {
      _snack('Ungültige Sicherungsdatei: $e');
      return;
    }
    await _restoreInto(dbName, backup, title: 'Wiederherstellung läuft');
  }

  // ── Duplicate (backup source → create target → restore into target) ───────

  Future<void> _duplicateSchuljahr(String sourceDbName) async {
    final label = await _askForLabel(
      title: 'Schuljahr duplizieren',
      hint: 'Neuer Name (z. B. 2026/2027)',
    );
    if (label == null || label.isEmpty) return;
    final targetDbName = schuljahrLabelToDbName(label);
    if (targetDbName == sourceDbName) {
      _snack('Quell- und Zielname sind identisch.');
      return;
    }

    final http = httpServerOf(di<DartCouchServer>());
    final source = await http.db(sourceDbName);
    if (source == null) {
      _snack('Quell-Datenbank nicht erreichbar.');
      return;
    }

    setState(() {
      _progress = const _Progress(
        title: 'Schuljahr wird dupliziert',
        message: 'Quelldaten werden gelesen…',
        done: 0,
        total: 0,
      );
    });

    BackupData backup;
    try {
      backup = await BackupRestoreService.createBackup(
        source,
        onProgress: (done, total) {
          if (!mounted) return;
          setState(() {
            _progress = _progress!.copyWith(done: done, total: total);
          });
        },
      );
    } catch (e) {
      _log.severe('duplicate: backup phase failed', e);
      await _showProgressError(e);
      return;
    }

    try {
      await _admin.createSchuljahrDb(targetDbName);
    } catch (e) {
      _log.severe('duplicate: createDb failed', e);
      await _showProgressError(e);
      return;
    }

    await _restoreInto(
      targetDbName,
      backup,
      title: 'Schuljahr wird dupliziert',
      keepProgress: true,
    );
    _optimisticRemoves.remove(targetDbName);
    _optimisticAdds.add(targetDbName);
    _reload();
  }

  // ── Shared restore writer ─────────────────────────────────────────────────

  Future<void> _restoreInto(
    String dbName,
    BackupData backup, {
    required String title,
    bool keepProgress = false,
  }) async {
    if (!keepProgress) {
      setState(() {
        _progress = _Progress(
          title: title,
          message: 'Dokumente werden geschrieben…',
          done: 0,
          total: 0,
        );
      });
    } else {
      setState(() {
        _progress = _progress!.copyWith(
          message: 'Dokumente werden geschrieben…',
          done: 0,
          total: 0,
        );
      });
    }

    try {
      final http = httpServerOf(di<DartCouchServer>());
      final remote = await http.db(dbName);
      if (remote == null) {
        throw StateError('HTTP-Datenbank "$dbName" nicht erreichbar.');
      }
      await BackupRestoreService.restoreBackup(
        remote,
        backup,
        onProgress: (done, total) {
          if (!mounted) return;
          setState(() {
            _progress = _progress!.copyWith(done: done, total: total);
          });
        },
      );
      final migration = StundenplannerMigration();
      final status = await migration.checkMigrationState(remote);
      if (status == MigrationStatus.tooOld) {
        if (!mounted) return;
        setState(() {
          _progress =
              _progress!.copyWith(message: 'Migration wird ausgeführt…', done: 0, total: 0);
        });
        await migration.migrate(remote);
      }
      if (mounted) setState(() => _progress = null);
      _snack('Wiederherstellung abgeschlossen.');
      _reload();
    } catch (e) {
      _log.severe('restore failed', e);
      await _showProgressError(e);
    }
  }

  Future<void> _showProgressError(Object e) async {
    if (!mounted) return;
    setState(() {
      _progress = _progress!.copyWith(error: 'Fehler: $e');
    });
    await Future.delayed(const Duration(seconds: 4));
    if (mounted) setState(() => _progress = null);
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<bool> _confirm({
    required String title,
    required String content,
    required String confirmLabel,
    bool destructive = false,
  }) async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(ctx).colorScheme.error,
                    foregroundColor: Theme.of(ctx).colorScheme.onError,
                  )
                : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return res == true;
  }

  Future<String?> _askForLabel({
    required String title,
    required String hint,
  }) {
    return showDialog<String>(
      context: context,
      builder: (ctx) => _LabelInputDialog(title: title, hint: hint),
    );
  }

  // ── Users ─────────────────────────────────────────────────────────────────

  Future<void> _createUser() async {
    await _ensureOnlineOrPop();
    if (!mounted) return;
    final result = await showDialog<({String name, String password})>(
      context: context,
      builder: (_) => const _CreateUserDialog(),
    );
    if (result == null) return;
    try {
      await _admin.createUser(result.name, result.password);
      _snack('Benutzer "${result.name}" erstellt.');
      _reload();
    } catch (e) {
      _log.severe('createUser failed', e);
      _snack('Fehler: $e');
    }
  }

  Future<void> _deleteUser(AdminUser user) async {
    final ok = await _confirm(
      title: 'Benutzer löschen?',
      content:
          'Der Benutzer "${user.name}" wird unwiderruflich gelöscht. Bestehende Schuljahr-Berechtigungen werden NICHT automatisch entfernt.',
      confirmLabel: 'Löschen',
      destructive: true,
    );
    if (!ok) return;
    try {
      await _admin.deleteUser(user.name);
      _snack('Benutzer gelöscht.');
      _reload();
    } catch (e) {
      _log.severe('deleteUser failed', e);
      _snack('Fehler: $e');
    }
  }

  Future<void> _changePassword(AdminUser user) async {
    await _ensureOnlineOrPop();
    if (!mounted) return;
    final password = await showDialog<String>(
      context: context,
      builder: (_) => PasswordChangeDialog(title: 'Passwort: ${user.name}'),
    );
    if (password == null || password.isEmpty) return;
    try {
      await _admin.changeUserPassword(user.name, password);
      _snack('Passwort für "${user.name}" geändert.');
    } catch (e) {
      _log.severe('changePassword failed', e);
      _snack('Fehler: $e');
    }
  }

  // ── User rights for a Schuljahr ───────────────────────────────────────────

  Future<void> _editUserRights(String dbName) async {
    await _ensureOnlineOrPop();
    if (!mounted) return;
    try {
      final users = await _admin.listUsers();
      final security = await _admin.getSecurity(dbName);
      if (!mounted) return;
      final updated = await showDialog<DbSecurity>(
        context: context,
        builder: (_) => _UserRightsDialog(
          dbName: dbName,
          allUsers: users,
          initial: security,
        ),
      );
      if (updated == null) return;
      await _admin.setSecurity(dbName, updated);
      _snack('Berechtigungen aktualisiert.');
    } catch (e) {
      _log.severe('editUserRights failed', e);
      _snack('Fehler: $e');
    }
  }
}

/// Dialog body that owns its [TextEditingController]. Keeping the controller
/// inside a [StatefulWidget] guarantees it lives until the dialog's exit
/// animation has finished — disposing it from the caller's `finally` block
/// races the animated rebuilds and crashes with "used after being disposed".
class _LabelInputDialog extends StatefulWidget {
  const _LabelInputDialog({required this.title, required this.hint});
  final String title;
  final String hint;

  @override
  State<_LabelInputDialog> createState() => _LabelInputDialogState();
}

class _LabelInputDialogState extends State<_LabelInputDialog> {
  final TextEditingController _ctrl = TextEditingController();
  String _preview = '';

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _ctrl.text.trim());

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _ctrl,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Bezeichnung',
              hintText: widget.hint,
            ),
            inputFormatters: [LengthLimitingTextInputFormatter(64)],
            onChanged: (v) => setState(() {
              _preview = schuljahrLabelToDbName(v);
            }),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 8),
          Text(
            'Datenbank: $_preview',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Abbrechen'),
        ),
        FilledButton(onPressed: _submit, child: const Text('OK')),
      ],
    );
  }
}

// ─── Schuljahre tab ──────────────────────────────────────────────────────────

class _SchuljahreTab extends StatelessWidget {
  const _SchuljahreTab({
    required this.future,
    required this.onCreate,
    required this.onDelete,
    required this.onBackup,
    required this.onRestore,
    required this.onDuplicate,
    required this.onRights,
  });

  final Future<List<String>> future;
  final VoidCallback onCreate;
  final ValueChanged<String> onDelete;
  final ValueChanged<String> onBackup;
  final ValueChanged<String> onRestore;
  final ValueChanged<String> onDuplicate;
  final ValueChanged<String> onRights;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<String>>(
      future: future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return Center(child: Text('Fehler: ${snap.error}'));
        }
        final dbs = snap.data!;
        if (dbs.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.school_outlined, size: 64),
                  const SizedBox(height: 12),
                  const Text('Noch keine Schuljahre angelegt.'),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: onCreate,
                    icon: const Icon(Icons.add),
                    label: const Text('Neues Schuljahr'),
                  ),
                ],
              ),
            ),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
          itemCount: dbs.length,
          separatorBuilder: (_, _) => const SizedBox(height: 4),
          itemBuilder: (context, i) {
            final dbName = dbs[i];
            return Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: const Icon(Icons.school),
                title: Text(dbNameToSchuljahrLabel(dbName)),
                subtitle: Text(
                  dbName,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                trailing: Wrap(
                  spacing: 4,
                  children: [
                    IconButton(
                      tooltip: 'Benutzerrechte',
                      icon: const Icon(Icons.people_alt_outlined),
                      onPressed: () => onRights(dbName),
                    ),
                    IconButton(
                      tooltip: 'Sicherung erstellen',
                      icon: const Icon(Icons.backup_outlined),
                      onPressed: () => onBackup(dbName),
                    ),
                    IconButton(
                      tooltip: 'Sicherung einspielen',
                      icon: const Icon(Icons.restore_outlined),
                      onPressed: () => onRestore(dbName),
                    ),
                    IconButton(
                      tooltip: 'Duplizieren',
                      icon: const Icon(Icons.copy_outlined),
                      onPressed: () => onDuplicate(dbName),
                    ),
                    IconButton(
                      tooltip: 'Löschen',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => onDelete(dbName),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

// ─── Users tab ───────────────────────────────────────────────────────────────

class _UsersTab extends StatelessWidget {
  const _UsersTab({
    required this.future,
    required this.onCreate,
    required this.onDelete,
    required this.onChangePassword,
  });

  final Future<List<AdminUser>> future;
  final VoidCallback onCreate;
  final ValueChanged<AdminUser> onDelete;
  final ValueChanged<AdminUser> onChangePassword;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<AdminUser>>(
      future: future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return Center(child: Text('Fehler: ${snap.error}'));
        }
        final users = snap.data!;
        if (users.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.people_outline, size: 64),
                  const SizedBox(height: 12),
                  const Text('Noch keine Benutzer angelegt.'),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: onCreate,
                    icon: const Icon(Icons.add),
                    label: const Text('Neuer Benutzer'),
                  ),
                ],
              ),
            ),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
          itemCount: users.length,
          separatorBuilder: (_, _) => const SizedBox(height: 4),
          itemBuilder: (context, i) {
            final user = users[i];
            return Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: Icon(
                  user.isServerAdmin ? Icons.admin_panel_settings : Icons.person,
                ),
                title: Text(user.name),
                subtitle: user.isServerAdmin
                    ? const Text('Server-Administrator')
                    : (user.roles.isEmpty
                        ? null
                        : Text(user.roles.join(', '))),
                trailing: Wrap(
                  spacing: 4,
                  children: [
                    IconButton(
                      tooltip: 'Passwort ändern',
                      icon: const Icon(Icons.key_outlined),
                      onPressed: () => onChangePassword(user),
                    ),
                    IconButton(
                      tooltip: 'Löschen',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => onDelete(user),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

// ─── Create-user dialog ─────────────────────────────────────────────────────

class _CreateUserDialog extends StatefulWidget {
  const _CreateUserDialog();

  @override
  State<_CreateUserDialog> createState() => _CreateUserDialogState();
}

class _CreateUserDialogState extends State<_CreateUserDialog> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _pw = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _name.dispose();
    _pw.dispose();
    super.dispose();
  }

  bool get _isValid =>
      _name.text.trim().isNotEmpty && _pw.text.isNotEmpty;

  void _submit() {
    if (!_isValid) return;
    Navigator.pop(
      context,
      (name: _name.text.trim(), password: _pw.text),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Neuer Benutzer'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Benutzername',
            ),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9._@-]')),
              LengthLimitingTextInputFormatter(64),
            ],
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pw,
            obscureText: _obscure,
            decoration: InputDecoration(
              labelText: 'Passwort',
              suffixIcon: IconButton(
                icon: Icon(
                  _obscure ? Icons.visibility_off : Icons.visibility,
                ),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          onPressed: _isValid ? _submit : null,
          child: const Text('Anlegen'),
        ),
      ],
    );
  }
}

// ─── User-rights (db `_security`) dialog ────────────────────────────────────

class _UserRightsDialog extends StatefulWidget {
  const _UserRightsDialog({
    required this.dbName,
    required this.allUsers,
    required this.initial,
  });
  final String dbName;
  final List<AdminUser> allUsers;
  final DbSecurity initial;

  @override
  State<_UserRightsDialog> createState() => _UserRightsDialogState();
}

class _UserRightsDialogState extends State<_UserRightsDialog> {
  late final Set<String> _selected = widget.initial.memberNames.toSet();
  final TextEditingController _filter = TextEditingController();
  String _filterText = '';

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  void _save() {
    Navigator.pop(
      context,
      DbSecurity(
        memberNames: _selected.toList()..sort(),
        // Preserve any roles the admin set out-of-band (we don't surface
        // roles in this UI, but we shouldn't silently delete them either).
        memberRoles: widget.initial.memberRoles,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = widget.allUsers.where((u) {
      if (u.isServerAdmin) return false; // server admins have implicit access
      if (_filterText.isEmpty) return true;
      return u.name.toLowerCase().contains(_filterText.toLowerCase());
    }).toList();

    return AlertDialog(
      title: Text('Berechtigungen: ${dbNameToSchuljahrLabel(widget.dbName)}'),
      content: SizedBox(
        width: 480,
        height: 480,
        child: Column(
          children: [
            TextField(
              controller: _filter,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                labelText: 'Lehrer filtern',
              ),
              onChanged: (v) => setState(() => _filterText = v),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: visible.isEmpty
                  ? const Center(child: Text('Keine Treffer.'))
                  : ListView.builder(
                      itemCount: visible.length,
                      itemBuilder: (context, i) {
                        final u = visible[i];
                        final selected = _selected.contains(u.name);
                        return CheckboxListTile(
                          dense: true,
                          value: selected,
                          title: Text(u.name),
                          onChanged: (v) => setState(() {
                            if (v == true) {
                              _selected.add(u.name);
                            } else {
                              _selected.remove(u.name);
                            }
                          }),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Abbrechen'),
        ),
        FilledButton(onPressed: _save, child: const Text('Speichern')),
      ],
    );
  }
}
