import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/db/stundenplanner_migration.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/screens/wall/wall_screen.dart';
import 'package:stundenplanner/wall/app_events.dart';
import 'package:stundenplanner/wall/preplan_model.dart';
import 'package:stundenplanner/wall/timetable_data_model.dart';
import 'package:watch_it/watch_it.dart';

/// A real-window GUI walk-through of the automatic-plan feature: seeds a wall,
/// runs the "Plan generieren" flow to a confirmed/applied plan, then opens the
/// chat-to-edit entry — taking a screenshot at every step (saved by the driver).
///
/// Real-time (LiveTestWidgetsFlutterBinding via integration_test), so the
/// solver's `compute()` isolate actually completes — the thing widget tests
/// under the fake clock can't exercise.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  SanityChecker.enabled = false; // checker races real-time teardown
  final rootKey = GlobalKey();

  testWidgets('generate + chat-to-edit GUI walk-through', (tester) async {
    DartCouchDb.ensureInitialized();
    initializeMappers();
    await di.reset();
    di.registerSingleton<AppEvents>(AppEvents());

    final dir = Directory(p.join(Directory.systemTemp.path,
        'sp_gui_${DateTime.now().microsecondsSinceEpoch}'));
    final server = LocalDartCouchServer(dir, migration: StundenplannerMigration());
    await server.createDatabase('testdb');
    final db = (await server.db('testdb'))!;

    Klasse k(String id, String name) =>
        Klasse(id: id, name: name, color: 0xFF3F51B5);
    Lehrer l(String id, String short) => Lehrer(
        id: id, name: short, shortName: short, color: 0xFF009688, weeklyHours: 28);
    PreplanBlueprint bp(String id, String kl, String t, int n) => PreplanBlueprint(
          id: id,
          klasseId: kl,
          kind: BlueprintKind.single,
          count: n,
          members: [BlueprintMember(teacherId: t, klasseId: kl)],
        );

    for (final d in <CouchDocumentBase>[
      k('K1', '10a'), k('K2', '10b'),
      l('T1', 'Mü'), l('T2', 'Sc'),
      bp('b1', 'K1', 'T1', 3), bp('b2', 'K2', 'T2', 2),
      ProjectSettings(schoolYear: '2026/27', slotsPerDay: 6),
    ]) {
      await db.put(d);
    }

    // Inject never-emitting change streams (as pumpWall does) so the model
    // doesn't open the real continuous feed during the test.
    final changes = StreamController<ChangeEntry>.broadcast();
    final preplanChanges = StreamController<ChangeEntry>.broadcast();
    final model = TimetableDataModel(db: db, testChanges: changes.stream);
    await model.init();
    final preplan =
        PreplanModel(db: db, wall: model, testChanges: preplanChanges.stream);
    await preplan.init();
    di.registerSingleton<DartCouchDb>(db);
    di.registerSingleton<DartCouchServer>(server);

    tester.view.devicePixelRatio = 1.0;
    // Tall enough to lay out the whole 5-day × 6-slot body at scale 1.0 (the
    // viewport only paints laid-out rows; a short window left the occupied Mo
    // rows unpainted). Wide enough for the dialogs.
    tester.view.physicalSize = const Size(1400, 1980);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(RepaintBoundary(
      key: rootKey,
      child: MaterialApp(
        home: Scaffold(body: WallScreen.withModel(model, testPreplan: preplan)),
      ),
    ));
    await _settle(tester);
    await _shot(tester, rootKey, '01-wall');

    // --- Planer-Seitenleiste: generieren -------------------------------------
    // The 3-dot portal now opens the interactive Planer sidebar (the modal chain
    // is replaced). It shows the seeded default rules (migration v7).
    di<AppEvents>().openPlanGenerator.value!.call();
    await _until(tester, find.text('Planer'));
    await _shot(tester, rootKey, '02-planner-sidebar');

    // Pick classes via the sidebar's multi-select.
    await tester.tap(find.text('Klassen wählen'));
    await _until(tester, find.text('Alle'));
    await tester.tap(find.text('Alle'));
    await _settle(tester);
    await tester.tap(find.text('Bestätigen'));
    await _settle(tester);
    await _shot(tester, rootKey, '03-classes-picked');

    // Mode defaults to "Anpassen" (warm). Berechnen → spinner → confirm.
    await tester.tap(find.text('Berechnen'));
    await _until(tester, find.text('Plan übernehmen?'), timeout: const Duration(seconds: 40));
    await _shot(tester, rootKey, '04-confirm-diff');

    await tester.tap(find.text('Anwenden'));
    await _until(tester, find.textContaining('Plan erstellt'));
    await _shot(tester, rootKey, '05-applied');
    expect(model.allStunden.length, 5, reason: '3 + 2 blueprint occurrences placed');
    // (Plättchen-rendering after a live apply is asserted separately, in the
    // proven pumpWall harness — test/wall/generate_render_widget_test.dart.)

    // --- Sidebar chat "Plan ändern" with no LLM → graceful snackbar ----------
    await tester.tap(find.text('Plan ändern'));
    await _settle(tester);
    await tester.enterText(find.byType(TextField).last, 'Verschiebe irgendwas');
    await tester.tap(find.byTooltip('Senden'));
    await _until(tester, find.textContaining('Sprachmodell'));
    await _shot(tester, rootKey, '06-chat-needs-llm');
    await _settle(tester);

    // Clean teardown (real-time; no fake-clock gymnastics).
    preplan.dispose();
    model.dispose();
    await server.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
}

/// Capture the current frame to `build/screenshots/<name>.png`. Desktop has no
/// `integration_test` screenshot plugin, so we rasterise the keyed root
/// [RepaintBoundary] ourselves and write the PNG via `dart:io` (both available
/// on the Windows device). `runAsync` lets the real GPU `toImage` complete.
Future<void> _shot(WidgetTester tester, GlobalKey rootKey, String name) async {
  // Let the just-appeared content (dialog barrier, freshly-placed cells) finish
  // painting before rasterising — otherwise toImage can grab a mid-repaint frame.
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
  await tester.runAsync(() async {
    final boundary =
        rootKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.0);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final file = File(p.join('build', 'screenshots', '$name.png'));
    await file.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
  });
}

/// Pump a few real-time frames without relying on pumpAndSettle (some screens
/// have perpetual animations).
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}

/// Pump until [finder] appears (real-time wait for async work + frames).
Future<void> _until(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 15),
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) return;
  }
  throw StateError('Timed out waiting for: $finder');
}
