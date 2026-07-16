import 'package:dart_couch/dart_couch.dart';
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:watch_it/watch_it.dart';

import '../db/admin_service.dart';
import '../db/server_helpers.dart';
import 'admin/admin_dialog.dart';

final _log = Logger('SchuljahrSelectionScreen');

/// Lists the Schuljahr databases the current user can read and lets them
/// pick one. Admin users see an "Admin" entry-point.
class SchuljahrSelectionScreen extends StatefulWidget {
  const SchuljahrSelectionScreen({super.key, required this.onSelected});

  /// Called with the chosen db name. The caller registers the
  /// `DartCouchDb` for that db and replaces this screen with the wall.
  final Future<void> Function(String dbName) onSelected;

  @override
  State<SchuljahrSelectionScreen> createState() =>
      _SchuljahrSelectionScreenState();
}

class _SchuljahrSelectionScreenState extends State<SchuljahrSelectionScreen> {
  late final AdminService _admin = AdminService(di<DartCouchServer>());
  Future<_LoadResult>? _future;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    setState(() {
      _future = _load();
    });
  }

  Future<_LoadResult> _load() async {
    final isAdmin = await _admin.isServerAdmin();
    final dbs = await _admin.listAccessibleSchuljahrDbs();
    final info = await PackageInfo.fromPlatform();
    _log.info(
      'listAccessibleSchuljahrDbs → ${dbs.length} entries, admin=$isAdmin',
    );
    return _LoadResult(isAdmin: isAdmin, dbs: dbs, version: info.version);
  }

  Future<void> _openAdminDialog() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const AdminDialog()));
    _reload();
  }

  Future<void> _logout() async {
    await logoutServer(di<DartCouchServer>());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Schuljahr wählen'),
        actions: [
          IconButton(
            tooltip: 'Aktualisieren',
            icon: const Icon(Icons.refresh),
            onPressed: _reload,
          ),
          IconButton(
            tooltip: 'Abmelden',
            icon: const Icon(Icons.logout),
            onPressed: _logout,
          ),
        ],
      ),
      body: FutureBuilder<_LoadResult>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return _ErrorState(error: '${snap.error}', onRetry: _reload);
          }
          final result = snap.data!;
          return _Body(
            result: result,
            onSelected: widget.onSelected,
            onOpenAdmin: _openAdminDialog,
          );
        },
      ),
    );
  }
}

class _LoadResult {
  const _LoadResult({
    required this.isAdmin,
    required this.dbs,
    required this.version,
  });
  final bool isAdmin;
  final List<String> dbs;
  final String version;
}

class _Body extends StatelessWidget {
  const _Body({
    required this.result,
    required this.onSelected,
    required this.onOpenAdmin,
  });
  final _LoadResult result;
  final Future<void> Function(String) onSelected;
  final VoidCallback onOpenAdmin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (result.dbs.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Column(
                    children: [
                      Icon(
                        Icons.school_outlined,
                        size: 64,
                        color: theme.colorScheme.outline,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Keine Schuljahre verfügbar.',
                        style: theme.textTheme.titleMedium,
                      ),
                      if (result.isAdmin) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Erstellen Sie ein neues Schuljahr im Admin-Menü.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.outline,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ] else
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            'Bitten Sie einen Administrator, Sie einem Schuljahr zuzuweisen.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                    ],
                  ),
                )
              else
                Flexible(
                  child: Card(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: result.dbs.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, i) {
                        final dbName = result.dbs[i];
                        return ListTile(
                          leading: const Icon(Icons.school),
                          title: Text(dbNameToSchuljahrLabel(dbName)),
                          subtitle: Text(
                            dbName,
                            style: theme.textTheme.bodySmall,
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => onSelected(dbName),
                        );
                      },
                    ),
                  ),
                ),
              if (result.isAdmin) ...[
                const SizedBox(height: 16),
                FilledButton.tonalIcon(
                  onPressed: onOpenAdmin,
                  icon: const Icon(Icons.admin_panel_settings),
                  label: const Text('Administration'),
                ),
              ],
              const SizedBox(height: 16),
              Text(
                'MagicWall ${result.version}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.outline,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.error, required this.onRetry});
  final String error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48),
            const SizedBox(height: 12),
            Text('Fehler: $error', textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Erneut versuchen'),
            ),
          ],
        ),
      ),
    );
  }
}
