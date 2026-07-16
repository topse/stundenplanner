import 'dart:async';
import 'dart:math';

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:watch_it/watch_it.dart';

import '../../db/repositories/plan_preset_repository.dart';
import '../../db/repositories/project_settings_repository.dart';
import '../../db/repositories/raum_repository.dart';
import '../../db/server_helpers.dart';
import '../../db/user_settings_service.dart';
import '../../models/models.dart';
import '../../planner/solver/soft_constraints.dart' show solutionScore;
import '../admin/klassen_screen.dart';
import '../admin/lehrer_screen.dart';
import '../admin/raeume_screen.dart';
import 'clear_plan_dialog.dart';
import '../../wall/app_events.dart';
import '../../wall/cell_key.dart';
import '../../wall/cell_run.dart';
import '../../wall/cell_state.dart';
import '../../wall/column_anchor.dart';
import '../../wall/drag_drop_handler.dart';
import '../../wall/drag_session.dart';
import '../../wall/drag_validation.dart';
import '../../wall/plan_preview.dart';
import '../../wall/remote_change.dart';
import '../../wall/preplan_model.dart';
import '../../wall/short_id.dart';
import '../../wall/timetable_data_model.dart';
import '../../wall/wall_filter.dart';
import '../../widgets/attribute_picker.dart';
import '../../widgets/class_sidebar.dart';
import '../../widgets/color_picker.dart';
import '../../widgets/lehrer_sidebar.dart';
import '../../widgets/planner_sidebar.dart';
import '../../widgets/preplan_matrix_dialog.dart';
import '../../widgets/responsive_draggable.dart';
import '../../widgets/teacher_picker.dart';
import '../../widgets/wall_filter_bar.dart';
import '../../widgets/wall_toolbar.dart';
import '../../widgets/wall_viewport.dart';

part '_empty_wall.dart';
part '_grid_body.dart';
part '_cell_view.dart';
part '_single_cell.dart';
part '_plaettchen_cell.dart';
part '_plaettchen_shared.dart';
part '_drop_ui.dart';
part '_member_zoom_overlay.dart';
part '_klasse_dialogs.dart';
part '_collision_visual.dart';
part '_outside_drop_zone.dart';
part '_plan_preview_ui.dart';

final _wallLog = Logger('WallScreen');

const _cellWidth = 120.0;
const _cellHeight = 60.0;
const _leadingWidth = 56.0;
const _headerHeight = 44.0;
const _dayDividerWidth = 4.0; // top border of the first row of each day
const _slotDividerWidth = 0.5; // top border of every other slot row
const _cellHorizontalPadding = 2.0; // horizontal-only padding on cell content

/// Overlay height for a multi-slot drop-stripe overlay spanning [slotCount]
/// consecutive cells — N cells of body plus (N-1) slot-divider lines so
/// the overlay reaches the bottom edge of the last covered cell. Used by
/// the OverflowBox(topCenter) inside the anchor cell and
/// OverflowBox(bottomCenter) inside each mirror cell to render their
/// children over the same absolute Y range.
double collapsedRunOverlayHeight(int slotCount) =>
    slotCount * _cellHeight + (slotCount - 1) * _slotDividerWidth;

const _weekdayLabels = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa'];

class WallScreen extends StatefulWidget {
  const WallScreen({super.key})
      : testModel = null,
        testPreplan = null;

  /// Test-only: inject a pre-seeded, already-`init()`ed [TimetableDataModel]
  /// and skip the async bootstrap (ensureExists / username lookup / spinner),
  /// which removes most widget-test timing flakiness. The caller owns the
  /// model's lifetime — this screen will not dispose an injected model.
  ///
  /// [testPreplan] optionally injects an already-`init()`ed [PreplanModel]
  /// (built with a controlled `testChanges` stream) so widget tests don't open
  /// the real continuous changes feed. The caller owns its lifetime too.
  @visibleForTesting
  const WallScreen.withModel(
    TimetableDataModel this.testModel, {
    super.key,
    this.testPreplan,
  });

  /// Non-null only in tests (see [WallScreen.withModel]).
  final TimetableDataModel? testModel;
  final PreplanModel? testPreplan;

  @override
  State<WallScreen> createState() => _WallScreenState();
}

class _WallScreenState extends State<WallScreen> {
  TimetableDataModel? _model;

  /// The per-user settings service we created + registered in `di` (non-test
  /// path only). Disposed + unregistered on unmount.
  UserSettingsService? _userSettingsService;
  StreamSubscription<dynamic>? _overwrittenSub;
  StreamSubscription<void>? _fatalReloadSub;
  Object? _initError;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    try {
      // Test-only injection: adopt a pre-seeded, already-init()ed model and
      // skip the async bootstrap. The test owns the injected model's lifetime.
      final injected = widget.testModel;
      final TimetableDataModel model;
      if (injected != null) {
        model = injected;
      } else {
        final db = di<DartCouchDb>();
        await ProjectSettingsRepository(db).ensureExists();
        // Per-user settings (wall layout + Planer + matrix) live in one
        // live-synced doc behind [UserSettingsService], registered in `di`
        // before the model's init so it (and the matrix/planner) can grab it.
        // Anonymous sessions get no service → alphabetic default, no persist.
        final server = di<DartCouchServer>();
        final username = usernameOf(server);
        if (username != null && username.isNotEmpty) {
          if (di.isRegistered<UserSettingsService>()) {
            di<UserSettingsService>().dispose();
            di.unregister<UserSettingsService>();
          }
          final settings = UserSettingsService(db, username);
          await settings.start();
          di.registerSingleton<UserSettingsService>(settings);
          _userSettingsService = settings;
        }
        model = TimetableDataModel(db: db);
        await model.init();
      }
      if (!mounted) {
        if (injected == null) model.dispose();
        return;
      }
      _overwrittenSub = model.overwrittenRemotely.listen((event) {
        di<AppEvents>().show(
          'Deine Ã„nderung wurde durch eine andere Benutzerin Ã¼berschrieben.',
        );
      });
      _fatalReloadSub = model.fatalReloads.listen((_) {
        di<AppEvents>().show(
          'Speichern fehlgeschlagen - Wand wurde neu geladen.',
        );
      });
      setState(() => _model = model);
    } catch (e, st) {
      _wallLog.severe('WallScreen.bootstrap failed', e, st);
      if (mounted) setState(() => _initError = e);
    }
  }

  @override
  void dispose() {
    _overwrittenSub?.cancel();
    _fatalReloadSub?.cancel();
    // Only dispose a model we created; an injected test model is owned by the
    // test harness, which disposes it in tearDown. Dispose the model *before*
    // the settings service — the model detaches its listener from the
    // service's notifier in its own dispose.
    if (widget.testModel == null) {
      _model?.dispose();
      final service = _userSettingsService;
      if (service != null) {
        if (di.isRegistered<UserSettingsService>() &&
            identical(di<UserSettingsService>(), service)) {
          di.unregister<UserSettingsService>();
        }
        service.dispose();
      }
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_initError != null) {
      return Center(child: Text('Fehler beim Laden: $_initError'));
    }
    final model = _model;
    if (model == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return _WallBody(model: model, testPreplan: widget.testPreplan);
  }
}

class _WallBody extends StatefulWidget {
  const _WallBody({required this.model, this.testPreplan});

  final TimetableDataModel model;

