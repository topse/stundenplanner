import 'dart:async';
import 'dart:math' as math;

import 'package:dart_couch/dart_couch.dart';
import 'package:dart_couch_widgets/dart_couch_widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/db/stundenplanner_migration.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/screens/wall/wall_screen.dart';
import 'package:stundenplanner/wall/app_events.dart';
import 'package:stundenplanner/wall/cell_key.dart';
import 'package:stundenplanner/wall/column_anchor.dart';
import 'package:stundenplanner/wall/preplan_model.dart';
import 'package:stundenplanner/wall/timetable_data_model.dart';
import 'package:watch_it/watch_it.dart';

import 'test_log.dart';

/// Geometry constants — must match the private `_cell*` consts in
/// `wall_screen.dart`. Used to size the test surface so the whole wall fits
/// at scale 1.0 (the [WallViewport] auto-fits to the viewport height; an
/// exact-fit surface keeps the wall at 1:1 so cell coordinates are stable).
const double kCellWidth = 120.0;
const double kCellHeight = 60.0;
const double kLeadingWidth = 56.0;
const double kHeaderHeight = 44.0;
const double kDayDivider = 4.0;
const double kSlotDivider = 0.5;

/// Bundle returned by [pumpWall]; holds the seeded server/db/model so a test
/// can read `model.stundeById(...)` for state assertions and run the DB
/// consistency check. Call [dispose] in `tearDown` (or rely on the
/// auto-registered tear-down).
class WallHarness {
  WallHarness._(
    this.dir,
    this.server,
    this.db,
    this.model,
    this.preplan,
    this._changesCtrl,
    this._preplanChangesCtrl, {
    required this.klassenContentWidth,
    required this.wallTopOffset,
    required this.surfaceSize,
  });

  final Directory dir;
  final LocalDartCouchServer server;
  final DartCouchDb db;
  final TimetableDataModel model;
  final PreplanModel preplan;
  final StreamController<ChangeEntry> _changesCtrl;
  final StreamController<ChangeEntry> _preplanChangesCtrl;

  /// Width (logical px, scale 1.0) of the leading + klasse columns in the
  /// default Klassen preset. Everything to the right of this up to
  /// [surfaceSize].width is wall whitespace (the outside / trash drop zone).
  final double klassenContentWidth;

  /// Vertical offset of the wall's top edge (the toolbar strip sits above it).
  final double wallTopOffset;

  final Size surfaceSize;

  /// A point in the wall's empty whitespace, to the right of the columns —
  /// the outside-drop ("trash") target.
  Offset get outsidePoint => Offset(
        klassenContentWidth + (surfaceSize.width - klassenContentWidth) / 2,
        wallTopOffset + kHeaderHeight + kCellHeight,
      );

  bool _disposed = false;

  /// Push a remote change into the model (mirrors the model unit-test harness).
  /// Only needed by cross-editor / reconciliation cases.
  void pushChange(ChangeEntry entry) => _changesCtrl.add(entry);

  /// Runs the on-disk DB consistency check (TESTPLAN general rule 3). Wrapped
  /// in [WidgetTester.runAsync] because the checker queries the DB (real I/O,
  /// which doesn't progress on bare awaits inside `testWidgets`); the same
  /// real-loop pump flushes any still-pending optimistic write from a drag.
  Future<void> assertDbConsistent(WidgetTester tester) =>
      tester.runAsync(
        () async => const SanityChecker().runAll(await SanitySnapshot.fromDb(db)),
      );

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    // Drain in-flight fire-and-forget async (optimistic `_db.put`s and the
    // post-write `_sanityChecker.runAll()`) against the still-live db before
    // tearing it down. Otherwise such a future can resolve *after* dispose and
    // query a closed db, surfacing as a leaked unhandled error that flakily
    // fails an unrelated later test under parallel load. (dispose() runs inside
    // the tear-down's `runAsync`, so this delay advances the real event loop.)
    await Future<void>.delayed(const Duration(milliseconds: 80));
    // Plain START/OK checkpoints around each awaited step — no try/catch, no
    // timeout. If a step blocks (e.g. an in-flight DB write parked in the
    // fake-async zone holding a lock — drain it in the test with
    // [settleDbWrites]), the missing OK pins the exact step; masking it with a
    // timeout would only hide the real cause.
    Future<void> step(String name, Future<void> Function() body) async {
      testLog('dispose ▸ START $name');
      await body();
      testLog('dispose ▸ OK    $name');
    }

