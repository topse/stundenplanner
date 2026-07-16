import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dart_couch/dart_couch.dart';
import 'package:dart_couch_widgets/dart_couch_widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/db/stundenplanner_migration.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/screens/wall/wall_screen.dart';
import 'package:stundenplanner/utils/wall_background.dart';
import 'package:stundenplanner/wall/app_events.dart';
import 'package:stundenplanner/wall/cell_key.dart';
import 'package:stundenplanner/wall/preplan_model.dart';
import 'package:stundenplanner/wall/timetable_data_model.dart';
import 'package:watch_it/watch_it.dart';

/// Generates the screenshots used in the README's feature tour. Not a
/// correctness test — a real-window GUI walk-through
/// (LiveTestWidgetsFlutterBinding via `integration_test`, same technique as
/// [plan_flow_test.dart]) over a hand-curated demo school so every headline
/// wall/planner feature is visible at once: a collapsed Doppelstunde, a
/// team-teaching (multi-teacher) slot, a cross-class coupling, a teacher
/// conflict, a room conflict, and a live "Plan generieren" run.
///
/// Run: `flutter test integration_test/readme_screenshots_test.dart -d windows`
/// Output: `build/screenshots/*.png` (see [_shot]).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  SanityChecker.enabled = false; // checker races real-time teardown
  final rootKey = GlobalKey();

  testWidgets('README screenshot tour', (tester) async {
    DartCouchDb.ensureInitialized();
    initializeMappers();
    await di.reset();
    di.registerSingleton<AppEvents>(AppEvents());

    final dir = Directory(p.join(Directory.systemTemp.path,
        'sp_readme_shots_${DateTime.now().microsecondsSinceEpoch}'));
    final server =
        LocalDartCouchServer(dir, migration: StundenplannerMigration());
    await server.createDatabase('testdb');
    final db = (await server.db('testdb'))!;

    // ── Demo school ─────────────────────────────────────────────────────────
    Klasse klasse(String id, int color, {String? raum}) => Klasse(
        id: id, name: id, color: color, klassenRaumId: raum);
    Lehrer lehrer(
            String id, String name, String vorname, String short, int color, double hours) =>
        Lehrer(
            id: id,
            name: name,
            vorname: vorname,
            shortName: short,
            color: color,
            weeklyHours: hours);
    Fach fach(String id, String name, String short) =>
        Fach(id: id, name: name, shortName: short);
    Raum raum(String id, String name) => Raum(id: id, name: name);

    final klassen = [
      klasse('5a', 0xFF90CAF9, raum: '101'),
      klasse('5b', 0xFFA5D6A7, raum: '102'),
      klasse('6a', 0xFFFFCC80, raum: '103'),
      klasse('10c', 0xFFCE93D8),
      klasse('5c', 0xFFFFF59D),
    ];
    final lehrerListe = [
      lehrer('me', 'Meyer', 'Anna', 'ME', 0xFFE57373, 26),
      lehrer('kl', 'Klein', 'Julia', 'KL', 0xFF64B5F6, 26),
      lehrer('fi', 'Fischer', 'Sven', 'FI', 0xFFBA68C8, 27),
      lehrer('br', 'Braun', 'Tom', 'BR', 0xFF4DB6AC, 24),
      lehrer('wo', 'Wolf', 'Nina', 'WO', 0xFFFFB74D, 25),
      lehrer('st', 'Stein', 'Paul', 'ST', 0xFF9575CD, 22),
      lehrer('sc', 'Schulz', 'Lea', 'SC', 0xFFAED581, 20),
    ];
    final faecher = [
      fach('mathe', 'Mathematik', 'M'),
      fach('deutsch', 'Deutsch', 'D'),
      fach('englisch', 'Englisch', 'E'),
      fach('sport', 'Sport', 'Sp'),
      fach('kunst', 'Kunst', 'Ku'),
      fach('musik', 'Musik', 'Mu'),
      fach('geschichte', 'Geschichte', 'Ge'),
      fach('erdkunde', 'Erdkunde', 'Ek'),
      fach('bio', 'Biologie', 'Bio'),
      fach('religion', 'Religion', 'Re'),
      fach('ethik', 'Ethik', 'Et'),
    ];
    final raeume = [
      raum('101', '101'),
      raum('102', '102'),
      raum('103', '103'),
      raum('turnhalle', 'Turnhalle'),
      raum('musikraum', 'Musikraum'),
      raum('k12', 'K12'),
    ];

    // (klasse, day, slot, teacher, fach, raum?, couplingGroupId?). Hand-placed
    // and cross-checked so the only same-teacher / same-room double-bookings
    // are the two intentional conflicts marked below.
    final lessons = <(String, int, int, String, String, String?, String?)>[
      // --- 5a ---------------------------------------------------------------
      ('5a', 1, 1, 'sc', 'kunst', null, null), // Doppelstunde (collapsed pair)
      ('5a', 1, 2, 'sc', 'kunst', null, null),
      ('5a', 1, 3, 'me', 'mathe', null, null),
      ('5a', 1, 4, 'wo', 'englisch', null, null),
      ('5a', 2, 1, 'me', 'geschichte', null, null), // Lehrkraft-Konflikt (ME)
      ('5a', 2, 2, 'me', 'deutsch', null, null),
      ('5a', 2, 3, 'br', 'sport', 'turnhalle', null), // Raum-Konflikt (Turnhalle)
      ('5a', 2, 5, 'sc', 'musik', 'musikraum', null),
      ('5a', 3, 1, 'me', 'mathe', null, null),
      ('5a', 3, 2, 'wo', 'englisch', null, null),
      ('5a', 3, 3, 'me', 'deutsch', null, null),
      ('5a', 4, 1, 'me', 'geschichte', null, null),
      ('5a', 4, 2, 'br', 'sport', 'turnhalle', null),
      ('5a', 4, 3, 'me', 'mathe', null, null),
      ('5a', 5, 1, 'me', 'deutsch', null, null),
      ('5a', 5, 2, 'me', 'mathe', null, null),
      // --- 5b ---------------------------------------------------------------
      ('5b', 1, 1, 'kl', 'mathe', null, null),
      ('5b', 1, 2, 'kl', 'deutsch', null, null),
      ('5b', 1, 3, 'kl', 'deutsch', null, null), // 2. Lehrkraft (Team-Teaching)
      ('5b', 1, 3, 'fi', 'deutsch', null, null),
      ('5b', 1, 5, 'wo', 'englisch', null, null),
      ('5b', 2, 1, 'me', 'geschichte', null, null), // Lehrkraft-Konflikt (ME)
      ('5b', 2, 2, 'kl', 'mathe', null, null),
      ('5b', 2, 4, 'sc', 'kunst', null, null),
      ('5b', 2, 5, 'kl', 'erdkunde', null, null),
      ('5b', 3, 1, 'kl', 'deutsch', null, null),
      ('5b', 3, 2, 'br', 'sport', 'turnhalle', null),
      ('5b', 3, 3, 'wo', 'englisch', null, null),
      ('5b', 4, 1, 'kl', 'mathe', null, null),
      ('5b', 4, 4, 'kl', 'erdkunde', null, null),
      // --- 6a ---------------------------------------------------------------
      ('6a', 1, 1, 'fi', 'mathe', null, null),
      ('6a', 1, 2, 'fi', 'deutsch', null, null),
      ('6a', 1, 4, 'st', 'bio', null, null),
      ('6a', 2, 1, 'fi', 'mathe', null, null),
      ('6a', 2, 2, 'fi', 'deutsch', null, null),
      ('6a', 2, 3, 'st', 'sport', 'turnhalle', null), // Raum-Konflikt (Turnhalle)
      ('6a', 2, 5, 'fi', 'kunst', null, null),
      ('6a', 3, 1, 'wo', 'englisch', null, null),
      ('6a', 3, 2, 'fi', 'mathe', null, null),
      ('6a', 3, 3, 'st', 'bio', null, null),
      ('6a', 3, 5, 'wo', 'religion', null, 'couple-reth'), // gekoppelt mit 10c
      ('6a', 4, 1, 'fi', 'deutsch', null, null),
      ('6a', 4, 2, 'fi', 'geschichte', null, null),
      ('6a', 4, 3, 'sc', 'musik', 'musikraum', null),
      // --- 10c (Oberstufe, kein fester Klassenraum) ---------------------------
      ('10c', 1, 4, 'br', 'sport', 'turnhalle', null),
      ('10c', 2, 3, 'kl', 'deutsch', 'k12', null),
      ('10c', 2, 5, 'wo', 'englisch', 'k12', null),
      ('10c', 3, 5, 'st', 'ethik', 'k12', 'couple-reth'), // gekoppelt mit 6a
      ('10c', 4, 1, 'st', 'bio', 'k12', null),
      ('10c', 4, 4, 'me', 'mathe', 'k12', null),
      ('10c', 5, 2, 'kl', 'deutsch', 'k12', null),
      ('10c', 5, 3, 'me', 'mathe', 'k12', null),
    ];

    final stunden = <Stunde>[
      for (var i = 0; i < lessons.length; i++)
        Stunde(
          id: 'lesson-${i.toString().padLeft(3, '0')}',
          klasseId: lessons[i].$1,
          day: lessons[i].$2,
          slot: lessons[i].$3,
          teacherId: lessons[i].$4,
          fachId: lessons[i].$5,
          raumId: lessons[i].$6,
          couplingGroupId: lessons[i].$7,
        ),
    ];

    // '5c' is a fresh class with no placed lessons yet, planned via two
    // Pre-Plan blueprints — the target of the live "Plan generieren" walk-
    // through below (feasible in isolation: Friday is free for both BR and
    // SC, so the default Doppelstunden/minPerDay rules can bundle both
    // subjects there without touching any other class).
    final blueprints = [
      PreplanBlueprint(
        id: 'bp-5c-sport',
        klasseId: '5c',
        kind: BlueprintKind.single,
        count: 2,
        members: [
          BlueprintMember(
              teacherId: 'br',
              klasseId: '5c',
              fachId: 'sport',
              raumId: 'turnhalle'),
        ],
      ),
      PreplanBlueprint(
        id: 'bp-5c-musik',
        klasseId: '5c',
        kind: BlueprintKind.single,
        count: 2,
        members: [
          BlueprintMember(
              teacherId: 'sc',
              klasseId: '5c',
              fachId: 'musik',
              raumId: 'musikraum'),
        ],
      ),
    ];

    for (final d in <CouchDocumentBase>[
      ...klassen,
      ...lehrerListe,
      ...faecher,
      ...raeume,
      ...stunden,
      ...blueprints,
      ProjectSettings(schoolYear: '2026/27', slotsPerDay: 6),
    ]) {
      await db.put(d);
    }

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
    // Tall enough for the full 5-day × 6-slot body at scale 1.0; wide enough
    // for the toolbar + a 7-column Lehrer-Ansicht + an open sidebar.
    tester.view.physicalSize = const Size(1800, 1980);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(RepaintBoundary(
      key: rootKey,
      child: MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          colorScheme:
              ColorScheme.fromSeed(seedColor: const Color(0xFF3F51B5)),
        ),
        home: Builder(
          builder: (context) => DecoratedBox(
            decoration:
                BoxDecoration(gradient: wallBackgroundGradient(context)),
            child: Scaffold(
              backgroundColor: Colors.transparent,
              appBar: AppBar(
                backgroundColor: Colors.transparent,
                title: const Text('MAGIC-Wall — Beispielschule 2026/27'),
                actions: [
                  DcValueListenableBuilder<Widget?>(
                    valueListenable: di<AppEvents>().wallAppBarToolbar,
                    builder: (context, toolbar, _) =>
                        toolbar ?? const SizedBox.shrink(),
                  ),
                ],
              ),
              body: WallScreen.withModel(model, testPreplan: preplan),
            ),
          ),
        ),
      ),
    ));
    await _settle(tester);
    await _shot(tester, rootKey, '01-klassen-ansicht');

    // --- 02/03: switch preset via the toolbar -------------------------------
    await _tapToolbar(tester, 'Lehrer-Ansicht');
    await _shot(tester, rootKey, '02-lehrer-ansicht');

    await _tapToolbar(tester, 'Räume-Ansicht');
    await _shot(tester, rootKey, '03-raeume-ansicht');

    await _tapToolbar(tester, 'Klassen-Ansicht');

    // --- 04: Lehrkräfte-Seitenleiste -----------------------------------------
    await _tapToolbar(tester, 'Lehrkräfte-Seitenleiste');
    await _shot(tester, rootKey, '04-lehrer-seitenleiste');
    await _tapToolbar(tester, 'Lehrkräfte-Seitenleiste'); // close again

    // --- 05: Planer-Seitenleiste ---------------------------------------------
    await _tapToolbar(tester, 'KI-Planer');
    await _until(tester, find.text('Planer'));
    await _shot(tester, rootKey, '05-planer-seitenleiste');

    // --- 06/07: live "Plan generieren" for the fresh class '5c' -------------
    await tester.tap(find.text('Klassen wählen'));
    await _until(tester, find.byType(AlertDialog));
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('5c')));
    await _settle(tester);
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Bestätigen')));
    await _settle(tester);

    await tester.tap(find.text('Berechnen'));
    // The interactive Berechnen path is a *live* search (untilCancelled:
    // true — see CLAUDE.md §Automatic plan generation): the floating
    // "Vorschau: N neu" ghost-preview bar appears as soon as the first
    // feasible plan is found and then keeps improving in the background
    // until Anwenden/Abbrechen. It replaces the older count-only
    // "Plan übernehmen?" dialog (that fallback only fires when no preview
    // controller is wired).
    final outcome = await _untilAny(tester, {
      'ok': find.textContaining('Vorschau:'),
      'infeasible': find.text('Kein gültiger Plan'),
      'relax': find.text('Ohne Regeln planen'),
    }, timeout: const Duration(seconds: 60));
    if (outcome != 'ok') {
      await _shot(tester, rootKey, '06-DIAGNOSTIC-$outcome');
      fail('Berechnen did not reach the ghost-preview bar: matched "$outcome"');
    }
    // Let a couple more frames / near-optimal variants settle in before the
    // screenshot (the bar keeps streaming while the search continues).
    await _settle(tester);
    await _shot(tester, rootKey, '06-planer-vorschlag');

    await tester.tap(find.text('Anwenden'));
    await _until(tester, find.textContaining('Plan erstellt'));
    await _shot(tester, rootKey, '07-plan-angewendet');

    await _tapToolbar(tester, 'KI-Planer'); // close the sidebar again

    // --- 08: drag & drop across classes (uniform rule + drop stripes) ------
    // ST teaches only a handful of lessons all week, so — unlike the
    // denser ME/KL/FI schedules — hovering barely lights up any predicted
    // conflicts elsewhere; the screenshot reads as a clean illustration of
    // the ersetzen/tauschen stripes rather than a wall full of warnings.
    final source = find.byKey(ValueKey(CellKey('6a', 1, 4)));
    final target = find.byKey(ValueKey(CellKey('5b', 1, 2)));
    await tester.ensureVisible(source);
    final gesture = await tester.startGesture(tester.getCenter(source),
        kind: PointerDeviceKind.touch);
    await tester.pump();
    await gesture.moveBy(const Offset(12, 0));
    await tester.pump();
    final dragStart = tester.getCenter(source) + const Offset(12, 0);
    final dragEnd = tester.getCenter(target);
    const steps = 8;
    for (var i = 1; i <= steps; i++) {
      await gesture.moveTo(Offset.lerp(dragStart, dragEnd, i / steps)!);
      await tester.pump();
    }
    await _shot(tester, rootKey, '08-drag-drop');
    await tester.runAsync(() async {
      await gesture.up();
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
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
/// on the Windows device).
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

/// Pump until any of [candidates] appears; returns its key. Diagnostic
/// helper — lets a caller tell "reached the confirm dialog" apart from
/// "hit an infeasibility/relax dialog instead" instead of just timing out.
Future<String> _untilAny(
  WidgetTester tester,
  Map<String, Finder> candidates, {
  Duration timeout = const Duration(seconds: 15),
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 100));
    for (final entry in candidates.entries) {
      if (entry.value.evaluate().isNotEmpty) return entry.key;
    }
  }
  return 'timeout';
}

/// Tap a wall-toolbar button by its tooltip (e.g. 'Lehrer-Ansicht',
/// 'Lehrkräfte-Seitenleiste', 'KI-Planer') and settle afterwards.
Future<void> _tapToolbar(WidgetTester tester, String tooltip) async {
  final finder = find.byTooltip(tooltip);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await _settle(tester);
}