  /// Test-only injected [PreplanModel] (see [WallScreen.withModel]). When
  /// null the body creates and owns its own.
  final PreplanModel? testPreplan;

  @override
  State<_WallBody> createState() => _WallBodyState();
}

class _WallBodyState extends State<_WallBody> {
  final ValueNotifier<DragSession?> _dragSession = ValueNotifier(null);
  // Current zoom scale of the WallViewport. Updated via onScaleChanged so the
  // drag feedback can be sized to match the on-screen cell dimensions.
  final ValueNotifier<double> _wallScale = ValueNotifier<double>(1.0);
  // Selected Stunde IDs (shift-click to toggle). Fuels the Koppeln action bar.
  final ValueNotifier<Set<String>> _selection = ValueNotifier<Set<String>>(
    const {},
  );
  // Non-null while the user hovers a coupled PlÃ¤ttchen â€” every other member
  // of the same group outlines in response.
  final ValueNotifier<String?> _hoveredCouplingGroupId = ValueNotifier<String?>(
    null,
  );
  // Non-empty while the user mouse-hovers a settled Plättchen (no drag).
  // Other Plättchen at the same `(day, slot)` that share teacher or effective
  // room with the hovered stunde (and themselves carry the matching conflict
  // flag) pulse-flash their collision border so the partnership is visible.
  // List shape: `[stundeId]` for a solo Plättchen, all member ids for a
  // collapsed pair cell.
  final ValueNotifier<List<String>?> _hoveredStundeIds =
      ValueNotifier<List<String>?>(null);
  // True while Space is physically held. When the effective expand state is
  // true, every collapsed pair renders expanded so the user sees each
  // individual stunde. The toolbar's _expandSticky toggle is OR'd in via
  // _expandEffective. (Originally bound to ALT, but Windows menu-mode
  // activation swallows every second ALT keydown â€” Space avoids that.)
  final ValueNotifier<bool> _expandHeld = ValueNotifier<bool>(false);
  // True while CTRL is physically held. Drives the live "copy mode" indicator
  // in the toolbar; combined with _copySticky into _copyEffective which is
  // captured at drag start.
  final ValueNotifier<bool> _ctrlHeld = ValueNotifier<bool>(false);
  // True while Shift is physically held. Drives the live "select mode" indicator;
  // combined with _shiftSticky into _shiftEffective.
  final ValueNotifier<bool> _shiftHeld = ValueNotifier<bool>(false);
  // Toolbar toggles — set by tap, persistent until tapped again. Touch users
  // rely on these (no keyboard); desktop users see them light up on hold.
  final ValueNotifier<bool> _copySticky = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _expandSticky = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _shiftSticky = ValueNotifier<bool>(false);
  // Touch-only mode: when on, a short tap on a Plättchen flashes its
  // cross-class conflict partners (via [_hoveredStundeIds], the same signal
  // the mouse-hover partner flash uses) instead of opening the context menu.
  // The flash persists until the next pointer-down on the wall clears it.
  // No keyboard modifier — it exists for touchscreens that can't hover.
  final ValueNotifier<bool> _conflictModeSticky = ValueNotifier<bool>(false);
  // "Fixieren"-Modus (THEMENSPEICHER fixed stunden): when on, a short tap on
  // a Plättchen (mouse AND touch — a plain mouse click is otherwise unused)
  // toggles the cell's `Stunde.fixed` planner lock instead of opening the
  // context menu. Also forces the lock badges visible (see
  // [_lockIconsVisible]). Plain sticky toggle, no keyboard modifier.
  final ValueNotifier<bool> _lockModeSticky = ValueNotifier<bool>(false);
  // True when the Lehrer sidebar panel is shown on the right.
  final ValueNotifier<bool> _sidebarVisible = ValueNotifier<bool>(false);
  // True when the interactive Planer sidebar is shown (the automatic-plan
  // surface; opened from the WallShell 3-dot menu portals).
  final ValueNotifier<bool> _plannerSidebarVisible = ValueNotifier<bool>(false);
  // Non-null = a Klasse is selected and its Pre-Plan sidebar is open. Set by a
  // left-click / tap on a Klasse column header; cleared by the sidebar's X
  // button. When the Lehrer sidebar is also open this one sits to its left.
  final ValueNotifier<String?> _selectedKlasseForSidebar =
      ValueNotifier<String?>(null);
  // Owns the Pre-Plan (Vorplanung) blueprint store. Created in initState and
  // init()'d fire-and-forget; the ClassSidebar listens to its [revision].
  // [_ownsPreplan] is false when a test injects one (the test disposes it).
  late final PreplanModel _preplan;
  bool _ownsPreplan = true;
  // Toggles the attribute badges on every Plättchen. Defaults on per the
  // design spec; the toolbar exposes it.
  final ValueNotifier<bool> _attributesVisible = ValueNotifier<bool>(true);
  // Non-null while a stunde-drag is hovering a drop zone whose drop would
  // conflict with a settled stunde elsewhere. Drives the partner-flash on
  // colliding settled Plättchen in the same (day, slot).
  final ValueNotifier<HoveredDropTarget?> _hoveredDropTarget =
      ValueNotifier<HoveredDropTarget?>(null);
  // Hidden klasse columns temporarily appended to the wall while a coupled /
  // paired drag hovers a valid drop slot, so the planner can see the whole
  // landing row. Transient render-time overlay only — never mutates `_layout`,
  // so the preset/persistence is untouched and the columns vanish on
  // drop/cancel. Driven by [_onHoveredDropTargetChanged]; cleared on drag-end.
  final ValueNotifier<List<ColumnAnchor>> _revealedAnchors =
      ValueNotifier<List<ColumnAnchor>>(const []);
  // Split-mode member-zoom request: a multi-teacher target cell whose members
  // are "zoomed out of the wall" after a hover dwell so the drag can
  // replace/swap ONE of them. Published by the hovered cell's drop
  // affordance; consumed by [_MemberZoomOverlayHost] (a global OverlayEntry —
  // zero wall rebuilds). Cleared on dismissal (leave / drop / drag-end).
  final ValueNotifier<_MemberZoomRequest?> _memberZoom =
      ValueNotifier<_MemberZoomRequest?>(null);
  // Ghost preview of an automatic-plan proposal (plan.md Item 7). Owns the
  // transient preview state + the Anwenden/Abbrechen decision the plan flows
  // await; auto-cancels on remote changes to affected ids/cells. While a
  // preview is active, cell interaction is blocked by
  // [_PlanPreviewPointerGuard] and Esc cancels.
  late final PlanPreviewController _previewController = PlanPreviewController(
    model: widget.model,
    onNotice: (msg) => di<AppEvents>().show(msg),
  );
  // Hidden columns holding previewed cells, appended transiently at the end
  // of the column list while the preview is active — the preview counterpart
  // of [_revealedAnchors] (cosmetic only, `_layout` untouched).
  final ValueNotifier<List<ColumnAnchor>> _previewRevealedAnchors =
      ValueNotifier<List<ColumnAnchor>>(const []);
  // Wall search & filter state. Empty by default — only the toolbar's
  // Filter toggle opens the filter bar that mutates this.
  final ValueNotifier<FilterState> _filter = ValueNotifier<FilterState>(
    const FilterState(),
  );
  // True when the filter bar is shown above the wall (toolbar toggle).
  final ValueNotifier<bool> _filterPanelVisible = ValueNotifier<bool>(false);
  // Authoritative wall column state. Each entry is a [ColumnAnchor]; the
  // wall renders whatever sits in this list, of any kind. The four
  // toolbar buttons replace the list with the all-klassen / all-lehrer /
  // all-räume / custom preset (Phase 5). Phase 2 persists each preset's
  // saved order to a per-user CouchDB doc — Phase 5 adds the Custom
  // preset's mixed-kind list. Defaults to the Klassen preset on every
  // remount (active preset is not persisted per Phase 4 decision).
  final ValueNotifier<List<ColumnAnchor>> _layout =
      ValueNotifier<List<ColumnAnchor>>(const []);
  bool _layoutSeeded = false;