    // Run the on-disk consistency check after EVERY widget test (TESTPLAN
    // general rule 3) — uniform, so a corrupting gesture fails its own test
    // even when the test body didn't call `assertDbConsistent` itself. No-op
    // when `SanityChecker.enabled` is false. The drain above committed the
    // last optimistic write first.
    await step(
      'SanityChecker.runAll',
      () async => const SanityChecker().runAll(await SanitySnapshot.fromDb(db)),
    );
    // Dispose preplan before the wall model — it listens to the model's
    // stundenRevision and must remove that listener first.
    preplan.dispose();
    model.dispose();
    await step('changesCtrl.close', () => _changesCtrl.close());
    await step('preplanChangesCtrl.close', () => _preplanChangesCtrl.close());
    await step('server.dispose', () => server.dispose());
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    if (di.isRegistered<DartCouchDb>()) di.unregister<DartCouchDb>();
    if (di.isRegistered<DartCouchServer>()) di.unregister<DartCouchServer>();
    if (di.isRegistered<AppEvents>()) di.unregister<AppEvents>();
  }
}

/// Registers DI, seeds a [LocalDartCouchServer], builds + `init()`s a
/// [TimetableDataModel], sizes the test surface, and pumps
/// `WallScreen.withModel(model)` inside a `MaterialApp` (so the drag-feedback
/// `Overlay` exists). Returns a [WallHarness]; a tear-down disposing it is
/// auto-registered.
///
/// The surface is sized to fit the whole wall at scale 1.0 — every cell is
/// on-screen and hit-testable, and `getCenter(cellFinder(...))` returns a
/// 1:1 global coordinate.
Future<WallHarness> pumpWall(
  WidgetTester tester, {
  List<Klasse> klassen = const [],
  List<Lehrer> lehrer = const [],
  List<Fach> faecher = const [],
  List<Raum> raeume = const [],
  List<Stunde> stunden = const [],
  List<AttributeCategory> attributeCategories = const [],
  List<Attribute> attributes = const [],
  List<PreplanBlueprint> blueprints = const [],
  int slotsPerDay = 4,
  bool includeSaturday = false,
}) async {
  DartCouchDb.ensureInitialized();
  initializeMappers();

  await di.reset();
  di.registerSingleton<AppEvents>(AppEvents());

  final dir = Directory(
    p.join(
      Directory.systemTemp.path,
      'sp_wall_widget_${DateTime.now().microsecondsSinceEpoch}',
    ),
  );
  // Inject a never-emitting changes stream so the model does NOT subscribe to
  // the live *continuous* `db.changes()` feed (that feed keeps the async loop
  // busy). Optimistic writes update the UI before any feed echo anyway.
  final changesCtrl = StreamController<ChangeEntry>.broadcast();
  // Same for the PreplanModel — inject a controlled stream so it doesn't open
  // the real continuous feed (which would leak a timer under the fake clock).
  final preplanChangesCtrl = StreamController<ChangeEntry>.broadcast();

  // `LocalDartCouchServer` does real file I/O. In `testWidgets` real async
  // does NOT progress on bare awaits (the binding controls the clock), so the
  // server boot + seeding + `model.init()` must run inside `runAsync`, which
  // pumps the real event loop. Pumping widgets must then happen OUTSIDE.
  final boot = await tester.runAsync(() async {
    final server =
        LocalDartCouchServer(dir, migration: StundenplannerMigration());
    var existing = await server.db('testdb');
    if (existing == null) {
      await server.createDatabase('testdb');
      existing = await server.db('testdb');
    }
    final db = existing!;

    for (final k in klassen) {
      await db.put(k);
    }
    for (final l in lehrer) {
      await db.put(l);
    }
    for (final f in faecher) {
      await db.put(f);
    }
    for (final r in raeume) {
      await db.put(r);
    }
    for (final c in attributeCategories) {
      await db.put(c);
    }
    for (final a in attributes) {
      await db.put(a);
    }
    for (final s in stunden) {
      await db.put(s);
    }
    for (final b in blueprints) {
      await db.put(b);
    }
    await db.put(
      ProjectSettings(
        schoolYear: '2026/27',
        slotsPerDay: slotsPerDay,
        includeSaturday: includeSaturday,
      ),
    );

    final model = TimetableDataModel(db: db, testChanges: changesCtrl.stream);
    await model.init();
    final preplan = PreplanModel(
      db: db,
      wall: model,
      testChanges: preplanChangesCtrl.stream,
    );
    await preplan.init();
    return (server, db, model, preplan);
  });
  final (server, db, model, preplan) = boot!;

  di.registerSingleton<DartCouchDb>(db);
  di.registerSingleton<DartCouchServer>(server);

  // Size the surface to fit the whole wall at scale 1.0. The viewport
  // auto-fits to its height; making it exactly header+body keeps scale at 1.0
  // so cell coordinates are 1:1. Width is sized for the widest preset so a
  // preset switch doesn't push columns off-screen.
  final numDays = includeSaturday ? 6 : 5;
  final numSlots = slotsPerDay;
  final bodyHeight = numDays * numSlots * kCellHeight +
      numDays * (kDayDivider + (numSlots - 1) * kSlotDivider);
  final maxCols = [klassen.length, lehrer.length, raeume.length]
      .fold<int>(0, math.max);
  final contentWidth = kLeadingWidth + maxCols * kCellWidth;
  final klassenContentWidth = kLeadingWidth + klassen.length * kCellWidth;
  // Wide enough for the toolbar strip (~600 px) plus the widest preset, with
  // whitespace to the right of the Klassen columns for outside-drop tests.
  final surfaceWidth =
      math.max(contentWidth + 200.0, math.max(klassenContentWidth + 160.0, 820.0));
  final surfaceHeight = kHeaderHeight + bodyHeight + _kToolbarStripHeight;
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(surfaceWidth, surfaceHeight);

  final harness = WallHarness._(
    dir,
    server,
    db,
    model,
    preplan,
    changesCtrl,
    preplanChangesCtrl,
    klassenContentWidth: klassenContentWidth,
    wallTopOffset: _kToolbarStripHeight,
    surfaceSize: Size(surfaceWidth, surfaceHeight),
  );
  // Tear-downs run LIFO, so register in the order [dispose, view.reset,
  // unmount] to EXECUTE [unmount, view.reset, dispose]. The wall must unmount
  // *first* — `_WallBodyState.dispose` reads `di<AppEvents>()` and the model,
  // both of which `harness.dispose` tears down. Disposing before the unmount
  // (the default framework unmount runs after addTearDown) throws
  // "AppEvents not registered" / "used after dispose".
  addTearDown(() => tester.runAsync(harness.dispose));
  addTearDown(tester.view.reset);
  addTearDown(() async => tester.pumpWidget(const SizedBox.shrink()));

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        // Mount the wall's AppBar-toolbar portal in a scrollable strip above
        // the wall so tests can switch presets / toggle the sidebar / conflict
        // mode by tooltip (the real app renders it in the AppBar actions).
        body: Column(
          children: [
            SizedBox(
              height: _kToolbarStripHeight,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                // `wallAppBarToolbar` is a dart_couch DcValueNotifier, so use
                // the matching builder (same as the real WallShell AppBar).
                child: DcValueListenableBuilder<Widget?>(
                  valueListenable: di<AppEvents>().wallAppBarToolbar,
                  builder: (_, toolbar, _) =>
                      toolbar ?? const SizedBox.shrink(),
                ),
              ),
            ),
            Expanded(child: WallScreen.withModel(model, testPreplan: preplan)),
          ],
        ),
      ),
    ),
  );
  await settleWall(tester);
  return harness;
}

