import 'dart:async';
import 'dart:developer' as developer;

import 'package:dart_couch/dart_couch.dart';
import 'package:dart_couch_widgets/dart_couch_widgets.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watch_it/watch_it.dart';

import 'db/admin_service.dart';
import 'db/credentials_manager.dart';
import 'db/server_helpers.dart';
import 'db/stundenplanner_migration.dart';
import 'models/models.dart';
import 'screens/admin/attribute_screen.dart';
import 'screens/admin/faecher_screen.dart';
import 'screens/admin/klassen_screen.dart';
import 'screens/admin/lehrer_screen.dart';
import 'screens/admin/raeume_screen.dart';
import 'screens/admin/settings_screen.dart';
import 'screens/admin/llm_settings_screen.dart';
import 'screens/password_change_dialog.dart';
import 'screens/schuljahr_selection_screen.dart';
import 'screens/wall/wall_screen.dart';
import 'utils/fullscreen.dart';
import 'utils/wall_background.dart';
import 'wall/app_events.dart';

final _appLog = Logger('Stundenplanner');

/// Web log sink. `dart:developer.log` reaches the browser console **only** in a
/// debug (DDC) build — a `flutter build web` release build drops it silently,
/// which left a deployed instance with no log at all: no `Planner.Solve`
/// heartbeats, and no `Backend: worker:… , N Worker` line saying whether the
/// solver runs its parallel Web Workers or the single-threaded fallback. That
/// line is exactly what a support case about a deployed wall needs, and the
/// browser console is the only diagnostic channel there.
///
/// `print` compiles to `console.log` in **both** build modes, so it is the sink
/// that survives deployment. It carries no structured fields, so level, logger
/// name and any error/stack are formatted into the message here.
void _printLogRecord(LogRecord r) {
  final buffer = StringBuffer(
    '[${r.level.name}] ${r.loggerName}: ${r.message}',
  );
  if (r.error != null) buffer.write('\n  error: ${r.error}');
  if (r.stackTrace != null) buffer.write('\n${r.stackTrace}');
  // ignore: avoid_print — the deliberate release-visible web sink (see above).
  print(buffer);
}

/// Test switch — when `true`, skip the offline-first local mirror and talk
/// directly to CouchDB over HTTP. Useful for isolating offline-first behavior
/// from real network/perf issues. All consumer code reads the base
/// [DartCouchServer] / [DartCouchDb] from DI and branches at runtime where the
/// offline-first API is actually needed (replication state, lifecycle hooks).
const bool useHttp = true;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Fullscreen.ensureInitialized();
  DartCouchDb.ensureInitialized();
  initializeMappers();

  // One sink for every logger in the app, per platform: native goes through
  // dart:developer (DevTools + debug console, structured fields preserved),
  // web through print — see [_printLogRecord] for why the two differ.
  Logger.root.level = Level.FINE;
  Logger.root.onRecord.listen((r) {
    // ignore dart_couch logs
    if (r.loggerName.startsWith("dart_couch")) return;
    if (kIsWeb) {
      _printLogRecord(r);
    } else {
      developer.log(
        r.message,
        name: r.loggerName,
        level: r.level.value,
        time: r.time,
        error: r.error,
        stackTrace: r.stackTrace,
      );
    }
  });

  _appLog.info('main: boot');

  final prefs = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(
      allowList: <String>{StundenplannerCredentialsManager.storageKey},
    ),
  );
  di.registerSingleton<SharedPreferencesWithCache>(prefs);

  di.registerSingleton<AppEvents>(AppEvents());

  final DartCouchServer server = useHttp
      ? HttpDartCouchServer(migration: StundenplannerMigration())
      : OfflineFirstServer(
          migration: StundenplannerMigration(),
          conflictResolver: KeepWinnerResolver(),
        );
  di.registerSingleton<DartCouchServer>(server);

  if (server is OfflineFirstServer) {
    WidgetsBinding.instance.addObserver(
      OfflineFirstServerLifecycleObserver(server: server),
    );
  }

  _appLog.info('main: runApp');
  runApp(const StundenplannerApp());
}

