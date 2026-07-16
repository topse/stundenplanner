import 'package:dart_couch/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stundenplanner/db/repositories/user_plan_settings_repository.dart';
import 'package:stundenplanner/db/repositories/user_wall_layout_repository.dart';
import 'package:stundenplanner/db/user_settings_service.dart';
import 'package:stundenplanner/models/models.dart';

import 'test_log.dart';

void main() {
  logProcessStart('user_settings_service_test');
  enableTestLogging();
  late Directory dir;
  late LocalDartCouchServer server;
  late DartCouchDb db;
  final services = <UserSettingsService>[];

  setUpAll(() {
    DartCouchDb.ensureInitialized();
    initializeMappers();
  });

  setUp(() async {
    dir = Directory(p.join(Directory.systemTemp.path,
        'sp_usersettings_${DateTime.now().microsecondsSinceEpoch}'));
    server = LocalDartCouchServer(dir);
    var existing = await server.db('testdb');
    if (existing == null) {
      await server.createDatabase('testdb');
      existing = await server.db('testdb');
    }
    db = existing!;
  });

  tearDown(() async {
    for (final s in services) {
      s.dispose();
    }
    services.clear();
    await server.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  UserSettingsService open(String username) {
    final s = UserSettingsService(db, username);
    services.add(s);
    return s;
  }

  /// Poll [check] on the real event loop until true or the timeout elapses.
  Future<bool> waitFor(bool Function() check,
      {Duration timeout = const Duration(seconds: 3)}) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (check()) return true;
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    return check();
  }

  test('absent doc → defaults', () async {
    final s = open('alice');
    await s.start();
    expect(s.current.matrixWeightCells, isFalse);
    expect(s.current.matrixWeightSums, isTrue);
    expect(s.current.matrixIstCells, isTrue);
    expect(s.current.matrixIstSums, isTrue);
    expect(s.current.autosave, isTrue);
    expect(s.current.activePresetId, isNull);
    expect(s.current.klassenOrder, isEmpty);
  });

  test('mutations round-trip across a fresh handle', () async {
    final a = open('alice');
    await a.start();
    a.setMatrix(weightCells: true, weightSums: false, istCells: false, istSums: true);
    a.setActivePreset('preset-7');
    a.setAutosave(false);
    a.setKlassenOrder(['k2', 'k1']);
    a.setHybridLayout([AnchorRef(kind: 'lehrer', id: 'L1')]);
    await a.settle();

    // A brand-new service (simulating a re-open) reads the persisted values.
    final b = open('alice');
    await b.start();
    expect(b.current.matrixWeightCells, isTrue);
    expect(b.current.matrixWeightSums, isFalse);
    expect(b.current.matrixIstCells, isFalse);
    expect(b.current.matrixIstSums, isTrue);
    expect(b.current.activePresetId, 'preset-7');
    expect(b.current.autosave, isFalse);
    expect(b.current.klassenOrder, ['k2', 'k1']);
    expect(b.current.hybridLayout.single.id, 'L1');
  });

  test('lazy migration folds legacy userWallLayout + userPlanSettings', () async {
    // Seed the two legacy docs the old code wrote.
    await UserWallLayoutRepository(db).save(UserWallLayout(
      username: 'bob',
      klassenOrder: ['kb', 'ka'],
      lehrerOrder: ['L9'],
    ));
    await UserPlanSettingsRepository(db).save(UserPlanSettings(
      username: 'bob',
      activePresetId: 'preset-legacy',
      autosave: false,
    ));

    final s = open('bob');
    await s.start();
    await s.settle();
    expect(s.current.klassenOrder, ['kb', 'ka']);
    expect(s.current.lehrerOrder, ['L9']);
    expect(s.current.activePresetId, 'preset-legacy');
    expect(s.current.autosave, isFalse);

    // The fold persisted — a fresh handle sees it without re-reading legacy.
    final s2 = open('bob');
    await s2.start();
    expect(s2.current.klassenOrder, ['kb', 'ka']);
    expect(s2.current.activePresetId, 'preset-legacy');
  });

  test('lazy migration is a no-op once the userSettings doc exists', () async {
    final a = open('carol');
    await a.start();
    a.setActivePreset('preset-real');
    await a.settle();

    // Now seed a stale legacy doc; a fresh start must NOT clobber the real doc.
    await UserPlanSettingsRepository(db).save(UserPlanSettings(
      username: 'carol',
      activePresetId: 'preset-stale',
    ));
    final b = open('carol');
    await b.start();
    expect(b.current.activePresetId, 'preset-real');
  });

  test('live-sync: a second handle observes an external write', () async {
    final a = open('dave');
    final b = open('dave');
    await a.start();
    await b.start();

    a.setMatrix(weightCells: true, weightSums: true, istCells: false, istSums: false);
    await a.settle();
    // b's watch delivers the external write asynchronously.
    final seen = await waitFor(() => b.current.matrixWeightCells);
    expect(seen, isTrue, reason: 'second handle should observe the write');
    expect(b.current.matrixIstCells, isFalse);
  });
}