/// Height reserved for the toolbar portal strip above the wall.
const double _kToolbarStripHeight = 48.0;

/// Open the Pre-Plan (Vorplanung) matrix dialog the same way the real
/// WallShell 3-dot menu does — by invoking the `AppEvents.openPreplanMatrix`
/// portal `_WallBody` publishes (the harness doesn't mount the WallShell menu).
Future<void> openPreplanMatrix(WidgetTester tester, {int frames = 20}) async {
  di<AppEvents>().openPreplanMatrix.value!.call();
  await settleWall(tester, frames: frames);
}

/// Tap a wall-toolbar button by its tooltip (e.g. 'Lehrer-Ansicht',
/// 'Lehrkräfte-Seitenleiste', 'Konflikt-Modus · …'). Settles afterwards.
Future<void> tapToolbar(WidgetTester tester, String tooltip) async {
  final finder = find.byTooltip(tooltip);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await settleWall(tester);
}

/// Tap [finder] INSIDE `runAsync` so any optimistic DB write its handler kicks
/// off (e.g. Koppeln) starts and completes on the real event loop — same
/// reason as [endDrag]. Use for taps whose handler writes to the DB; plain
/// `tester.tap` is fine for selection / toggle taps that only set notifiers.
Future<void> tapAsync(WidgetTester tester, Finder finder) async {
  await tester.runAsync(() async {
    await tester.tap(finder);
    await Future<void>.delayed(const Duration(milliseconds: 80));
  });
  await settleWall(tester);
}