Future<String> _getLocalFilePath() async {
  if (kIsWeb) return 'stundenplanner_web';
  final dir = await getApplicationSupportDirectory();
  return p.join(dir.path, 'stundenplanner');
}

/// School-friendly Material 3 theme. Indigo seed reads as academic and
/// trustworthy without veering into corporate. The dense grid stays generous
/// thanks to the bumped Plättchen typography (lehrer w700 / fach 12 px) and
/// the rounded shapes on cards/buttons/snackbars below.
ThemeData _buildTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF3F51B5), // indigo 500
    brightness: brightness,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    visualDensity: VisualDensity.standard,
    cardTheme: CardThemeData(
      clipBehavior: Clip.antiAlias,
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
  );
}

class StundenplannerApp extends StatelessWidget {
  const StundenplannerApp({super.key});

  Uri _resolveWebServerUrl() {
    const override = String.fromEnvironment('SP_WEB_SERVER_URL');
    if (override.isNotEmpty) {
      final parsed = Uri.tryParse(override);
      if (parsed != null) return parsed;
    }
    return Uri.base.replace(path: '/db');
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: _getLocalFilePath(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const MaterialApp(
            home: Scaffold(body: Center(child: CircularProgressIndicator())),
          );
        }
        final server = di<DartCouchServer>();
        final localFilePath = snapshot.data!;
        final proxy = DbStateProxyWidget(
          server: server,
          localFilePath: localFilePath,
          databaseFileNamePrefix: 'stundenplanner',
          credentialsManager: StundenplannerCredentialsManager(),
          serverUrl: kIsWeb ? _resolveWebServerUrl() : null,
          dontAskForServer: kIsWeb,
          onLogin: () async {
            // Drop any stale db registration from a previous session.
            // The actual db is registered after the user picks a
            // Schuljahr in [_SchuljahrGate].
            if (di.isRegistered<DartCouchDb>()) {
              di.unregister<DartCouchDb>();
            }
            _appLog.info('onLogin: cleared db registration');
          },
          child: const _SchuljahrGate(),
        );
        return DcValueListenableBuilder<ThemeMode>(
          valueListenable: di<AppEvents>().themeMode,
          builder: (context, themeMode, _) => MaterialApp(
            title: 'MAGIC-Wall',
            theme: _buildTheme(Brightness.light),
            darkTheme: _buildTheme(Brightness.dark),
            themeMode: themeMode,
            // The wall is a purely visual planning surface — screen readers
            // can't meaningfully consume it. Excluding semantics globally
            // skips the SEMANTICS phase that otherwise runs on every layout
            // change (notably at drag-start, where the wall-wide rebuild
            // produces a heavy semantic-tree diff).
            home: ExcludeSemantics(
              child: server is OfflineFirstServer
                  ? DcValueListenableBuilder<OfflineFirstServerState>(
                      valueListenable: server.state,
                      builder: (context, _, _) => proxy,
                    )
                  : _HttpNetworkGuard(
                      server: server as HttpDartCouchServer,
                      child: proxy,
                    ),
            ),
          ),
        );
      },
    );
  }
}

/// Sits between login and the wall. Shows the Schuljahr selection screen
/// until the user picks a db; then registers it and renders the wall.
class _SchuljahrGate extends StatefulWidget {
  const _SchuljahrGate();

  @override
  State<_SchuljahrGate> createState() => _SchuljahrGateState();
}

class _SchuljahrGateState extends State<_SchuljahrGate> {
  String? _selectedDb;
  late final AppEvents _appEvents = di<AppEvents>();

  @override
  void initState() {
    super.initState();
    _appEvents.forceLogout.addListener(_onForceLogout);
  }

  @override
  void dispose() {
    _appEvents.forceLogout.removeListener(_onForceLogout);
    super.dispose();
  }

  void _onForceLogout() {
    if (!mounted) return;
    if (_selectedDb == null) return;
    setState(() => _selectedDb = null);
  }