  /// Which toolbar button is currently active. Drives the Custom-only
  /// header menu and the empty-Custom CTA — a Custom layout that
  /// happens to be all-klassen would otherwise be indistinguishable
  /// from the Klassen preset.
  final ValueNotifier<WallPreset> _activePreset =
      ValueNotifier<WallPreset>(WallPreset.klassen);
  // Derived: true when [_filter] has at least one non-empty axis. Fed to
  // the toolbar so the filter button reads "active" even after the user
  // closed the panel, ensuring filters in effect can't go unnoticed.
  late final _FilterActiveListenable _filterActive = _FilterActiveListenable(
    _filter,
  );
  // Effective = sticky-toggle OR keyboard-held. Consumers (drag init,
  // _SlotGroup expansion) read these instead of either source notifier.
  late final _BoolOrListenable _copyEffective = _BoolOrListenable(
    _copySticky,
    _ctrlHeld,
  );
  late final _BoolOrListenable _expandEffective = _BoolOrListenable(
    _expandSticky,
    _expandHeld,
  );
  late final _BoolOrListenable _shiftEffective = _BoolOrListenable(
    _shiftSticky,
    _shiftHeld,
  );
  // Lock badges show while the Planer sidebar is open OR the Fixieren tool is
  // active (spec: the lock is planner context — the wall stays clean
  // otherwise). The flag itself keeps working invisibly either way.
  late final _BoolOrListenable _lockIconsVisible = _BoolOrListenable(
    _lockModeSticky,
    _plannerSidebarVisible,
  );

  // Owns keyboard focus for the wall. Autofocus-on-mount + request-on-tap
  // ensures HardwareKeyboard.addHandler events reach the wall regardless of
  // which area the cursor is over.
  final FocusNode _focusNode = FocusNode(debugLabel: 'wall');

  // Programmatic zoom handle for Ctrl+Plus / Ctrl+Minus shortcuts.
  final WallViewportController _viewportController = WallViewportController();

  // Screen-pixel step for one arrow-key pan press (key-repeat keeps panning).
  static const double _arrowPanStep = 80.0;