/// Send a key event INSIDE `runAsync` so a write its handler triggers (e.g.
/// Delete → optimistic delete) runs on the real event loop.
Future<void> sendKeyAsync(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.runAsync(() async {
    await tester.sendKeyEvent(key);
    await Future<void>.delayed(const Duration(milliseconds: 80));
  });
  await settleWall(tester);
}

/// Bounded settle for the *idle* wall (no pending DB writes). `pumpAndSettle`
/// is avoided as a matter of policy — drag/hover states pulse continuously —
/// so settling is always a fixed number of frames.
Future<void> settleWall(WidgetTester tester, {int frames = 6}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

// ── Finders ──────────────────────────────────────────────────────────────

/// Finds a cell (empty, occupied single, or collapsed-run anchor) by its
/// [CellKey]. Backed by the `ValueKey(CellKey(...))` added to `_CellView` /
/// the multi-slot `_PlaettchenCell`.
Finder cellFinder(CellKey key) => find.byKey(ValueKey(key));

/// Convenience for a klasse-anchored cell.
Finder klasseCell(String klasseId, int day, int slot) =>
    cellFinder(CellKey(klasseId, day, slot));

Finder lehrerCell(String lehrerId, int day, int slot) =>
    cellFinder(CellKey.of(LehrerAnchor(lehrerId), day, slot));

Finder raumCell(String raumId, int day, int slot) =>
    cellFinder(CellKey.of(RaumAnchor(raumId), day, slot));

/// Finds a single teacher's Plättchen body by stunde id (backed by the
/// `ValueKey('plaettchen:<id>')` on each teacher MouseRegion).
Finder plaettchenFinder(String stundeId) =>
    find.byKey(ValueKey('plaettchen:$stundeId'));

// ── Drag driving ───────────────────────────────────────────────────────────

/// Begins a mouse drag from [from], crosses the 4 px slop, and hovers the
/// drop point (the center of [to], or [toLocation] for a stripe sub-zone),
/// leaving the gesture **mid-drag** so the caller can assert affordances.
///
/// The caller MUST finish the gesture with [endDrag] (which releases the
/// pointer and any held modifier keys). Modifiers are pressed here, before
/// pointer-down, because the wall captures `copyMode` / split at drag pickup.
Future<TestGesture> beginDrag(
  WidgetTester tester,
  Finder from, {
  Finder? to,
  Offset? toLocation,
  bool copy = false,
  bool expand = false,
}) async {
  assert(to != null || toLocation != null, 'need a drop point');
  if (copy) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (expand) await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
  final start = tester.getCenter(from);
  // Touch — the wall's intended drag path: touch pointer-down does NOT arm a
  // session; crossing the 4 px slop fires `onDragStarted` (builds + locks the
  // session, capturing copy/expand) and the replayed first `onDragUpdate`
  // publishes it so drop zones/markers render.
  final g = await tester.startGesture(start, kind: PointerDeviceKind.touch);
  await tester.pump();
  // Cross the slop in one move so the recognizer accepts; the replayed first
  // `onDragUpdate` publishes the session.
  await g.moveBy(const Offset(12, 0));
  await tester.pump();
  // Sweep to the drop point in steps rather than one jump. A single
  // `moveTo` keeps the hit-tested drop-target list constant when source and
  // target resolve to the same target (e.g. a cell → the outside zone), and
  // Flutter's `_DragAvatar` only re-runs `onWillAccept` when that list
  // *changes* (`listsMatch`). The very first `onWillAccept` ran at drag-start
  // with the session not yet published (touch publishes on the first
  // `onDragUpdate`, after the avatar's first hit-test), so without crossing
  // intermediate cells the target would stay rejected. Sweeping mimics a real
  // drag and re-evaluates acceptance with the session live.
  final sweepStart = start + const Offset(12, 0);
  final end = toLocation ?? tester.getCenter(to!);
  const steps = 8;
  for (var i = 1; i <= steps; i++) {
    await g.moveTo(Offset.lerp(sweepStart, end, i / steps)!);
    await tester.pump();
  }
  return g;
}

/// Releases [g] (committing the drop under the pointer) and lets the wall
/// settle. Releases any modifier keys held for the drag.
Future<void> endDrag(
  WidgetTester tester,
  TestGesture g, {
  bool copy = false,
  bool expand = false,
}) async {
  // Release the pointer INSIDE `runAsync` so the drop's `onAccept` → optimistic
  // `_db.put` (real file I/O) starts and completes on the real event loop. If
  // the drop fired during a normal `pump` the write would stall in the test's
  // fake-async zone and the optimistic apply would later be reverted by the
  // model's fail-safe reload. The trailing delay lets the put + canonical
  // replace finish before we pump the resulting repaint.
  await tester.runAsync(() async {
    await g.up();
    await Future<void>.delayed(const Duration(milliseconds: 80));
  });
  await settleWall(tester);
  if (copy) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  if (expand) await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
}

/// Full drag + drop from [from] to [to] (or [toLocation]). Convenience for
/// cases that don't need to assert mid-drag.
Future<void> dragPlaettchen(
  WidgetTester tester,
  Finder from, {
  Finder? to,
  Offset? toLocation,
  bool copy = false,
  bool expand = false,
}) async {
  final g = await beginDrag(
    tester,
    from,
    to: to,
    toLocation: toLocation,
    copy: copy,
    expand: expand,
  );
  await endDrag(tester, g, copy: copy, expand: expand);
}

/// Asserts the cell found by [cell] is rendered **greyed** (`Opacity(0.35)`) —
/// the wall's "this drop is rejected here" signal. Call mid-drag (after
/// [beginDrag]) on a blocked target: it proves the drag actually engaged *and*
/// was correctly rejected, so the paired no-op assertion can't pass vacuously.
void expectGreyed(WidgetTester tester, Finder cell) {
  final greyed = find.descendant(
    of: cell,
    matching: find.byWidgetPredicate(
      (w) => w is Opacity && (w.opacity - 0.35).abs() < 0.001,
    ),
  );
  expect(greyed, findsWidgets,
      reason: 'blocked target should render greyed (Opacity 0.35) mid-drag');
}

/// Center of the [index]-th of [count] equal-width drop-stripe zones inside
/// the cell found by [cell]. Stripe order is left→right as built by
/// `_DropStripes` / `_CollapsedDropStripes` (typically swap, replace, als-2.).
Offset stripeCenter(
  WidgetTester tester,
  Finder cell,
  int index,
  int count,
) {
  final r = tester.getRect(cell);
  final dx = r.left + r.width * (index + 0.5) / count;
  return Offset(dx, r.center.dy);
}