  Future<void> _select(String dbName) async {
    final server = di<DartCouchServer>();
    final db = await server.db(dbName);
    if (db == null) {
      _appLog.warning('Schuljahr db "$dbName" konnte nicht geöffnet werden');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Datenbank "$dbName" nicht verfügbar.')),
        );
      }
      return;
    }
    if (di.isRegistered<DartCouchDb>()) {
      di.unregister<DartCouchDb>();
    }
    di.registerSingleton<DartCouchDb>(db);
    _appLog.info('Schuljahr ausgewählt: $dbName');
    if (mounted) setState(() => _selectedDb = dbName);
  }

  void _leaveSchuljahr() {
    if (di.isRegistered<DartCouchDb>()) {
      di.unregister<DartCouchDb>();
    }
    setState(() => _selectedDb = null);
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selectedDb;
    if (selected == null) {
      return SchuljahrSelectionScreen(onSelected: _select);
    }
    final server = di<DartCouchServer>();
    final child = WallShell(onLeaveSchuljahr: _leaveSchuljahr);
    if (server is OfflineFirstServer) {
      return ReplicationStateProxyWidget(
        server: server,
        databaseNames: [selected],
        progressMessage: 'Stundenplan wird synchronisiert…',
        keepScreenOn: true,
        child: child,
      );
    }
    return child;
  }
}

/// Graceful logout from inside the wall shell: tear the wall down **before**
/// closing the HTTP session. The wall's models hold continuous `_changes`
/// feeds against the server (in direct-HTTP mode these are live remote
/// streams); logging out first kills those mid-stream and the resulting
/// `ClientException: Connection closed while receiving data` used to surface
/// as an unhandled zone error. Sequence mirrors `_HttpNetworkGuard`:
/// unregister the db, reset the SchuljahrGate (wall unmounts, the models'
/// dispose cancels their feeds during that frame), then log out.
Future<void> gracefulLogout(DartCouchServer server) async {
  if (di.isRegistered<DartCouchDb>()) {
    di.unregister<DartCouchDb>();
  }
  di<AppEvents>().requestForceLogout();
  // Wait for the unmount frame so the feed subscriptions are actually
  // cancelled before logoutServer closes the HTTP client.
  await WidgetsBinding.instance.endOfFrame;
  await logoutServer(server);
}

class WallShell extends StatefulWidget {
  const WallShell({super.key, required this.onLeaveSchuljahr});

  /// Called when the user picks "Schuljahr wechseln" — the gate unregisters
  /// the current db and the selection screen reappears.
  final VoidCallback onLeaveSchuljahr;

  @override
  State<WallShell> createState() => _WallShellState();
}

class _WallShellState extends State<WallShell> {
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();
  StreamSubscription<String>? _messagesSub;