  @override
  void initState() {
    super.initState();
    final mountSw = Stopwatch()..start();
    // Seed from current keyboard state in case Space/CTRL are already held
    // when the wall mounts.
    _expandHeld.value = HardwareKeyboard.instance.logicalKeysPressed.contains(
      LogicalKeyboardKey.space,
    );
    _ctrlHeld.value = HardwareKeyboard.instance.isControlPressed;
    _shiftHeld.value = HardwareKeyboard.instance.isShiftPressed;
    HardwareKeyboard.instance.addHandler(_handleModifierKey);
    HardwareKeyboard.instance.addHandler(_handleEditingKey);
    // Pre-Plan store: own changes feed + wall projection. init() is
    // fire-and-forget — the ClassSidebar reacts to [PreplanModel.revision].
    // A test-injected model is already init()ed and owned by the test.
    if (widget.testPreplan case final injected?) {
      _preplan = injected;
      _ownsPreplan = false;
    } else {
      _preplan = PreplanModel(db: di<DartCouchDb>(), wall: widget.model);
      _ownsPreplan = true;
      unawaited(_preplan.init());
    }
    _dragSession.addListener(_onDragSessionChanged);
    _hoveredDropTarget.addListener(_onHoveredDropTargetChanged);
    _conflictModeSticky.addListener(_onConflictModeChanged);
    _previewController.preview.addListener(_onPlanPreviewChanged);
    // Measure first-paint latency from _WallBody mount to first rendered frame.
    // Captures the time the framework spends laying out and painting the wall
    // after the data model is already populated.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final m = widget.model;
      _wallLog.info(
        'wall first frame in ${mountSw.elapsedMilliseconds}ms '
        '(${m.allKlasseAnchors().length} klassen, '
        '${m.allLehrerAnchors().length} lehrer, '
        '${m.allRaumAnchors().length} räume)',
      );
    });
    // Cross-device consistency: when the user's layout doc changes (a
    // remote update from another device, or a local save echo), re-load
    // the *currently active* preset so the visible columns reflect the
    // new saved order. Without this hook the wall renders stale order
    // until the user clicks a toolbar button.
    widget.model.userLayout.addListener(_onUserLayoutChanged);
    // A new (or removed) klasse/lehrer/raum in the admin screens changes the
    // underlying anchor set, not the saved layout. Without re-syncing the
    // active kind-preset here, a freshly created klasse only appears after the
    // user switches view modes. (Custom preset is curated, so `allHybridAnchors`
    // stays put — new anchors deliberately don't auto-appear there.)
    widget.model.klasseOrder.addListener(_onUserLayoutChanged);
    widget.model.lehrerListListenable.addListener(_onUserLayoutChanged);
    widget.model.raumListListenable.addListener(_onUserLayoutChanged);
    // Publish the toolbar widget into the AppEvents portal so
    // [WallShell] can render it inline in `AppBar.actions`, next to
    // the 3-dot overflow menu. The widget captures `this`'s
    // notifiers, so it stays reactive across rebuilds. Deferred to a
    // post-frame callback because the WallShell-side
    // `DcValueListenableBuilder` is an ancestor that already built
    // this frame — mutating the notifier synchronously here would
    // trigger setState during build and crash.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      di<AppEvents>().wallAppBarToolbar.value = _buildAppBarToolbar();
      // Publish the matrix-opener so the WallShell 3-dot menu can launch it.
      di<AppEvents>().openPreplanMatrix.value = _openPreplanMatrix;
      // Publish the planner-sidebar opener — consumed by the Plättchen
      // context menu's rule-from-gesture hand-off (the AppBar toolbar has its
      // own direct toggle).
      di<AppEvents>().openPlanGenerator.value = _openPlanGenerator;
      // Publish the "Plan leeren" opener so the WallShell 3-dot menu can launch
      // it (the dialog needs this wall's model).
      di<AppEvents>().openClearPlan.value = _openClearPlan;
    });
  }

  Widget _buildAppBarToolbar() => WallToolbar(
        canUndo: widget.model.canUndo,
        canRedo: widget.model.canRedo,
        onUndo: widget.model.undo,
        onRedo: widget.model.redo,
        layout: _layout,
        activePreset: _activePreset,
        onKlassenPreset: () => _loadPreset(
          WallPreset.klassen,
          widget.model.allKlasseAnchors(),
        ),
        onLehrerPreset: () => _loadPreset(
          WallPreset.lehrer,
          widget.model.allLehrerAnchors(),
        ),
        onRaumPreset: () => _loadPreset(
          WallPreset.raeume,
          widget.model.allRaumAnchors(),
        ),
        onCustomPreset: () => _loadPreset(
          WallPreset.custom,
          widget.model.allHybridAnchors(),
        ),
        copySticky: _copySticky,
        copyEffective: _copyEffective,
        expandSticky: _expandSticky,
        expandEffective: _expandEffective,
        shiftSticky: _shiftSticky,
        shiftEffective: _shiftEffective,
        conflictMode: _conflictModeSticky,
        lockMode: _lockModeSticky,
        sidebarVisible: _sidebarVisible,
        plannerVisible: _plannerSidebarVisible,
        attributesVisible: _attributesVisible,
        filterPanelVisible: _filterPanelVisible,
        filterActive: _filterActive,
      );

  void _openPreplanMatrix() {
    showDialog<void>(
      context: context,
      builder: (_) => PreplanMatrixDialog(
        model: widget.model,
        preplan: _preplan,
        dragSession: _dragSession,
        filter: _filter,
      ),
    );
  }

  // Opens the interactive Planer sidebar (rule-from-gesture entry point; the
  // toolbar button toggles `_plannerSidebarVisible` directly).
  void _openPlanGenerator() => _plannerSidebarVisible.value = true;

  void _openClearPlan() => showClearPlanDialog(context, widget.model);

  void _onUserLayoutChanged() {
    if (!_layoutSeeded) return;
    final model = widget.model;
    final next = switch (_activePreset.value) {
      WallPreset.klassen => model.allKlasseAnchors(),
      WallPreset.lehrer => model.allLehrerAnchors(),
      WallPreset.raeume => model.allRaumAnchors(),
      WallPreset.custom => model.allHybridAnchors(),
    };
    // Guard against redundant rebuilds: these source notifiers also fire on
    // plain edits (a lehrer rename, a raum colour change) that don't alter the
    // anchor set or its order. Only replace the layout when it actually moved.
    if (!listEquals(next, _layout.value)) {
      _layout.value = next;
    }
  }

  /// Leaving conflict mode clears any pinned tap-flash. The toolbar toggle
  /// is a pointer-down in the AppBar, not on the wall, so the wall-level
  /// pointer-down clear can't catch it — and on touch there's no
  /// `MouseRegion.onExit` to clear the flash either, so it would otherwise
  /// stay stuck on the wall after the mode is switched off.
  void _onConflictModeChanged() {
    if (!_conflictModeSticky.value && _hoveredStundeIds.value != null) {
      _hoveredStundeIds.value = null;
    }
  }

  /// Whether an `EditableText` (any wall/sidebar/dialog text field, e.g. the
  /// Planer chat box) currently owns keyboard focus. The primary-focus
  /// context's widget is the `Focus` that `EditableText` builds, not the
  /// `EditableText` itself, so we check the focus owner *and* its ancestors.
  /// Shared by the modifier- and editing-key handlers so typing keeps its
  /// normal meaning instead of driving the wall.
  bool _isTextInputFocused() {
    final focusCtx = FocusManager.instance.primaryFocus?.context;
    return focusCtx != null &&
        (focusCtx.widget is EditableText ||
            focusCtx.findAncestorWidgetOfExactType<EditableText>() != null);
  }

  bool _handleModifierKey(KeyEvent event) {
    final lk = event.logicalKey;
    if (lk == LogicalKeyboardKey.space) {
      // Don't hijack Space while the user is typing (e.g. the Planer chat) —
      // it would flash the wall into expand/split mode for a frame.
      if (_isTextInputFocused()) return false;
      // Suppress expand toggling during a multi-slot drag (collapsed pair OR
      // coupled run): expanding every collapsed run would unmount the source
      // `_PlaettchenCell` mid-drag and cancel the gesture.
      // `_onDragSessionChanged` re-syncs on drag end.
      final s = _dragSession.value;
      if (s != null && (s.isMultiSlotSource || s.isCoupledRun)) return false;
      final held = HardwareKeyboard.instance.logicalKeysPressed.contains(
        LogicalKeyboardKey.space,
      );
      if (_expandHeld.value != held) _expandHeld.value = held;
    } else if (lk == LogicalKeyboardKey.controlLeft ||
        lk == LogicalKeyboardKey.controlRight) {
      final held = HardwareKeyboard.instance.isControlPressed;
      if (_ctrlHeld.value != held) _ctrlHeld.value = held;
    } else if (lk == LogicalKeyboardKey.shiftLeft ||
        lk == LogicalKeyboardKey.shiftRight) {
      final held = HardwareKeyboard.instance.isShiftPressed;
      if (_shiftHeld.value != held) _shiftHeld.value = held;
    }
    return false;
  }

  void _onDragSessionChanged() {
    final session = _dragSession.value;
    if (session != null) {
      // Drag started — every empty cell + occupied-cell stripe rebuilds with
      // conflict outlines (`wouldConflict` / `wouldRoomConflict` per cell).
      // Measure sync (this notify) vs. first-frame (committed paint) so we can
      // tell whether the felt latency at drag-start is cell-build cost or
      // paint cost. The number scales with the visible-anchor count × slots.
      final sw = Stopwatch()..start();
      final settings = widget.model.projectSettings.value;
      final anchors = _layout.value.length;
      final slotsPerDay = settings?.slotsPerDay ?? 0;
      final numDays = settings == null
          ? 0
          : (settings.includeSaturday ? 6 : 5);
      final cells = anchors * slotsPerDay * numDays;
      final syncMs = sw.elapsedMilliseconds;
      final kind = session.splitCoupled
          ? 'splitCoupled'
          : session.isCoupled
              ? 'coupled'
              : session.isGroup
                  ? 'group'
                  : session.isMultiSlotSource
                      ? 'collapsedPair'
                      : 'solo';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _wallLog.info(
          'drag-start collision setup: sync=${syncMs}ms '
          'frame=${sw.elapsedMilliseconds}ms '
          '($cells cells = $anchors anchors × ${slotsPerDay}s × ${numDays}d, '
          'session=$kind)',
        );
      });
      return;
    }
    // After any drag ends, re-sync expand state from the actual keyboard.
    // During a collapsed-source drag _handleModifierKey suppresses updates,
    // so the user may have pressed/released Space while the drag was active.
    final held = HardwareKeyboard.instance.logicalKeysPressed.contains(
      LogicalKeyboardKey.space,
    );
    if (_expandHeld.value != held) _expandHeld.value = held;
    // Clear stale hover state — DragTarget.onLeave doesn't always fire on
    // drag-end (especially when the drop is accepted at this exact target).
    // Nulling the hover also fires [_onHoveredDropTargetChanged], which clears
    // [_revealedAnchors]; the explicit clear below is a belt-and-suspenders for
    // the case where the hover was already null when the drag ended.
    if (_hoveredDropTarget.value != null) _hoveredDropTarget.value = null;
    if (_revealedAnchors.value.isNotEmpty) {
      _revealedAnchors.value = const [];
    }
    // Member-zoom overlay: normally the overlay's own dragSession listener
    // dismisses it, but clear here too as a safety net so no stale request
    // keeps the source cell's drop zones disabled after the drag is gone.
    if (_memberZoom.value != null) _memberZoom.value = null;
  }

  /// Recompute the transient reveal columns whenever the hovered drop target
  /// changes. A full coupled / paired-blueprint drag over a valid klasse slot
  /// reveals its hidden partner klassen (appended at the end of the column
  /// list) so the planner sees the whole landing row; everything else clears
  /// the reveal. Render-time only — `_layout` is never touched.
  void _onHoveredDropTargetChanged() {
    final session = _dragSession.value;
    final hovered = _hoveredDropTarget.value;
    // No active drag, not hovering a drop slot, or hovering a non-klasse
    // column → nothing to reveal (same-kind only; paired/coupled drops only
    // ever land on klasse cells).
    if (session == null || hovered == null || hovered.anchor is! KlasseAnchor) {
      if (_revealedAnchors.value.isNotEmpty) _revealedAnchors.value = const [];
      return;
    }
    final revealed = revealedAnchorsForHover(
      model: widget.model,
      session: session,
      hoveredTarget: CellKey.of(hovered.anchor, hovered.day, hovered.slot),
      visibleAnchors: _visibleAnchors(_layout.value, _filter.value),
    );
    if (!listEquals(revealed, _revealedAnchors.value)) {
      _revealedAnchors.value = revealed;
    }
  }

  /// Plan-preview transitions (plan.md Item 7): compute the transient reveal
  /// columns for affected-but-hidden anchors, and log setup cost in the same
  /// shape as the drag-start collision log so preview on/off perf can be
  /// spot-checked on large walls.
  void _onPlanPreviewChanged() {
    final preview = _previewController.preview.value;
    if (preview == null) {
      if (_previewRevealedAnchors.value.isNotEmpty) {
        _previewRevealedAnchors.value = const [];
      }
      return;
    }
    final sw = Stopwatch()..start();
    final revealed = previewRevealAnchors(
      preview: preview,
      visibleAnchors: _visibleAnchors(_layout.value, _filter.value),
      nameOf: (a) => switch (a) {
        KlasseAnchor() => widget.model.klasseFor(a.id).value?.name,
        LehrerAnchor() => widget.model.lehrerById(a.id)?.shortName,
        RaumAnchor() => widget.model.raumById(a.id)?.name,
      },
    );
    if (!listEquals(revealed, _previewRevealedAnchors.value)) {
      _previewRevealedAnchors.value = revealed;
    }
    final syncMs = sw.elapsedMilliseconds;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _wallLog.info(
        'plan-preview setup: sync=${syncMs}ms '
        'frame=${sw.elapsedMilliseconds}ms '
        '(${preview.cells.length} affected cells, '
        '${revealed.length} revealed columns, ${preview.summary})',
      );
    });
  }

  /// Esc clears the selection; Delete removes every selected Stunde;
  /// Ctrl+Plus / Ctrl+Minus step the wall zoom around the viewport center.
  /// Skipped while a text input has focus (admin dialogs, klasse-name editor)
  /// so the keys keep their normal text-editing meaning there.
  bool _handleEditingKey(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    final lk = event.logicalKey;
    final isZoomIn = lk == LogicalKeyboardKey.equal ||
        lk == LogicalKeyboardKey.add ||
        lk == LogicalKeyboardKey.numpadAdd;
    final isZoomOut = lk == LogicalKeyboardKey.minus ||
        lk == LogicalKeyboardKey.numpadSubtract;
    // Arrow keys pan the wall — a mouse-free move affordance for touchscreen /
    // notebook setups with no pointer pan available. Key-repeat keeps panning
    // while held.
    final panDelta = switch (lk) {
      LogicalKeyboardKey.arrowLeft => const Offset(_arrowPanStep, 0),
      LogicalKeyboardKey.arrowRight => const Offset(-_arrowPanStep, 0),
      LogicalKeyboardKey.arrowUp => const Offset(0, _arrowPanStep),
      LogicalKeyboardKey.arrowDown => const Offset(0, -_arrowPanStep),
      _ => null,
    };
    final isEditKey = event is KeyDownEvent &&
        (lk == LogicalKeyboardKey.escape ||
            lk == LogicalKeyboardKey.delete);
    // Ctrl+Z = undo, Ctrl+Shift+Z = redo. Key-repeat is allowed so holding the
    // chord keeps stepping through history.
    final isUndoRedo = lk == LogicalKeyboardKey.keyZ &&
        HardwareKeyboard.instance.isControlPressed;
    if (!isZoomIn &&
        !isZoomOut &&
        !isEditKey &&
        !isUndoRedo &&
        panDelta == null) {
      return false;
    }
    // Skip while a text input has focus so Esc/Delete/Ctrl+Z keep their normal
    // text-editing meaning (a plain `is EditableText` check on the focus owner
    // never matched — see [_isTextInputFocused]).
    if (_isTextInputFocused()) return false;
    if (panDelta != null) {
      _viewportController.panBy(panDelta);
      return true;
    }
    // Plan-preview mode owns the editing keys: Esc cancels the preview,
    // Delete/undo/redo are blocked with a visible hint so the wall state can't
    // drift under the ghosts. Pan + zoom stay live (the preview is for
    // *looking* at the proposal).
    if (_previewController.isActive) {
      if (event is KeyDownEvent && lk == LogicalKeyboardKey.escape) {
        _previewController.cancel();
        return true;
      }
      if (isUndoRedo ||
          (event is KeyDownEvent && lk == LogicalKeyboardKey.delete)) {
        di<AppEvents>().show(
          'Plan-Vorschau aktiv — erst „Anwenden" oder „Abbrechen".',
        );
        return true;
      }
    }
    if (isUndoRedo) {
      if (HardwareKeyboard.instance.isShiftPressed) {
        widget.model.redo();
      } else {
        widget.model.undo();
      }
      return true;
    }
    if (isZoomIn || isZoomOut) {
      if (!HardwareKeyboard.instance.isControlPressed) return false;
      if (isZoomIn) {
        _viewportController.zoomIn();
      } else {
        _viewportController.zoomOut();
      }
      return true;
    }
    if (lk == LogicalKeyboardKey.escape) {
      if (_selection.value.isEmpty) return false;
      _selection.value = const {};
      return true;
    }
    if (_selection.value.isEmpty) return false;
    _deleteSelected();
    return true;
  }

  /// Replace the visible layout with [anchors] and remember which toolbar
  /// button drove that change. Wrapping both writes in one method keeps
  /// the active preset and the visible columns from going out of sync —
  /// every toolbar callback routes through here.
  void _loadPreset(WallPreset preset, List<ColumnAnchor> anchors) {
    _activePreset.value = preset;
    _layout.value = anchors;
  }

  /// Open the manage-columns dialog so the user can toggle multiple
  /// anchors on/off in one pass. Returns the dialog's new ordered
  /// layout, or leaves the layout untouched on cancel. Invoked from
  /// the trailing "+ Spalte" header button and from the empty-Custom
  /// CTA — both write through [model.persistHybridLayout] so the
  /// curation replicates across devices.
  ///
  /// Existing columns keep their relative order; newly checked items
  /// append in the order the user checks them; unchecked items are
  /// removed.
  Future<void> _manageCustomLayout(BuildContext context) async {
    final next = await _manageCustomColumns(
      context,
      widget.model,
      current: _layout.value,
    );
    if (next == null) return;
    _layout.value = List<ColumnAnchor>.unmodifiable(next);
    widget.model.persistHybridLayout(_layout.value);
  }

  Future<void> _deleteSelected() async {
    final ids = Set<String>.from(_selection.value);
    _selection.value = const {};
    final model = widget.model;
    final stunden = <Stunde>[
      for (final id in ids) ?model.stundeById(id),
    ];
    if (stunden.isEmpty) return;
    // Coupling-aware + sanity-suppressed across the batch: deleting a coupled
    // member takes its cross-class partner(s) with it (no orphaned group), and
    // the transient 1-member state between partner deletes doesn't trip the
    // consistency check. Per-id locking is handled inside the delete path.
    await model.deleteStundenWithCouplingGroups(stunden);
  }

  @override
  void dispose() {
    // Clear the AppBar portal first so WallShell stops rendering a
    // toolbar that references about-to-be-disposed notifiers.
    di<AppEvents>().wallAppBarToolbar.value = null;
    di<AppEvents>().openPreplanMatrix.value = null;
    di<AppEvents>().openPlanGenerator.value = null;
    di<AppEvents>().openClearPlan.value = null;
    HardwareKeyboard.instance.removeHandler(_handleModifierKey);
    HardwareKeyboard.instance.removeHandler(_handleEditingKey);
    _dragSession.removeListener(_onDragSessionChanged);
    _hoveredDropTarget.removeListener(_onHoveredDropTargetChanged);
    _conflictModeSticky.removeListener(_onConflictModeChanged);
    _previewController.preview.removeListener(_onPlanPreviewChanged);
    _previewController.dispose();
    _previewRevealedAnchors.dispose();
    widget.model.userLayout.removeListener(_onUserLayoutChanged);
    widget.model.klasseOrder.removeListener(_onUserLayoutChanged);
    widget.model.lehrerListListenable.removeListener(_onUserLayoutChanged);
    widget.model.raumListListenable.removeListener(_onUserLayoutChanged);
    if (_ownsPreplan) _preplan.dispose();
    _selectedKlasseForSidebar.dispose();
    _dragSession.dispose();
    _selection.dispose();
    _hoveredCouplingGroupId.dispose();
    _hoveredStundeIds.dispose();
    // Effective notifiers listen to the base notifiers â€” dispose them first
    // so they cleanly remove their listeners before the bases go away.
    _copyEffective.dispose();
    _expandEffective.dispose();
    _shiftEffective.dispose();
    _lockIconsVisible.dispose();
    _expandHeld.dispose();
    _ctrlHeld.dispose();
    _shiftHeld.dispose();
    _copySticky.dispose();
    _expandSticky.dispose();
    _shiftSticky.dispose();
    _conflictModeSticky.dispose();
    _lockModeSticky.dispose();
    _sidebarVisible.dispose();
    _plannerSidebarVisible.dispose();
    _attributesVisible.dispose();
    _hoveredDropTarget.dispose();
    _memberZoom.dispose();
    _revealedAnchors.dispose();
    _filterActive.dispose();
    _filter.dispose();
    _filterPanelVisible.dispose();
    _layout.dispose();
    _activePreset.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ProjectSettings?>(
      valueListenable: widget.model.projectSettings,
      builder: (context, settings, _) {
        if (settings == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return ValueListenableBuilder<List<String>>(
          valueListenable: widget.model.klasseOrder,
          builder: (context, allKlasseIds, _) {
            if (allKlasseIds.isEmpty) {
              return _EmptyWall(model: widget.model, settings: settings);
            }
            // Seed the layout once on first frame with the Klassen preset.
            // We can't do this in initState because the model isn't loaded
            // yet there; this gate fires exactly once per wall mount.
            if (!_layoutSeeded) {
              _layoutSeeded = true;
              _loadPreset(
                WallPreset.klassen,
                widget.model.allKlasseAnchors(),
              );
            }
            return ValueListenableBuilder<List<ColumnAnchor>>(
              valueListenable: _layout,
              builder: (context, layout, _) =>
                  ValueListenableBuilder<FilterState>(
              valueListenable: _filter,
              builder: (context, filterState, _) {
                final anchors = _visibleAnchors(layout, filterState);
                final numDays = settings.includeSaturday ? 6 : 5;
                final numSlots = settings.slotsPerDay;
                final ui = _WallUiState(
                  dragSession: _dragSession,
                  selection: _selection,
                  hoveredCouplingGroupId: _hoveredCouplingGroupId,
                  hoveredStundeIds: _hoveredStundeIds,
                  conflictMode: _conflictModeSticky,
                  lockMode: _lockModeSticky,
                  lockIconsVisible: _lockIconsVisible,
                  expandEffective: _expandEffective,
                  copyEffective: _copyEffective,
                  shiftEffective: _shiftEffective,
                  wallScale: _wallScale,
                  attributesVisible: _attributesVisible,
                  hoveredDropTarget: _hoveredDropTarget,
                  memberZoom: _memberZoom,
                  planPreview: _previewController.preview,
                  filter: _filter,
                  layout: _layout,
                  activePreset: _activePreset,
                  numDays: numDays,
                  numSlots: numSlots,
                  selectedKlasseForSidebar: _selectedKlasseForSidebar,
                );
                // Custom mode renders a trailing "+ Spalte" button in the
                // header row; reserve a cell-width for it in the viewport's
                // content area so the Row can lay out without overflowing
                // (it's _activePreset.value because [_loadPreset] always
                // writes both notifiers together — when _layout fires this
                // builder, the preset is already current).
                final isCustom = _activePreset.value == WallPreset.custom;
                final bodyHeight =
                    numDays * numSlots * _cellHeight +
                    numDays *
                        (_dayDividerWidth + (numSlots - 1) * _slotDividerWidth);
                return Focus(
                  focusNode: _focusNode,
                  autofocus: true,
                  child: Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: (event) {
                      if (!_focusNode.hasFocus) _focusNode.requestFocus();
                      // Conflict-mode tap-flash persists after the tap; any
                      // further touch interaction (pan, zoom, a new tap, the
                      // start of a drag) begins with a pointer-down, so clear
                      // the flash here. A new conflict-mode tap re-publishes
                      // on tap-up, so this clear-then-set keeps the flash
                      // showing exactly one tapped Plättchen at a time.
                      // Touch-only: on mouse the flash is owned by hover
                      // (set on enter / cleared on exit) and a click must
                      // not wipe it.
                      if (_conflictModeSticky.value &&
                          event.kind == PointerDeviceKind.touch &&
                          _hoveredStundeIds.value != null) {
                        _hoveredStundeIds.value = null;
                      }
                    },
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _sidebarVisible,
                      builder: (context, sidebarOpen, _) {
                        final grid = Stack(
                          children: [
                            Column(
                              children: [
                                ValueListenableBuilder<bool>(
                                  valueListenable: _filterPanelVisible,
                                  builder: (context, panelOpen, _) {
                                    if (!panelOpen) {
                                      return const SizedBox.shrink();
                                    }
                                    return WallFilterBar(
                                      model: widget.model,
                                      filter: _filter,
                                      activePreset: _activePreset,
                                    );
                                  },
                                ),
                                Expanded(
                                  child: anchors.isEmpty
                                      ? _EmptyWall.noAnchorsInLayout(
                                          context,
                                          onAddColumn: _activePreset.value ==
                                                  WallPreset.custom
                                              ? () =>
                                                  _manageCustomLayout(context)
                                              : null,
                                        )
                                      : ValueListenableBuilder<
                                          List<ColumnAnchor>>(
                                          valueListenable: _revealedAnchors,
                                          builder: (context, dragRevealed, _) =>
                                              ValueListenableBuilder<
                                                  List<ColumnAnchor>>(
                                            valueListenable:
                                                _previewRevealedAnchors,
                                            builder:
                                                (context, previewRevealed, _) {
                                            // Transient reveal columns appended
                                            // at the end so the visible columns
                                            // keep their x-positions (no jump);
                                            // only the content width grows to
                                            // the right. `_layout` is untouched.
                                            // Drag-hover reveal and plan-preview
                                            // reveal never overlap in time (a
                                            // preview blocks drags), so a plain
                                            // concat can't duplicate columns.
                                            final revealed = <ColumnAnchor>[
                                              ...dragRevealed,
                                              ...previewRevealed,
                                            ];
                                            final renderAnchors = revealed
                                                    .isEmpty
                                                ? anchors
                                                : <ColumnAnchor>[
                                                    ...anchors,
                                                    ...revealed,
                                                  ];
                                            final contentWidth = _leadingWidth +
                                                renderAnchors.length *
                                                    _cellWidth +
                                                (isCustom ? _cellWidth : 0);
                                            return _OutsideDropZone(
                                              model: widget.model,
                                              dragSession: _dragSession,
                                              contentWidth: contentWidth,
                                              headerHeight: _headerHeight,
                                              bodyHeight: bodyHeight,
                                              wallScale: _wallScale,
                                              child: WallViewport(
                                                headerHeight: _headerHeight,
                                                contentWidth: contentWidth,
                                                bodyHeight: bodyHeight,
                                                leadingWidth: _leadingWidth,
                                                controller: _viewportController,
                                                onScaleChanged: (s) =>
                                                    _wallScale.value = s,
                                                leading: _LabelsColumn(ui: ui),
                                                header: _HeaderRow(
                                                  model: widget.model,
                                                  anchors: renderAnchors,
                                                  layout: _layout,
                                                  activePreset: _activePreset,
                                                  onAddColumn: () =>
                                                      _manageCustomLayout(
                                                          context),
                                                  onSelectKlasse: (id) =>
                                                      _selectedKlasseForSidebar
                                                          .value = id,
                                                ),
                                                // Guard overlay: while a plan
                                                // preview is active, cell
                                                // interaction is blocked with
                                                // a visible hint (pan/zoom via
                                                // the viewport's own raw
                                                // listeners stay live). Later
                                                // Stack child so the grid
                                                // subtree keeps its element
                                                // identity.
                                                body: Stack(
                                                  clipBehavior: Clip.none,
                                                  children: [
                                                    _GridBody(
                                                      model: widget.model,
                                                      anchors: renderAnchors,
                                                      ui: ui,
                                                    ),
                                                    Positioned.fill(
                                                      child:
                                                          _PlanPreviewPointerGuard(
                                                        preview:
                                                            _previewController
                                                                .preview,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            );
                                            },
                                          ),
                                        ),
                                ),
                              ],
                            ),
                            // Split-mode member-zoom overlay host: renders
                            // nothing in place; inserts/removes the global
                            // OverlayEntry driven by [_WallUiState.memberZoom].
                            _MemberZoomOverlayHost(
                              model: widget.model,
                              ui: ui,
                            ),
                            Positioned(
                              right: 16,
                              bottom: 16,
                              child: _CouplingActionBar(
                                model: widget.model,
                                selection: _selection,
                              ),
                            ),
                            // Floating confirm bar for the plan-preview mode
                            // (plan.md Item 7): counts + Anwenden / Abbrechen.
                            // Hidden (zero-size) when no preview is active.
                            // Fills the wall so the bar can be dragged anywhere
                            // inside it (it self-anchors bottom-centre and
                            // clamps to these bounds).
                            Positioned.fill(
                              child: _PlanPreviewBar(
                                controller: _previewController,
                              ),
                            ),
                          ],
                        );
                        // Always return Row(Expanded(grid), [sidebars?]) so the
                        // WallViewport keeps its Element identity (and its
                        // _scale / _offset state) when a sidebar toggles.
                        // Changing the shape — e.g. returning `grid` bare when
                        // hidden — reparents the viewport and resets the zoom.
                        // The class sidebar sits to the LEFT of the Lehrer
                        // sidebar (spec: new sidebar first, then teacher).
                        return ValueListenableBuilder<bool>(
                          valueListenable: _plannerSidebarVisible,
                          builder: (context, plannerOpen, _) {
                            return ValueListenableBuilder<String?>(
                              valueListenable: _selectedKlasseForSidebar,
                              builder: (context, selectedKlasse, _) {
                                return Row(
                                  children: [
                                    Expanded(child: grid),
                                    if (selectedKlasse != null)
                                      ClassSidebar(
                                        model: widget.model,
                                        preplan: _preplan,
                                        klasseId: selectedKlasse,
                                        dragSession: _dragSession,
                                        filter: _filter,
                                        onClose: () => _selectedKlasseForSidebar
                                            .value = null,
                                      ),
                                    if (sidebarOpen)
                                      LehrerSidebar(
                                        model: widget.model,
                                        dragSession: _dragSession,
                                        filter: _filter,
                                      ),
                                    if (plannerOpen)
                                      PlannerSidebar(
                                        model: widget.model,
                                        preplan: _preplan,
                                        presetRepo: PlanPresetRepository(
                                            di<DartCouchDb>()),
                                        previewController: _previewController,
                                        onClose: () => _plannerSidebarVisible
                                            .value = false,
                                      ),
                                  ],
                                );
                              },
                            );
                          },
                        );
                      },
                    ),
                  ),
                );
              },
              ),
            );
          },
        );
      },
    );
  }

  /// Apply the wall-level [FilterState] to [layout] and return the visible
  /// anchors, preserving order. Each anchor kind has its own hide-axis on
  /// the filter; the other two axes are display-only (dim non-matching
  /// Plättchen — handled by [evaluateFilter] inside `_PlaettchenCell`).
  ///
  /// In hybrid layouts the same filter state applies across kinds — a
  /// klasse-anchor is hidden by the klasse filter, a lehrer-anchor by the
  /// teacher filter, and so on.
  List<ColumnAnchor> _visibleAnchors(
    List<ColumnAnchor> layout,
    FilterState f,
  ) {
    final klasseAllowed = _allowedKlasseIds(layout, f);
    final out = <ColumnAnchor>[];
    for (final a in layout) {
      switch (a) {
        case KlasseAnchor():
          if (klasseAllowed == null || klasseAllowed.contains(a.id)) {
            out.add(a);
          }
        case LehrerAnchor():
          if (f.teacherIds.isEmpty || f.teacherIds.contains(a.id)) {
            out.add(a);
          }
        case RaumAnchor():
          if (f.roomIds.isEmpty || f.roomIds.contains(a.id)) {
            out.add(a);
          }
      }
    }
    return out;
  }

  /// Returns the set of klasse ids allowed by the current filter, or `null`
  /// when no axis restricts klassen. Mirrors the THEMENSPEICHER spec:
  ///   * `klasseIds` empty AND (`!affectedKlassenOnly` OR teachers/rooms
  ///     empty) → no column restriction (returns null).
  ///   * Otherwise → `klasseIds` ∪ (when `affectedKlassenOnly`: the
  ///     klassen referenced by the teacher and room filters).
  Set<String>? _allowedKlasseIds(List<ColumnAnchor> layout, FilterState f) {
    final hasAxisRestriction = f.klasseIds.isNotEmpty ||
        (f.affectedKlassenOnly &&
            (f.teacherIds.isNotEmpty || f.roomIds.isNotEmpty));
    if (!hasAxisRestriction) return null;
    final allowed = <String>{...f.klasseIds};
    if (f.affectedKlassenOnly) {
      for (final t in f.teacherIds) {
        allowed.addAll(widget.model.klassenForTeacher(t));
      }
      for (final r in f.roomIds) {
        allowed.addAll(widget.model.klassenForRoom(r));
      }
    }
    return allowed;
  }
}

/// Bundle of per-build wall-UI state handed down the widget tree.
class _WallUiState {
  const _WallUiState({
    required this.dragSession,
    required this.selection,
    required this.hoveredCouplingGroupId,
    required this.hoveredStundeIds,
    required this.conflictMode,
    required this.lockMode,
    required this.lockIconsVisible,
    required this.expandEffective,
    required this.copyEffective,
    required this.shiftEffective,
    required this.wallScale,
    required this.attributesVisible,
    required this.hoveredDropTarget,
    required this.memberZoom,
    required this.planPreview,
    required this.filter,
    required this.layout,
    required this.activePreset,
    required this.numDays,
    required this.numSlots,
    required this.selectedKlasseForSidebar,
  });

  /// Which toolbar preset currently drives [layout]. The Plättchen context
  /// menu uses this to offer the Custom-only "als Spalte" column toggles.
  final ValueListenable<WallPreset> activePreset;

  /// Klasse whose Pre-Plan sidebar is currently open (null = none). The
  /// matching klasse column draws a full-height class-color selection border.
  final ValueListenable<String?> selectedKlasseForSidebar;

  /// Authoritative wall column list. Plättchen primary/secondary swap,
  /// header rendering, drop validators and filters all read this rather
  /// than a separate "mode" flag. The toolbar's preset buttons replace it
  /// wholesale; per-user persistence (Phase 2 T2-3..T2-5) syncs it.
  final ValueNotifier<List<ColumnAnchor>> layout;

  final ValueNotifier<DragSession?> dragSession;
  final ValueNotifier<Set<String>> selection;
  final ValueNotifier<String?> hoveredCouplingGroupId;

  /// Non-empty while the user mouse-hovers a settled Plättchen (no drag).
  /// Other Plättchen at the same `(day, slot)` that share teacher or
  /// effective room — and themselves carry the matching conflict flag —
  /// pulse-flash to surface the partnership. Mirror of [hoveredDropTarget]
  /// for the static (no-drag) hover case.
  final ValueNotifier<List<String>?> hoveredStundeIds;

  /// Touch-only mode toggle. When true, a short tap on a Plättchen flashes
  /// its cross-class conflict partners (by publishing the tapped teacher's
  /// ids on [hoveredStundeIds] — the same signal mouse hover uses) instead
  /// of opening the context menu. Read by `_PlaettchenCell`'s tap handler.
  final ValueListenable<bool> conflictMode;

  /// "Fixieren"-Modus toggle (toolbar): a short tap on a Plättchen — mouse
  /// *and* touch — toggles the cell's `Stunde.fixed` planner lock. Takes
  /// precedence over [conflictMode] taps (it's an edit action); shift-select
  /// still wins over both.
  final ValueListenable<bool> lockMode;

  /// Whether the lock badges on fixed Plättchen are shown: true while the
  /// Planer sidebar is open OR [lockMode] is active. The `fixed` flag keeps
  /// its effect regardless — this only gates the visual.
  final ValueListenable<bool> lockIconsVisible;

  /// Non-null while a stunde-drag is hovering a drop zone whose drop would
  /// teacher- or room-conflict. Settled Plättchen subscribe and pulse-flash
  /// their own collision border when they sit in the same `(day, slot)` and
  /// are partners of the conflict.
  final ValueNotifier<HoveredDropTarget?> hoveredDropTarget;

  /// Non-null while the split-mode member-zoom overlay is up (a multi-teacher
  /// cell "zoomed out of the wall" so the drag can replace/swap one member).
  /// Set by the hovered cell's drop affordance after [kMemberZoomDwell];
  /// consumed by [_MemberZoomOverlayHost]. The owning cell's whole-cell drop
  /// zones gate on this **per event** ([_DropAffordance.zonesDisabled]) — no
  /// per-cell subscription.
  final ValueNotifier<_MemberZoomRequest?> memberZoom;

  /// Non-null while an automatic-plan proposal is being previewed on the wall
  /// (plan.md Item 7). Cells render ghost overlays from the per-[CellKey]
  /// change map via [_PlanPreviewCellOverlay]; cell interaction is blocked by
  /// [_PlanPreviewPointerGuard] while active.
  final ValueListenable<PlanPreview?> planPreview;

  /// Search & filter state owned by `_WallBody`. Mutated from the filter
  /// bar, the Plättchen context menu (teacher/room toggles), and the
  /// Lehrer-sidebar toggle.
  final ValueNotifier<FilterState> filter;

  /// Toolbar toggle: when false, the bottom-left attribute badges on every
  /// Plättchen are hidden. Defaults true.
  final ValueListenable<bool> attributesVisible;

  /// `expandSticky.value || expandHeld.value`. When true, every collapsed
  /// pair renders expanded.
  final ValueListenable<bool> expandEffective;

  /// `copySticky.value || ctrlHeld.value`. Captured at drag start to set
  /// `DragSession.copyMode`; also drives the toolbar's active state.
  final ValueListenable<bool> copyEffective;

  /// `shiftSticky.value || shiftHeld.value`. When true, tapping a Plättchen
  /// toggles its selection instead of opening the context menu.
  final ValueListenable<bool> shiftEffective;

  /// Current zoom scale of the [WallViewport]. Used to match the drag
  /// feedback size to the visual cell size on screen.
  final ValueNotifier<double> wallScale;

  final int numDays;
  final int numSlots;
}

/// `ValueListenable<bool>` that emits `true` iff at least one filter axis
/// on [_filter] is non-empty. Subscribed by [WallToolbar] so the filter
/// button stays lit while filters are in effect, even after the panel
/// itself is collapsed.
class _FilterActiveListenable extends ChangeNotifier
    implements ValueListenable<bool> {
  _FilterActiveListenable(this._filter) {
    _last = !_filter.value.isEmpty;
    _filter.addListener(_recompute);
  }

  final ValueListenable<FilterState> _filter;
  late bool _last;

  @override
  bool get value => !_filter.value.isEmpty;

  void _recompute() {
    final next = !_filter.value.isEmpty;
    if (next != _last) {
      _last = next;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _filter.removeListener(_recompute);
    super.dispose();
  }
}

/// `ValueListenable<bool>` that emits `a.value || b.value`, notifying when
/// the OR result transitions. Used to combine sticky toolbar toggles with
/// transient keyboard-modifier state into a single source of truth.
class _BoolOrListenable extends ChangeNotifier
    implements ValueListenable<bool> {
  _BoolOrListenable(this._a, this._b) {
    _last = _a.value || _b.value;
    _a.addListener(_recompute);
    _b.addListener(_recompute);
  }

  final ValueListenable<bool> _a;
  final ValueListenable<bool> _b;
  late bool _last;

  @override
  bool get value => _a.value || _b.value;

  void _recompute() {
    final next = _a.value || _b.value;
    if (next != _last) {
      _last = next;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _a.removeListener(_recompute);
    _b.removeListener(_recompute);
    super.dispose();
  }
}
