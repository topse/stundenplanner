import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

/// Diagnostic logging for the Pre-Plan test suites.
///
/// Everything is routed through `package:logging` and a single root handler
/// that **prints** to the test console — so our checkpoints and dart_couch's
/// own library logs interleave in one stream. Call [enableTestLogging] once in
/// `main()`.
///
/// If [logProcessStart]'s banner never prints, the failure is in flutter's
/// build/native-assets step (before Dart runs), not our code; the per-test
/// START/END markers then show which case is reached and whether it completes;
/// and the `[dart_couch-…]` records show what the real `LocalDartCouchServer`
/// is doing at a stall.
///
/// Run **without** piping through `tail` / `Select-Object` (those buffer until
/// the command exits) to watch the log stream live.

final Logger _logger = Logger('preplan-test');

bool _installed = false;

/// Print every `package:logging` record (ours + dart_couch's) to the console.
void enableTestLogging() {
  if (_installed) return;
  _installed = true;
  Logger.root.level = Level.ALL;
  Logger.root.onRecord.listen((r) {
    final err = r.error != null ? '  ERR=${r.error}' : '';
    // ignore: avoid_print
    print('[${r.time.toIso8601String()}] ${r.level.name} '
        '${r.loggerName}: ${r.message}$err');
  });
}

/// Emit once at the very top of `main()` so we can see the Dart test process
/// actually started executing.
void logProcessStart(String file) => _logger.info('=== PROCESS STARTED: $file ===');

/// Public checkpoint logger (used by the wall harness to bracket teardown
/// steps, so a hang inside `dispose()` is pinned to the exact step).
void testLog(String msg) => _logger.info(msg);

/// `test(...)` wrapper that brackets the body with START / END(ms) markers.
/// No try/catch: a thrown body propagates untouched (END just won't log, which
/// is itself informative) so failures are never masked.
void loggedTest(String name, Future<void> Function() body) {
  test(name, () async {
    _logger.info('>>> START      $name');
    final sw = Stopwatch()..start();
    await body();
    _logger.info('<<< END   (${sw.elapsedMilliseconds}ms) $name');
  });
}

/// `testWidgets(...)` wrapper that brackets the body with START / END(ms).
void loggedTestWidgets(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(name, (tester) async {
    _logger.info('>>> START  (W) $name');
    final sw = Stopwatch()..start();
    await body(tester);
    _logger.info('<<< END   (${sw.elapsedMilliseconds}ms) $name');
  });
}