  @override
  void initState() {
    super.initState();
    _appLog.fine('WallShell.initState');
    _messagesSub = di<AppEvents>().messages.listen((msg) {
      _appLog.fine('WallShell: AppEvents message → snackbar: $msg');
      _messengerKey.currentState
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(msg)));
    });
  }

  Future<void> _changeOwnPassword() async {
    final server = di<DartCouchServer>();
    final username = usernameOf(server);
    if (username == null) return;
    final cs = httpServerOf(server).connectionState.value;
    if (cs != DartCouchConnectionState.connected) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Passwortänderung benötigt eine Online-Verbindung.'),
        ),
      );
      return;
    }
    final newPassword = await showDialog<String>(
      context: context,
      builder: (_) =>
          const PasswordChangeDialog(title: 'Eigenes Passwort ändern'),
    );
    if (newPassword == null || newPassword.isEmpty) return;
    try {
      await AdminService(server).changeUserPassword(username, newPassword);
      // Update cached credentials so the next launch auto-logs in with the
      // new password. The current session cookie remains valid until the
      // next keep-alive fails.
      final mgr = StundenplannerCredentialsManager();
      final old = mgr.getCredentials();
      if (old != null) {
        mgr.saveCredentials(
          LoginCredentials(
            url: old.url,
            username: old.username,
            password: newPassword,
            storeCredentials: old.storeCredentials,
          ),
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Passwort geändert. Bitte neu anmelden.')),
      );
      await gracefulLogout(server);
    } catch (e) {
      _appLog.severe('changeOwnPassword failed', e);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Fehler: $e')));
    }
  }

  @override
  void dispose() {
    _appLog.fine('WallShell.dispose');
    _messagesSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final server = di<DartCouchServer>();
    final db = di<DartCouchDb>();
    final schuljahrLabel = dbNameToSchuljahrLabel(db.dbname);
    return DecoratedBox(
      decoration: BoxDecoration(gradient: wallBackgroundGradient(context)),
      child: ScaffoldMessenger(
        key: _messengerKey,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: Text('MAGIC-Wall — $schuljahrLabel'),
            actions: [
              if (server is OfflineFirstServer && db is OfflineFirstDb)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: OfflineFirstServerStateWidget(
                    server: server,
                    db: db,
                    showPercentage: false,
                  ),
                ),
              // Wall toolbar portal: _WallBody publishes its toolbar
              // widget here so it renders directly next to the 3-dot
              // overflow menu, without lifting the wall's many state
              // notifiers up to this level. Empty while no wall is
              // mounted (Schuljahr selection screen).
              DcValueListenableBuilder<Widget?>(
                valueListenable: di<AppEvents>().wallAppBarToolbar,
                builder: (context, toolbar, _) =>
                    toolbar ?? const SizedBox.shrink(),
              ),
              PopupMenuButton<String>(
                onSelected: (value) async {
                  _appLog.info('WallShell menu: $value');
                  switch (value) {
                    case 'toggleTheme':
                      final notifier = di<AppEvents>().themeMode;
                      notifier.value = notifier.value == ThemeMode.dark
                          ? ThemeMode.light
                          : ThemeMode.dark;
                    case 'settings':
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const SettingsScreen(),
                        ),
                      );
                    case 'klassen':
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const KlassenScreen(),
                        ),
                      );
                    case 'raeume':
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const RaeumeScreen()),
                      );
                    case 'faecher':
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const FaecherScreen(),
                        ),
                      );
                    case 'lehrer':
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const LehrerScreen()),
                      );
                    case 'attribute':
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const AttributeScreen(),
                        ),
                      );
                    case 'vorplanung':
                      di<AppEvents>().openPreplanMatrix.value?.call();
                    case 'clearPlan':
                      di<AppEvents>().openClearPlan.value?.call();
                    case 'planKi':
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const LlmSettingsScreen(),
                        ),
                      );
                    case 'switchSchuljahr':
                      widget.onLeaveSchuljahr();
                    case 'changePassword':
                      await _changeOwnPassword();
                    case 'logout':
                      StundenplannerCredentialsManager().saveCredentials(null);
                      await gracefulLogout(server);
                  }
                },
                itemBuilder: (context) => [
                  const PopupMenuItem<String>(
                    value: 'settings',
                    child: ListTile(
                      leading: Icon(Icons.settings),
                      title: Text('Einstellungen'),
                      dense: true,
                    ),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem<String>(
                    value: 'klassen',
                    child: ListTile(
                      leading: Icon(Icons.school_outlined),
                      title: Text('Klassen'),
                      dense: true,
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'raeume',
                    child: ListTile(
                      leading: Icon(Icons.meeting_room_outlined),
                      title: Text('Räume'),
                      dense: true,
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'faecher',
                    child: ListTile(
                      leading: Icon(Icons.book),
                      title: Text('Fächer'),
                      dense: true,
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'lehrer',
                    child: ListTile(
                      leading: Icon(Icons.person),
                      title: Text('Lehrer'),
                      dense: true,
                    ),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem<String>(
                    value: 'attribute',
                    child: ListTile(
                      leading: Icon(Icons.label_outline),
                      title: Text('Attribute'),
                      dense: true,
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'vorplanung',
                    child: ListTile(
                      leading: Icon(Icons.grid_on_outlined),
                      title: Text('Vorplanung-Matrix'),
                      dense: true,
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'clearPlan',
                    child: ListTile(
                      leading: Icon(Icons.delete_sweep_outlined),
                      title: Text('Plan leeren'),
                      dense: true,
                    ),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem<String>(
                    value: 'planKi',
                    child: ListTile(
                      leading: Icon(Icons.smart_toy_outlined),
                      title: Text('KI Einstellungen'),
                      dense: true,
                    ),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem<String>(
                    value: 'toggleTheme',
                    child: ListTile(
                      leading: Icon(
                        di<AppEvents>().themeMode.value == ThemeMode.dark
                            ? Icons.light_mode_outlined
                            : Icons.dark_mode_outlined,
                      ),
                      title: Text(
                        di<AppEvents>().themeMode.value == ThemeMode.dark
                            ? 'Helles Design'
                            : 'Dunkles Design',
                      ),
                      dense: true,
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'switchSchuljahr',
                    child: ListTile(
                      leading: Icon(Icons.swap_horiz),
                      title: Text('Schuljahr wechseln'),
                      dense: true,
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'changePassword',
                    child: ListTile(
                      leading: Icon(Icons.key_outlined),
                      title: Text('Passwort ändern'),
                      dense: true,
                    ),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem<String>(
                    value: 'logout',
                    child: ListTile(
                      leading: Icon(Icons.logout),
                      title: Text('Abmelden'),
                      dense: true,
                    ),
                  ),
                ],
              ),
            ],
          ),
          body: const WallScreen(),
        ),
      ),
    );
  }
}

/// Wraps the [DbStateProxyWidget] tree when running over a direct
/// [HttpDartCouchServer]. The library proxy already swaps to its own
/// `NetworkRetryDialog` on `connectedButNetworkError`, but our app wants a
/// stricter behavior: on the first transition from `connected` to a network
/// error, show a non-dismissible "Verbindung verloren" alert and reset the
/// app to the login screen. The user has exactly one option (OK), which
/// returns them to the login dialog.
///
/// Skipped entirely for [OfflineFirstServer], which papers over outages
/// against its local replica and shouldn't kick the user back to login.
class _HttpNetworkGuard extends StatefulWidget {
  const _HttpNetworkGuard({required this.server, required this.child});

  final HttpDartCouchServer server;
  final Widget child;

  @override
  State<_HttpNetworkGuard> createState() => _HttpNetworkGuardState();
}

class _HttpNetworkGuardState extends State<_HttpNetworkGuard> {
  bool _wasConnected = false;
  bool _handling = false;

  @override
  void initState() {
    super.initState();
    _wasConnected =
        widget.server.connectionState.value ==
        DartCouchConnectionState.connected;
    widget.server.connectionState.addListener(_onConnectionStateChanged);
  }

  @override
  void dispose() {
    widget.server.connectionState.removeListener(_onConnectionStateChanged);
    super.dispose();
  }

  void _onConnectionStateChanged() {
    final cs = widget.server.connectionState.value;
    if (cs == DartCouchConnectionState.connected) {
      _wasConnected = true;
      return;
    }
    final isNetworkError =
        cs == DartCouchConnectionState.connectedButNetworkError ||
        cs == DartCouchConnectionState.loginFailedWithNetworkError;
    if (_wasConnected && isNetworkError && !_handling) {
      _handling = true;
      _wasConnected = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _handleNetworkLoss();
      });
    }
  }

  Future<void> _handleNetworkLoss() async {
    _appLog.warning('_HttpNetworkGuard: network lost — forcing logout');
    // Drop the db before tearing the auth state down so consumers don't keep
    // a stale handle.
    if (di.isRegistered<DartCouchDb>()) {
      di.unregister<DartCouchDb>();
    }
    // Bump the force-logout signal so the SchuljahrGate resets its
    // `_selectedDb` and the next successful login lands on the selection
    // screen rather than crashing on a missing `DartCouchDb`.
    di<AppEvents>().requestForceLogout();
    // Flip the connection state to disconnected so DbStateProxyWidget
    // renders the ServerLoginDialog under our alert instead of its own
    // NetworkRetryDialog.
    widget.server.connectionState.value = DartCouchConnectionState.disconnected;

    if (!mounted) {
      _handling = false;
      return;
    }
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Verbindung verloren'),
        content: const Text(
          'Die Verbindung zum Server wurde unterbrochen. '
          'Bitte erneut anmelden.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    _handling = false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
