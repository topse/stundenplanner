import 'dart:async';

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:uuid/uuid.dart';

import 'package:watch_it/watch_it.dart';

import '../db/repositories/fach_repository.dart';
import '../db/repositories/klasse_repository.dart';
import '../db/repositories/lehrer_repository.dart';
import '../db/repositories/project_settings_repository.dart';
import '../db/sanity_checks.dart';
import '../db/user_settings_service.dart';
import '../db/write_conflict.dart';
import '../models/models.dart';
import 'cell_key.dart';
import 'cell_run.dart';
import 'column_anchor.dart';
import 'cell_state.dart';
import 'integrity.dart';
import 'local_rev_tracker.dart';
import 'lock_manager.dart';
import 'overwrite_event.dart';
import 'remote_change.dart';
import 'wall_history.dart';

final _log = Logger('TimetableDataModel');

/// Reactive data model for the timetable wall.
///
/// Owns all in-memory indices, drives per-cell [ValueListenable]s, and
/// distinguishes local from remote writes to avoid self-blink.
///
/// Lifetime: created in WallScreen.initState, disposed in dispose.
class TimetableDataModel {
  TimetableDataModel({
    required DartCouchDb db,
    Stream<ChangeEntry>? testChanges,
    DateTime Function()? clock,
    Duration sanitySettleDelay = const Duration(milliseconds: 750),
  }) : _db = db,
       _testChanges = testChanges,
       _clock = clock ?? DateTime.now,
       _sanitySettleDelay = sanitySettleDelay,
       _klasseRepo = KlasseRepository(db),
       _lehrerRepo = LehrerRepository(db),
       _fachRepo = FachRepository(db),
       _settingsRepo = ProjectSettingsRepository(db);

  final DartCouchDb _db;

  final Stream<ChangeEntry>? _testChanges;
  final DateTime Function() _clock;
  static const _uuid = Uuid();

  // Repositories. Stunde writes bypass StundeRepository entirely — the
  // model builds planned docs from its in-memory indices (which mirror the
  // DB) and calls [_db.put]/[_db.remove] directly so the optimistic-apply
  // step runs before any await.
  final KlasseRepository _klasseRepo;
  final LehrerRepository _lehrerRepo;
  final FachRepository _fachRepo;
  final ProjectSettingsRepository _settingsRepo;

  /// The per-user settings service (wall layout + Planer + matrix), grabbed
  /// from `di` at [init] when registered (a session is active). `null` under
  /// tests / anonymous sessions → no persistence, no live-sync watch (exactly
  /// today's no-username behavior). All layout persistence + cross-device sync
  /// flows through it; the model keeps only an in-memory [_userLayoutDoc]
  /// projection of its layout fields so the wall's preset composition and the
  /// [userLayout] notifier are unchanged.
  UserSettingsService? _userSettings;

  /// In-memory projection of the active user's layout (from [_userSettings]), or
  /// `null` when no session. Read by preset composition (`klassenOrder`, …).
  ///
  /// Wrapped by [_userLayoutNotifier] so the wall re-renders its active preset
  /// on every layout change — local *or* replicated from another device (the
  /// service's live-synced handle drives it).
  UserWallLayout? _userLayoutDoc;
  final ValueNotifier<UserWallLayout?> _userLayoutNotifier =
      ValueNotifier<UserWallLayout?>(null);

  /// Reactive handle on the active user's `UserWallLayout`. Fires on
  /// every confirmed save (local) and on every replicated update
  /// (remote). The wall watches this to re-render its active preset
  /// when the underlying doc changes.
  ValueListenable<UserWallLayout?> get userLayout => _userLayoutNotifier;

  /// Single mutation point for [_userLayoutDoc] so we never forget to
  /// fire the notifier. Use this instead of writing `_userLayoutDoc =
  /// ...` directly.
  void _setUserLayoutDoc(UserWallLayout? doc) {
    _userLayoutDoc = doc;
    _userLayoutNotifier.value = doc;
  }

  /// Re-project the settings service's current layout on any change (a local
  /// write echo *or* a replicated update from another device). This is what
  /// keeps cross-device layout consistency live.
  void _onUserSettingsChanged() {
    final s = _userSettings;
    if (s != null) _applyUserSettings(s.current);
  }

  /// Project the layout fields of [s] into the in-memory [_userLayoutDoc] and
  /// fire [userLayout]. The rest of [UserSettings] (Planer / matrix) is read
  /// on demand via the service; only the layout drives wall re-rendering.
  void _applyUserSettings(UserSettings s) {
    _setUserLayoutDoc(UserWallLayout(
      username: s.username,
      klassenOrder: s.klassenOrder,
      lehrerOrder: s.lehrerOrder,
      raumOrder: s.raumOrder,
      hybridLayout: s.hybridLayout,
    ));
  }

  /// Debounce timer for layout writes. The header drag-reorder may fire
  /// several pointer updates per second; collapse them into one `_db.put`
  /// so we don't thrash the DB with intermediate states.
  Timer? _layoutSaveTimer;

  // Semantic invariant checker (coupling shape, unique teacher per cell, ref
  // validity, day/slot range). Runs over an in-memory [SanitySnapshot] once
  // the change stream has settled — never per batch; see
  // [_scheduleSemanticSanityCheck].
  static const SanityChecker _sanityChecker = SanityChecker();

  // Suppression depth for sanity checks during multi-step ops that
  // temporarily violate invariants (e.g. swap = move A→A', move B→A; the doc
  // collection has duplicate cell positions between the two writes). The
  // scheduled check re-arms instead of running while this is positive.
  int _sanityPauseDepth = 0;

  /// Debounce timer for the semantic sanity check — reset by every batch, so
  /// the check only runs on a state that has stopped moving.
  Timer? _sanitySettleTimer;

  /// How long the change stream must be quiet before the semantic invariants
  /// are considered meaningful. Replication delivers another instance's
  /// transaction in chunks; anything shorter re-introduces the false
  /// positives this debounce exists to avoid.
  final Duration _sanitySettleDelay;

  // ═══════════════════════════════════════════════════════════════════════════
  // Primary indices
  // ═══════════════════════════════════════════════════════════════════════════
  final Map<String, Klasse> _klassenById = {};
  final List<String> _klasseOrderList = []; // sorted klasse ids
  final Map<String, Stunde> _stundenById = {};
  final Map<String, Lehrer> _lehrerById = {};
  final Map<String, Fach> _fachById = {};
  final Map<String, Raum> _raumById = {};
  final Map<String, AttributeCategory> _attributeCategoriesById = {};
  final Map<String, Attribute> _attributesById = {};
  ProjectSettings? _settings;

  // Derived indices
  final Map<CellKey, List<Stunde>> _cells = {};
  final Map<String, Set<String>> _byCouplingGroup = {}; // groupId → stundeIds
  // (teacherId, day, slot) → set of stundeIds booking that teacher there.
  // **Keyed by stunde id, not klasseId** — the index is maintained
  // incrementally (unlike [_raumIndex], which is rebuilt per batch), so its
  // entries must be per-doc. A klasseId set is not: one replicated batch can
  // legitimately hold two live stunden sharing (teacher, day, slot, klasse)
  // — the old doc plus its replacement, e.g. every lesson an applied solver
  // plan re-creates in place — and de-indexing the old one would then drop
  // the entry the new one still needs. Read klassen via
  // [klassenBookingTeacherAt], which maps ids through `_stundenById`.
  final Map<(String, int, int), Set<String>> _conflictIndex = {};
  // (raumId, day, slot) → set of stundeIds with that effective room at that slot
  final Map<(String, int, int), Set<String>> _raumIndex = {};
  final Map<String, Set<CellKey>> _lehrerCells = {}; // lehrerId → cells
  final Map<String, Set<CellKey>> _fachCells = {}; // fachId → cells

  // Effective raumId snapshot per stunde at index time, so [_deindexStunde]
  // can locate the exact raum-anchored cell it was added to even after the
  // stunde's klasse changed its [Klasse.klassenRaumId] in between. Null when
  // neither the stunde nor its klasse had a room.
  final Map<String, String?> _stundeEffectiveRaum = {};

  // ═══════════════════════════════════════════════════════════════════════════
  // Notifiers (read surface)
  // ═══════════════════════════════════════════════════════════════════════════
  final ValueNotifier<ProjectSettings?> _settingsNotifier = ValueNotifier(null);
  final ValueNotifier<List<String>> _klasseOrderNotifier = ValueNotifier(
    const [],
  );
  final Map<String, ValueNotifier<Klasse?>> _klasseNotifiers = {};
  final Map<String, ValueNotifier<Lehrer?>> _lehrerNotifiers = {};
  final Map<String, ValueNotifier<Fach?>> _fachNotifiers = {};
  final Map<String, ValueNotifier<Raum?>> _raumNotifiers = {};
  final Map<String, ValueNotifier<AttributeCategory?>>
  _attributeCategoryNotifiers = {};
  final Map<String, ValueNotifier<Attribute?>> _attributeNotifiers = {};
  final Map<CellKey, ValueNotifier<CellState>> _cellNotifiers = {};

  /// Snapshot of every AttributeCategory sorted by [order]; refreshed whenever
  /// a category is upserted or deleted. The admin dialog and the context-menu
  /// submenu both subscribe.
  final ValueNotifier<List<AttributeCategory>> _attributeCategoryListNotifier =
      ValueNotifier(const []);

  /// Snapshot of every Attribute sorted by `(categoryId, order)`. Same pattern
  /// as [_attributeCategoryListNotifier]; the badge widget and context menu
  /// resolve attribute name+factor from this list (via [attributeFor] for
  /// the per-id reactive variant).
  final ValueNotifier<List<Attribute>> _attributeListNotifier = ValueNotifier(
    const [],
  );

  /// Per-stunde room conflict flag: true when this stunde's effective room
  /// is also used by another stunde in the same day/slot (different Klasse).
  final Map<String, ValueNotifier<bool>> _raumConflictNotifiers = {};

  /// Per-stunde teacher conflict flag: true when this stunde's teacher is
  /// also booked by a different Klasse in the same day/slot. Symmetric to
  /// [_raumConflictNotifiers].
  final Map<String, ValueNotifier<bool>> _teacherConflictNotifiers = {};

  /// Stable UI-only numbering for coupling groups. Group ids are sorted
  /// alphabetically; the first is "1", second "2", etc. Rebuilt on batches
  /// that change the set of known groups.
  final ValueNotifier<Map<String, int>> _couplingGroupNumbersNotifier =
      ValueNotifier(const {});

  /// Snapshot of all Lehrer sorted by shortName. Re-emitted whenever any
  /// Lehrer doc is upserted or deleted — pickers/dialogs subscribe so admin
  /// edits during a dialog become visible immediately.
  final ValueNotifier<List<Lehrer>> _lehrerListNotifier = ValueNotifier(
    const [],
  );

  /// Snapshot of all Fach sorted by shortName. Same pattern as
  /// [_lehrerListNotifier].
  final ValueNotifier<List<Fach>> _fachListNotifier = ValueNotifier(const []);

  /// Snapshot of all Raum sorted by name. Same pattern as
  /// [_lehrerListNotifier]; consumed by the wall filter bar's room picker.
  final ValueNotifier<List<Raum>> _raumListNotifier = ValueNotifier(const []);

  /// Map from lehrerId to the *weighted* sum of stunden currently assigned
  /// to that teacher. A stunde without attributes contributes 1.0; with
  /// attributes it contributes the sum of attribute factors (see
  /// [stundeValue]). Rebuilt whenever stunden or attributes change. Used by
  /// [LehrerSidebar] to display the Stundendifferenz column.
  final ValueNotifier<Map<String, double>> _stundeCountByTeacherNotifier =
      ValueNotifier(const {});

  /// Monotonic counter bumped once per committed batch (and once after
  /// [init]). External observers that derive their own state from the full
  /// stunde set — notably the Pre-Plan [PreplanModel], which projects
  /// stunden into blueprint-shaped occurrences — listen to this instead of
  /// the wall model exposing pre-plan concepts itself.
  final ValueNotifier<int> _stundenRevisionNotifier = ValueNotifier(0);

  /// Per-Klasse occupied-slot count (number of distinct `(day, slot)` cells
  /// holding at least one Stunde). Rebuilt on every batch that touches
  /// stunden. Drives the Klassen-column header counter in Phase 1+.
  final ValueNotifier<Map<String, int>> _stundeCountByKlasseNotifier =
      ValueNotifier(const {});

  /// Per-Raum occupied-slot count (number of distinct `(day, slot)` cells in
  /// which at least one Stunde resolves to this effective room). Same
  /// rebuild trigger as [_stundeCountByKlasseNotifier]; drives the
  /// Räume-column header counter.
  final ValueNotifier<Map<String, int>> _stundeCountByRoomNotifier =
      ValueNotifier(const {});

  // ═══════════════════════════════════════════════════════════════════════════
  // Remote-change stream
  // ═══════════════════════════════════════════════════════════════════════════
  final StreamController<RemoteChange> _remoteChangesCtrl =
      StreamController<RemoteChange>.broadcast();
  final StreamController<OverwriteEvent> _overwrittenCtrl =
      StreamController<OverwriteEvent>.broadcast();
  // Fires once after a fail-safe reload completes (e.g. when an optimistic
  // write rejected and we re-pulled the whole DB into memory). The wall
  // surfaces a SnackBar so the user knows their last action may have been
  // partially lost.
  // Fires when the *settled* state violates a semantic invariant — real
  // corruption, as opposed to the half-arrived remote transaction the
  // debounce filters out. Observable so a host can surface it; the model
  // itself only logs + reports to the zone (see [_verifySemanticInvariants]).
  final StreamController<SanityViolation> _sanityViolationCtrl =
      StreamController<SanityViolation>.broadcast();
  final StreamController<void> _fatalReloadCtrl =
      StreamController<void>.broadcast();

  // ═══════════════════════════════════════════════════════════════════════════
  // Lock state
  // ═══════════════════════════════════════════════════════════════════════════
  late final LockManager _lockManager = LockManager(
    onOverwrite: _overwrittenCtrl.add,
    onReplayEntry: _onChangeEntry,
    isLocalRev: _localRevs.isLocal,
    latestRev: _latestRev,
  );

  // ═══════════════════════════════════════════════════════════════════════════
  // Origin tracking — locally-enrolled revisions inside a TTL window
  // ═══════════════════════════════════════════════════════════════════════════
  late final LocalRevTracker _localRevs = LocalRevTracker(clock: _clock);

  // ═══════════════════════════════════════════════════════════════════════════
  // Undo / redo journal (wall Stunde edits only — admin edits aren't undoable)
  // ═══════════════════════════════════════════════════════════════════════════
  final WallHistory _history = WallHistory();

  // ═══════════════════════════════════════════════════════════════════════════
  // Coalescing
  // ═══════════════════════════════════════════════════════════════════════════
  final List<ChangeEntry> _pendingChanges = [];
  bool _flushScheduled = false;

  StreamSubscription<dynamic>? _changesSub;
  bool _disposed = false;

  /// Non-null while a [_failSafeReload] is running; concurrent requests join
  /// it rather than starting a second, interleaving re-seed.
  Future<void>? _reloadInFlight;

  // ═══════════════════════════════════════════════════════════════════════════
  // Init
  // ═══════════════════════════════════════════════════════════════════════════

  /// Seed indices from the database and start the changes subscription.
  ///
  /// Idempotent: a re-run (the [_failSafeReload] path) detaches the previous
  /// subscription + settings listener and drops every index first, so nothing
  /// is ever seeded on top of a populated index — that would duplicate klasse
  /// columns and double-deliver changes.
  Future<void> init() async {
    final initSw = Stopwatch()..start();
    // 0. Detach whatever a previous run left behind.
    await _changesSub?.cancel();
    _changesSub = null;
    _userSettings?.settings.removeListener(_onUserSettingsChanged);
    _clearIndices();

    // 1. Capture current sequence BEFORE doing view queries so we don't miss
    //    changes that happen during the queries.
    final normalResult = await _db
        .changes(feedmode: FeedMode.normal, since: '0')
        .first;
    final sinceSeq = normalResult.normal!.lastSeq;
    final seqMs = initSw.elapsedMilliseconds;

    // 2. Query views for structured initial data.
    final klassenResult = await _db.query(
      'stundenplanner/klassenByName',
      includeDocs: true,
    );
    final faecherResult = await _db.query(
      'stundenplanner/faecher',
      includeDocs: true,
    );
    final raeumeResult = await _db.query(
      'stundenplanner/raeume',
      includeDocs: true,
    );
    final lehrerResult = await _db.query(
      'stundenplanner/lehrer',
      includeDocs: true,
    );
    final stundenResult = await _db.query(
      'stundenplanner/stundenByKlasse',
      includeDocs: true,
    );
    final attributeCategoriesResult = await _db.query(
      'stundenplanner/attributeCategoriesByOrder',
      includeDocs: true,
    );
    final attributesResult = await _db.query(
      'stundenplanner/attributesByCategory',
      includeDocs: true,
    );
    final settingsDoc = await _db.get(ProjectSettings.singletonId);
    final queryMs = initSw.elapsedMilliseconds - seqMs;

    // 3. Build indices.
    final indexStart = initSw.elapsedMilliseconds;
    if (klassenResult != null) {
      for (final row in klassenResult.rows) {
        if (row.doc is Klasse) _indexKlasse(row.doc as Klasse);
      }
    }
    if (faecherResult != null) {
      for (final row in faecherResult.rows) {
        if (row.doc is Fach) _indexFach(row.doc as Fach);
      }
    }
    if (raeumeResult != null) {
      for (final row in raeumeResult.rows) {
        if (row.doc is Raum) _indexRaum(row.doc as Raum);
      }
    }
    if (lehrerResult != null) {
      for (final row in lehrerResult.rows) {
        if (row.doc is Lehrer) _indexLehrer(row.doc as Lehrer);
      }
    }
    if (stundenResult != null) {
      for (final row in stundenResult.rows) {
        if (row.doc is Stunde) _indexStunde(row.doc as Stunde);
      }
    }
    if (attributeCategoriesResult != null) {
      for (final row in attributeCategoriesResult.rows) {
        if (row.doc is AttributeCategory) {
          _indexAttributeCategory(row.doc as AttributeCategory);
        }
      }
    }
    if (attributesResult != null) {
      for (final row in attributesResult.rows) {
        if (row.doc is Attribute) _indexAttribute(row.doc as Attribute);
      }
    }
    if (settingsDoc is ProjectSettings) {
      _settings = settingsDoc;
    }

    // Grab the per-user settings service (registered at boot when a session
    // exists). It already loaded + folded any legacy docs in its `start()`.
    // Absent (tests / anonymous) → no override, every preset renders
    // alphabetic. We project its layout fields into [_userLayoutDoc] and
    // re-project on every live change (local or replicated from a device).
    _userSettings = di.isRegistered<UserSettingsService>()
        ? di<UserSettingsService>()
        : null;
    final settings = _userSettings;
    if (settings != null) {
      _applyUserSettings(settings.current);
      settings.settings.addListener(_onUserSettingsChanged);
    }
    final indexMs = initSw.elapsedMilliseconds - indexStart;

    // 4. Push initial state to notifiers.
    final notifyStart = initSw.elapsedMilliseconds;
    _settingsNotifier.value = _settings;
    _klasseOrderNotifier.value = List.unmodifiable(_klasseOrderList);
    for (final entry in _klassenById.entries) {
      _klasseNotifierFor(entry.key).value = entry.value;
    }
    for (final entry in _lehrerById.entries) {
      _lehrerNotifierFor(entry.key).value = entry.value;
    }
    for (final entry in _fachById.entries) {
      _fachNotifierFor(entry.key).value = entry.value;
    }
    for (final entry in _raumById.entries) {
      _raumNotifierFor(entry.key).value = entry.value;
    }
    for (final entry in _attributeCategoriesById.entries) {
      _attributeCategoryNotifierFor(entry.key).value = entry.value;
    }
    for (final entry in _attributesById.entries) {
      _attributeNotifierFor(entry.key).value = entry.value;
    }
    _rebuildAllCellNotifiers();
    _rebuildCouplingGroupNumbers();
    _rebuildLehrerList();
    _rebuildFachList();
    _rebuildRaumList();
    _rebuildStundeCountByTeacher();
    _rebuildStundeCountByAnchorCell();
    _rebuildAttributeCategoryList();
    _rebuildAttributeList();
    _recomputeRaumConflicts();
    _recomputeTeacherConflicts();

    final notifyMs = initSw.elapsedMilliseconds - notifyStart;

    // Heal any coupling group that already violates the same-slot / distinct-
    // klasse invariant (legacy data from the swap/replace bug, or an
    // unvalidated couple) before the boot sanity check below would crash on
    // it. No-op when every group is well-formed. Runs again on every
    // _failSafeReload→init so recovery can't loop on the same bad data.
    // Suspended: a boot/recovery heal is not a user gesture and must not land
    // on the undo stack.
    _history.suspend();
    try {
      await _repairInvalidCouplingGroups();
    } finally {
      _history.resume();
    }

    // Pre-render invariant check. Boot is the one moment the state is
    // definitionally settled (everything was read from the DB in one pass),
    // so the semantic tier runs straight away instead of via the debounce.
    // Same policy as at runtime — report, don't brick: this also runs on the
    // [_failSafeReload] path, and throwing here would abort `init` before it
    // starts the changes subscription, leaving a wall that receives nothing.
    final sanityStart = initSw.elapsedMilliseconds;
    _verifySemanticInvariants();
    final sanityMs = initSw.elapsedMilliseconds - sanityStart;
    _log.info(
      'init done in ${initSw.elapsedMilliseconds}ms — '
      'seq=${seqMs}ms, query=${queryMs}ms, index=${indexMs}ms '
      '(${_stundenById.length} stunden, ${_klassenById.length} klassen, '
      '${_lehrerById.length} lehrer, ${_raumById.length} räume), '
      'notify=${notifyMs}ms, sanity=${sanityMs}ms',
    );

    // Signal observers (PreplanModel) that the full stunde set is ready.
    _stundenRevisionNotifier.value++;

    // 5. Start changes subscription.
    if (_testChanges case final testStream?) {
      _changesSub = testStream.listen(_onChangeEntry);
    } else {
      _changesSub = _db
          .changes(
            feedmode: FeedMode.continuous,
            since: sinceSeq,
            includeDocs: true,
          )
          .listen(
            (result) {
              if (result.type == ChangesResultType.continuous &&
                  result.continuous != null) {
                _onChangeEntry(result.continuous!);
              }
            },
            // The feed dying is a connection event, not a data error: on
            // logout the HTTP client closes mid-stream (ClientException
            // "Connection closed while receiving data"), and on a real
            // network loss the HTTP-mode `_HttpNetworkGuard` already forces
            // re-login via connectionState. Log loudly (No Hidden Errors)
            // instead of letting it escape as an unhandled zone exception.
            onError: (Object e, StackTrace st) =>
                _log.warning('continuous changes feed closed with error', e, st),
          );
    }
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // Read surface
  // ═══════════════════════════════════════════════════════════════════════════

  ValueListenable<ProjectSettings?> get projectSettings => _settingsNotifier;
  ValueListenable<List<String>> get klasseOrder => _klasseOrderNotifier;
  Stream<RemoteChange> get remoteChanges => _remoteChangesCtrl.stream;

  /// Stable UI-only numbering for coupling groups: groupId → 1-based integer,
  /// derived from the sorted list of groupIds currently visible. Updates when
  /// the set of groups changes.
  ValueListenable<Map<String, int>> get couplingGroupNumbers =>
      _couplingGroupNumbersNotifier;

  /// Reactive view of every known Lehrer (sorted by shortName). Updates
  /// whenever a Lehrer is added, edited, or deleted — pickers built on top of
  /// this stay in sync with concurrent admin changes.
  ValueListenable<List<Lehrer>> get lehrerListListenable => _lehrerListNotifier;

  /// Reactive view of every known Fach (sorted by shortName). Same pattern
  /// as [lehrerListListenable].
  ValueListenable<List<Fach>> get fachListListenable => _fachListNotifier;

  /// Reactive view of every known Raum (sorted by name). Same pattern as
  /// [lehrerListListenable]; the wall filter bar's room picker subscribes.
  ValueListenable<List<Raum>> get raumListListenable => _raumListNotifier;

  /// Synchronous in-memory snapshot of every known Raum, no copy.
  Iterable<Raum> get allRaeume => _raumById.values;

  /// Synchronous in-memory snapshot of every known Klasse, no copy.
  Iterable<Klasse> get allKlassen => _klassenById.values;

  /// Klasse IDs in which [teacherId] has at least one Stunde.
  Set<String> klassenForTeacher(String teacherId) {
    final cells = _lehrerCells[teacherId];
    if (cells == null || cells.isEmpty) return const {};
    final out = <String>{};
    for (final k in cells) {
      out.add(k.klasseId);
    }
    return out;
  }

  /// Klasse IDs whose effective room is [raumId] in at least one slot.
  /// Includes klassen that inherit the room via [Klasse.klassenRaumId]
  /// (any Stunde with `raumId == null` inherits it), and klassen with at
  /// least one Stunde whose own [Stunde.raumId] equals [raumId].
  Set<String> klassenForRoom(String raumId) {
    final out = <String>{};
    // Klassen whose klassenRaumId is this room AND have at least one Stunde
    // with raumId == null (i.e. actually inherits it).
    final inheritingKlasseIds = <String>{
      for (final k in _klassenById.values)
        if (k.klassenRaumId == raumId) k.id!,
    };
    for (final s in _stundenById.values) {
      if (s.raumId == raumId) {
        out.add(s.klasseId);
      } else if (s.raumId == null && inheritingKlasseIds.contains(s.klasseId)) {
        out.add(s.klasseId);
      }
    }
    return out;
  }

  /// Effective room id of [stunde] = its own [Stunde.raumId] or the
  /// owning klasse's [Klasse.klassenRaumId]. Null when neither is set.
  String? effectiveRoomId(Stunde stunde) {
    if (stunde.raumId != null) return stunde.raumId;
    return _klassenById[stunde.klasseId]?.klassenRaumId;
  }

  /// Reactive view of every known [AttributeCategory] sorted by [order].
  /// The admin dialog and the per-Plättchen context-menu submenu both
  /// subscribe so user edits are visible immediately.
  ValueListenable<List<AttributeCategory>>
  get attributeCategoryListListenable => _attributeCategoryListNotifier;

  /// Reactive view of every known [Attribute] sorted by `(categoryId, order)`.
  ValueListenable<List<Attribute>> get attributeListListenable =>
      _attributeListNotifier;

  /// Reactive single-doc view of an [AttributeCategory]. Lazy: the notifier
  /// is created on first access (same pattern as [klasseFor]).
  ValueListenable<AttributeCategory?> attributeCategoryFor(String id) =>
      _attributeCategoryNotifierFor(id);

  /// Reactive single-doc view of an [Attribute].
  ValueListenable<Attribute?> attributeFor(String id) =>
      _attributeNotifierFor(id);

  /// Synchronous in-memory snapshot. Use [attributeFor] when reactivity is
  /// needed.
  Attribute? attributeById(String id) => _attributesById[id];

  /// Synchronous in-memory snapshot of every known Attribute, no copy.
  Iterable<Attribute> get allAttributes => _attributesById.values;

  /// Synchronous in-memory snapshot of every known AttributeCategory.
  Iterable<AttributeCategory> get allAttributeCategories =>
      _attributeCategoriesById.values;

  /// **Single source of truth** for the weighted teacher-hour value of any
  /// `(attributeIds, klasseId)` pair: `(Σ attribute factors, or 1.0 when the
  /// list is empty) × the owning klasse's lehrerStundenFaktor` (defaults to
  /// 1.0). Every weight in the app — placed stunden ([stundeValue]) and
  /// blueprint members ([PreplanModel.memberWeight]) — routes through here so
  /// the formula can never diverge between the two sides. Unknown attribute ids
  /// are skipped (they shouldn't exist — the sanity check forbids them — but
  /// rendering must not crash if a transient race removes one mid-frame).
  double weightFor(List<String> attributeIds, String klasseId) {
    var base = 0.0;
    if (attributeIds.isEmpty) {
      base = 1.0;
    } else {
      for (final id in attributeIds) {
        final a = _attributesById[id];
        if (a != null) base += a.factor;
      }
    }
    final klasse = _klassenById[klasseId];
    return base * (klasse?.lehrerStundenFaktor ?? 1.0);
  }

  /// Per-stunde "value" for teacher-hour totalling. Thin wrapper over
  /// [weightFor].
  double stundeValue(Stunde stunde) =>
      weightFor(stunde.attributeIds, stunde.klasseId);

  /// **Single source of truth** for attribute-based time-disjointness: true
  /// when two attribute-id sets can never be active at the same real-world
  /// time. Attributes within one category are mutually exclusive alternatives
  /// in the executed plan (e.g. "1. Halbjahr" vs "2. Halbjahr", A-/B-Woche),
  /// so two stunden are disjoint iff **some category has attributes on both
  /// sides but none shared** — then the pair may share a teacher or room at
  /// the same `(day, slot)` without being a real conflict.
  ///
  /// A side with no attribute in a category runs "always" w.r.t. that
  /// category and therefore overlaps everything there; unknown attribute ids
  /// are skipped (same tolerance as [weightFor]). Every conflict surface —
  /// settled flags, drag prediction, partner flash — routes through here so
  /// the rule can never diverge between them.
  bool attributesTimeDisjoint(List<String> aIds, List<String> bIds) {
    if (aIds.isEmpty || bIds.isEmpty) return false;
    Map<String, Set<String>>? bByCategory;
    for (final id in bIds) {
      final category = _attributesById[id]?.categoryId;
      if (category == null) continue;
      ((bByCategory ??= {}).putIfAbsent(category, () => {})).add(id);
    }
    if (bByCategory == null) return false;
    final categoriesOnBothSides = <String>{};
    final categoriesWithSharedAttribute = <String>{};
    for (final id in aIds) {
      final category = _attributesById[id]?.categoryId;
      if (category == null) continue;
      final bSet = bByCategory[category];
      if (bSet == null) continue;
      categoriesOnBothSides.add(category);
      if (bSet.contains(id)) categoriesWithSharedAttribute.add(category);
    }
    for (final category in categoriesOnBothSides) {
      if (!categoriesWithSharedAttribute.contains(category)) return true;
    }
    return false;
  }

  /// Map from lehrerId → weighted stunden total for that teacher. A stunde
  /// without attributes counts as 1.0; with attributes its weight is the
  /// sum of factors (see [stundeValue]). Updated whenever stunden or
  /// attributes change.
  ValueListenable<Map<String, double>> get stundeCountByTeacher =>
      _stundeCountByTeacherNotifier;

  /// Map from klasseId → number of distinct `(day, slot)` cells containing
  /// at least one Stunde. Drives the Klassen-column header counter.
  ValueListenable<Map<String, int>> get stundeCountByKlasse =>
      _stundeCountByKlasseNotifier;

  /// Map from raumId → number of distinct `(day, slot)` cells in which at
  /// least one Stunde resolves to this effective room. Inherited rooms
  /// (`stunde.raumId == null`, room comes from `klasse.klassenRaumId`) are
  /// counted toward the inherited room. Drives the Räume-column header.
  ValueListenable<Map<String, int>> get stundeCountByRoom =>
      _stundeCountByRoomNotifier;

  /// Fires when a remote-origin write landed on a stunde while it was locked
  /// for a local edit. The wall surfaces a SnackBar from this.
  Stream<OverwriteEvent> get overwrittenRemotely => _overwrittenCtrl.stream;

  /// Fires once after a [_failSafeReload] completes. The wall listens and
  /// shows a SnackBar so the user is informed that an optimistic write
  /// rejected and the model was re-pulled from the DB (possibly losing
  /// in-flight intent).
  Stream<void> get fatalReloads => _fatalReloadCtrl.stream;

  /// Semantic invariant violations found on a settled state. Never fires for
  /// a state that is merely mid-replication.
  Stream<SanityViolation> get sanityViolations => _sanityViolationCtrl.stream;

  // ═══════════════════════════════════════════════════════════════════════════
  // Undo / redo (public surface)
  // ═══════════════════════════════════════════════════════════════════════════

  /// Whether an undo / redo is currently available. The wall binds the AppBar
  /// undo/redo buttons' enabled state to these.
  ValueListenable<bool> get canUndo => _history.canUndo;
  ValueListenable<bool> get canRedo => _history.canRedo;

  /// Group every Stunde write performed by [body] into a single undo step.
  /// Reentrant: nested calls (and the [withSuppressedSanityChecks] brackets
  /// that compound drag/drop gestures already use) join the outermost
  /// transaction, so one user gesture = one entry. Use this at a call site
  /// only when a gesture issues several *separate* model calls that aren't
  /// already bracketed (e.g. assign-then-pin-room); single model calls are
  /// auto-grouped by the optimistic engine.
  Future<T> recordUndoable<T>(String label, Future<T> Function() body) async {
    _history.begin(label);
    try {
      return await body();
    } finally {
      _history.end();
    }
  }

  /// Reverse the most recent recorded gesture. Replays the inverse through the
  /// normal optimistic write path (so cell fan-out, locking and integrity
  /// checks all run), then moves the entry onto the redo stack.
  Future<void> undo() async {
    final entry = _history.popUndo();
    if (entry == null) return;
    await _replayHistoryEntry(entry, inverse: true);
    _history.pushRedo(entry);
  }

  /// Re-apply the most recently undone gesture.
  Future<void> redo() async {
    final entry = _history.popRedo();
    if (entry == null) return;
    await _replayHistoryEntry(entry, inverse: false);
    _history.pushUndo(entry);
  }

  /// Apply [entry]'s deltas in the requested direction. Recording is suspended
  /// for the duration so the replay's own writes don't create new history
  /// entries, and the whole batch is bracketed in [withSuppressedSanityChecks]
  /// because multi-doc inverses (swap/replace) pass through transient
  /// duplicate-cell states. If a write fails the fail-safe reload clears the
  /// history; we let the error propagate and skip the stack push.
  Future<void> _replayHistoryEntry(
    WallHistoryEntry entry, {
    required bool inverse,
  }) async {
    _history.suspend();
    try {
      await withSuppressedSanityChecks(
        () => _applyDeltas(entry.deltas, inverse: inverse),
      );
    } finally {
      _history.resume();
    }
  }

  Future<void> _applyDeltas(
    List<StundeDelta> deltas, {
    required bool inverse,
  }) async {
    final upserts = <Stunde>[];
    final deletes = <Stunde>[];
    for (final d in deltas) {
      final target = inverse ? d.before : d.after; // desired post-state
      final live = _stundenById[d.id];
      if (target == null) {
        // Desired: gone. Delete the live doc if it still exists.
        if (live != null) deletes.add(live);
      } else if (live == null) {
        // Desired: present, currently absent → re-create under the same id.
        upserts.add(_recreate(target));
      } else {
        // Desired: present, currently present → restore fields onto live rev.
        upserts.add(target.copyWith(rev: live.rev));
      }
    }
    if (upserts.isNotEmpty) await _persistOptimisticUpserts(upserts);
    for (final s in deletes) {
      await _persistOptimisticDelete(s);
    }
  }

  /// Re-create a previously-deleted Stunde under its **original id** with **no
  /// rev**. This dart_couch server continues the version chain from the
  /// existing tombstone itself when a put carries no `_rev` — supplying the
  /// tombstone rev (standard CouchDB undelete) is rejected as a 409 here. The
  /// id is reused (rather than minting a fresh one) so redo can find and
  /// re-delete the same doc.
  Stunde _recreate(Stunde target) => Stunde(
    id: target.id,
    klasseId: target.klasseId,
    day: target.day,
    slot: target.slot,
    teacherId: target.teacherId,
    fachId: target.fachId,
    couplingGroupId: target.couplingGroupId,
    raumId: target.raumId,
    attributeIds: target.attributeIds,
  );

  ValueListenable<Klasse?> klasseFor(String id) => _klasseNotifierFor(id);
  ValueListenable<Lehrer?> lehrerFor(String id) => _lehrerNotifierFor(id);
  ValueListenable<Fach?> fachFor(String id) => _fachNotifierFor(id);

  ValueListenable<CellState> cellAt(CellKey key) => _cellNotifierFor(key);

  /// Human-readable column header label for [anchor] (synchronous, no
  /// reactivity). Returns the entity's name when known, otherwise the id.
  /// Used by Phase 1+ headers; Phase 0 only invokes it for klasse anchors.
  String anchorLabel(ColumnAnchor anchor) {
    return switch (anchor) {
      KlasseAnchor() => _klassenById[anchor.id]?.name ?? anchor.id,
      LehrerAnchor() => _lehrerById[anchor.id]?.shortName ?? anchor.id,
      RaumAnchor() => _raumById[anchor.id]?.name ?? anchor.id,
    };
  }

  /// ARGB colour for the column header tile of [anchor], or null when the
  /// entity is unknown / has no colour. Klassen and Lehrer carry an explicit
  /// colour; Räume currently have none.
  int? anchorColor(ColumnAnchor anchor) {
    return switch (anchor) {
      KlasseAnchor() => _klassenById[anchor.id]?.color,
      LehrerAnchor() => _lehrerById[anchor.id]?.color,
      RaumAnchor() => null,
    };
  }

  /// Snapshot of every Klasse as a [KlasseAnchor] in the current preset
  /// order: ids present in the user's saved `klassenOrder` come first
  /// (preserving the user's relative order), followed by any klassen the
  /// user hasn't explicitly reordered, alphabetic by name. New klassen
  /// auto-appear via the second leg — kind-presets never "hide" anchors.
  List<ColumnAnchor> allKlasseAnchors() => _presetFromIds(
    savedIds: _userLayoutDoc?.klassenOrder ?? const [],
    knownIds: _klassenById.keys,
    defaultOrdered: _klasseOrderList,
    makeAnchor: KlasseAnchor.new,
  );

  /// Snapshot of every Lehrer as a [LehrerAnchor] in preset order.
  /// Saved ids first, unsaved appended alphabetic by `shortName`.
  List<ColumnAnchor> allLehrerAnchors() {
    final defaultOrdered = _lehrerById.values.toList()
      ..sort((a, b) => a.shortName.compareTo(b.shortName));
    return _presetFromIds(
      savedIds: _userLayoutDoc?.lehrerOrder ?? const [],
      knownIds: _lehrerById.keys,
      defaultOrdered: [for (final l in defaultOrdered) l.id!],
      makeAnchor: LehrerAnchor.new,
    );
  }

  /// Snapshot of the user's Custom preset (Phase 5). The mixed-kind list
  /// is returned in stored order; entries pointing at deleted /
  /// non-existent anchors are filtered out so the wall never tries to
  /// render a phantom column. **No auto-append** — unlike the three
  /// kind-presets, Custom is curated; newly-created anchors stay out
  /// until the user adds them via the column picker.
  List<ColumnAnchor> allHybridAnchors() {
    final saved = _userLayoutDoc?.hybridLayout ?? const <AnchorRef>[];
    final out = <ColumnAnchor>[];
    final seen = <(Type, String)>{};
    for (final ref in saved) {
      final anchor = ref.toAnchor();
      if (anchor == null) continue;
      if (!_anchorExists(anchor)) continue;
      final tag = (anchor.runtimeType, anchor.id);
      if (!seen.add(tag)) continue; // dedup defensively
      out.add(anchor);
    }
    return out;
  }

  /// True iff the entity referenced by [anchor] still exists in the
  /// in-memory index. Used by Custom-preset rendering + the column
  /// picker to filter out stale refs without crashing.
  bool _anchorExists(ColumnAnchor anchor) => switch (anchor) {
    KlasseAnchor() => _klassenById.containsKey(anchor.id),
    LehrerAnchor() => _lehrerById.containsKey(anchor.id),
    RaumAnchor() => _raumById.containsKey(anchor.id),
  };

  /// Persist the user's Custom preset layout. [reordered] is the full
  /// visible column list of mixed kinds in its new order. Debounced like
  /// [persistPresetOrder] so rapid drags / multi-step edits coalesce.
  void persistHybridLayout(List<ColumnAnchor> reordered) {
    final service = _userSettings;
    if (service == null) return;
    final refs = [for (final a in reordered) AnchorRef.fromAnchor(a)];
    _layoutSaveTimer?.cancel();
    _layoutSaveTimer = Timer(const Duration(milliseconds: 300), () {
      _layoutSaveTimer = null;
      service.setHybridLayout(refs);
    });
  }

  /// The current user's persisted settings (Planer state + matrix prefs), or
  /// `null` without a session. In-memory (the service's live handle) — no DB
  /// round-trip. Restores the active preset + autosave on the next open.
  Future<UserSettings?> loadPlanSettings() async => _userSettings?.current;

  /// Persist the user's "Plan generieren" dialog state through the settings
  /// service (fire-and-forget, conflict-safe via the live handle). No-op
  /// without a session.
  Future<void> savePlanSettings({
    required List<String> selectedKlasseIds,
    required String nlConstraints,
    String? activePresetId,
    required bool autosave,
  }) async {
    _userSettings?.savePlanState(
      selectedKlasseIds: selectedKlasseIds,
      nlConstraints: nlConstraints,
      activePresetId: activePresetId,
      autosave: autosave,
    );
  }

  /// The current user's Vorplanung-matrix checkbox settings, or `null` without
  /// a session (the matrix dialog then uses its field defaults). Read once when
  /// the dialog opens.
  UserSettings? get matrixSettings => _userSettings?.current;

  /// Persist the four Vorplanung-matrix checkboxes (Gewichte/Ist × cells/sums)
  /// through the settings service. No-op without a session.
  void saveMatrixSettings({
    required bool weightCells,
    required bool weightSums,
    required bool istCells,
    required bool istSums,
  }) =>
      _userSettings?.setMatrix(
        weightCells: weightCells,
        weightSums: weightSums,
        istCells: istCells,
        istSums: istSums,
      );

  /// Snapshot of every Raum as a [RaumAnchor] in preset order. Saved ids
  /// first, unsaved appended alphabetic by `name`.
  List<ColumnAnchor> allRaumAnchors() {
    final defaultOrdered = _raumById.values.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return _presetFromIds(
      savedIds: _userLayoutDoc?.raumOrder ?? const [],
      knownIds: _raumById.keys,
      defaultOrdered: [for (final r in defaultOrdered) r.id!],
      makeAnchor: RaumAnchor.new,
    );
  }

  /// Compose the visible list for one kind-preset: user-saved ids first
  /// (filtered to ids that still exist), then any unsaved known ids in
  /// [defaultOrdered] order. The two-leg pattern is what makes "new
  /// klasse auto-appears at the end" work without the caller having to
  /// touch the saved list at all.
  List<ColumnAnchor> _presetFromIds<A extends ColumnAnchor>({
    required List<String> savedIds,
    required Iterable<String> knownIds,
    required List<String> defaultOrdered,
    required A Function(String id) makeAnchor,
  }) {
    final knownSet = knownIds.toSet();
    final seen = <String>{};
    final out = <ColumnAnchor>[];
    for (final id in savedIds) {
      if (!knownSet.contains(id)) continue;
      if (!seen.add(id)) continue;
      out.add(makeAnchor(id));
    }
    for (final id in defaultOrdered) {
      if (seen.contains(id)) continue;
      out.add(makeAnchor(id));
    }
    return out;
  }

  /// Persist a new in-preset order for [reorderedSubset], the full visible
  /// column list of a single kind in its new order. Writes the kind-specific
  /// order field through the settings service (other kinds untouched).
  /// Debounced (300 ms) so rapid drag-reorders coalesce; the service's handle
  /// coalesces the underlying puts too. No-op without a session.
  void persistPresetOrder(List<ColumnAnchor> reorderedSubset) {
    final service = _userSettings;
    if (service == null) return;
    if (reorderedSubset.isEmpty) return;

    // The subset is by construction single-kind — drag-reorder only
    // accepts same-kind partners and the toolbar presets are kind-pure.
    // Mixed input is a bug; assert in debug, fall back gracefully in
    // release by ignoring the rogue entries.
    final kind = reorderedSubset.first.kind; // 'klasse' / 'lehrer' / 'raum'
    assert(
      reorderedSubset.every((a) => a.kind == kind),
      'persistPresetOrder expects a single-kind subset; '
      'Custom layouts (Phase 5) use a different save path.',
    );
    final ids = [
      for (final a in reorderedSubset)
        if (a.kind == kind) a.id,
    ];

    _layoutSaveTimer?.cancel();
    _layoutSaveTimer = Timer(const Duration(milliseconds: 300), () {
      _layoutSaveTimer = null;
      service.setOrderForKind(kind, ids);
    });
  }

  /// Snapshot of all Lehrer sorted by shortName. Recomputed on each call.
  List<Lehrer> lehrerList() {
    final list = _lehrerById.values.toList();
    list.sort((a, b) => a.shortName.compareTo(b.shortName));
    return list;
  }

  /// Current in-memory Fach by id (or null if unknown). Synchronous snapshot;
  /// unlike [fachFor] this does not create a notifier.
  Fach? fachById(String id) => _fachById[id];

  /// Reactive [Raum] notifier for [id]. Creates the notifier on first access
  /// (same lazy pattern as [klasseFor]).
  ValueListenable<Raum?> raumFor(String id) => _raumNotifierFor(id);

  /// Current in-memory Raum by id (or null if unknown). Synchronous snapshot.
  Raum? raumById(String id) => _raumById[id];

  /// Whether [stundeId] has a room conflict: its effective room (own or
  /// inherited) is occupied by a different Klasse in the same day/slot.
  ValueListenable<bool> stundeHasRoomConflict(String stundeId) =>
      _raumConflictNotifierFor(stundeId);

  /// Whether [stundeId] has a teacher conflict: its teacher is also booked
  /// by a different Klasse in the same day/slot.
  ValueListenable<bool> stundeHasTeacherConflict(String stundeId) =>
      _teacherConflictNotifierFor(stundeId);

  /// Current in-memory Stunde by id (or null if deleted/unknown). Synchronous
  /// snapshot; callers use this after a drop to verify the source is still
  /// alive before issuing a write.
  Stunde? stundeById(String id) => _stundenById[id];

  /// Synchronous in-memory snapshot of every Stunde, no copy. Consumed by
  /// [PreplanModel] to project the wall into blueprint-shaped occurrences.
  Iterable<Stunde> get allStunden => _stundenById.values;

  /// Bumped once per committed batch (and once after [init]). See
  /// [_stundenRevisionNotifier].
  ValueListenable<int> get stundenRevision => _stundenRevisionNotifier;

  /// Current in-memory Lehrer by id (or null if unknown). Synchronous snapshot.
  Lehrer? lehrerById(String id) => _lehrerById[id];

  /// Synchronous read: which Klassen book [teacherId] in [day]/[slot]?
  Set<String> klassenBookingTeacherAt(String teacherId, int day, int slot) =>
      Set.unmodifiable(_klassenBookingTeacherAt(teacherId, day, slot));

  /// Mutable-internal twin of [klassenBookingTeacherAt] — resolves the
  /// teacher-slot index's stunde ids to the klassen booking them.
  Set<String> _klassenBookingTeacherAt(String teacherId, int day, int slot) {
    final ids = _conflictIndex[(teacherId, day, slot)];
    if (ids == null) return const {};
    return {for (final id in ids) ?_stundenById[id]?.klasseId};
  }

  /// Synchronous read: which stunde IDs have [raumId] as their effective room
  /// at [day]/[slot]? Used by [wouldRoomConflict] for drag-time room collision
  /// detection.
  Set<String> stundeIdsInRoomAt(String raumId, int day, int slot) =>
      Set.unmodifiable(_raumIndex[(raumId, day, slot)] ?? const {});

  /// Is [stundeId] part of a coupling group?
  bool isCouplingMember(String stundeId) {
    final s = _stundenById[stundeId];
    return s?.couplingGroupId != null;
  }

  /// All stunde IDs that share the same coupling group as [stundeId].
  Set<String> couplingPartnersOf(String stundeId) {
    final s = _stundenById[stundeId];
    if (s == null || s.couplingGroupId == null) return const {};
    return Set.unmodifiable(_byCouplingGroup[s.couplingGroupId!] ?? const {});
  }

  /// Klasse names of the members of coupling group [groupId], excluding
  /// [excludeKlasseId] (the badge's own column). Sorted alphabetically so the
  /// rendered "mit …" label is stable. Used by the coupling badge to name the
  /// coupled partner class(es).
  List<String> coupledPartnerKlasseNames(
    String groupId, {
    String? excludeKlasseId,
  }) {
    final ids = _byCouplingGroup[groupId];
    if (ids == null) return const [];
    final names = <String>{};
    for (final sid in ids) {
      final s = _stundenById[sid];
      if (s == null || s.klasseId == excludeKlasseId) continue;
      final name = klasseFor(s.klasseId).value?.name;
      if (name != null) names.add(name);
    }
    return names.toList()..sort();
  }

  /// Returns a [CellRun] if [fromSlot] and [fromSlot+1] in [klasseId]/[day]
  /// form a collapsible identical pair; null otherwise.
  ///
  /// Rules:
  /// - [fromSlot] must be odd (1, 3, 5, …); even slots never start a collapse.
  /// - [fromSlot+1] must be within [1..slotsPerDay].
  /// - Both cells must be non-empty and have the same signature (same set of
  ///   teachers, Fächer, rooms, attributes; compared after sorting by teacherId).
  /// - **Coupling** is handled specially: two coupled slots collapse only when
  ///   they are coupled to the **same set of partner klassen** (symmetric
  ///   pairing), so both class columns merge to a double-height run together.
  ///   `_signaturesMatch` accepts any two coupled (or two uncoupled) slots that
  ///   match on the other fields; the partner-klasse-set equality is enforced
  ///   here, where the coupling index is reachable.
  CellRun? runAt(String klasseId, int day, int fromSlot) {
    if (fromSlot.isEven) return null;
    final settings = _settings;
    if (settings == null) return null;
    if (fromSlot + 1 > settings.slotsPerDay) return null;
    final aList = _cells[CellKey(klasseId, day, fromSlot)];
    final bList = _cells[CellKey(klasseId, day, fromSlot + 1)];
    if (aList == null || aList.isEmpty) return null;
    if (bList == null || bList.isEmpty) return null;
    final match = _signaturesMatch(aList, bList);
    // TODO: this log is needed for debugging, but takes a lot of cpu time
    /*_log.fine(
      'runAt ($klasseId d=$day s=$fromSlot): '
      'a=${aList.map((s) => '${shortId(s.teacherId)} f=${shortId(s.fachId)}').toList()} '
      'b=${bList.map((s) => '${shortId(s.teacherId)} f=${shortId(s.fachId)}').toList()} '
      'match=$match',
    );*/
    if (!match) return null;
    // Coupled slots also require symmetric partner-klasse sets. A coupled slot
    // is single-teacher (coupling ⟂ multi-teacher), so checking the first
    // stunde of each list is sufficient.
    if (aList.first.couplingGroupId != null &&
        !_coupledPartnerKlassenMatch(aList.first, bList.first)) {
      return null;
    }
    return CellRun(
      klasseId: klasseId,
      day: day,
      slots: [fromSlot, fromSlot + 1],
    );
  }

  /// True iff [a] and [b] (each a coupled stunde) are coupled to the **same set
  /// of partner klassen** — i.e. the cross-class shape of their coupling groups
  /// matches, so both partner columns collapse symmetrically. The own klasse is
  /// excluded from each set (both share it).
  bool _coupledPartnerKlassenMatch(Stunde a, Stunde b) {
    Set<String> partnerKlassen(Stunde s) {
      final out = <String>{};
      final id = s.id;
      if (id == null) return out;
      for (final mid in _byCouplingGroup[s.couplingGroupId] ?? const <String>{}) {
        final m = _stundenById[mid];
        if (m != null && m.klasseId != s.klasseId) out.add(m.klasseId);
      }
      return out;
    }

    final pa = partnerKlassen(a);
    final pb = partnerKlassen(b);
    if (pa.length != pb.length) return false;
    return pa.containsAll(pb);
  }

  /// Public form of the collapse-signature rule ([_signaturesMatch]): true iff
  /// two slot contents are identical enough to render as one merged
  /// double-height cell. Reused by the plan-preview ghost overlay so a
  /// proposed Doppelstunde collapses by the exact same rule as settled cells
  /// ([runAt]) — don't re-derive the field list anywhere else. Callers outside
  /// [runAt] don't get the coupled partner-klasse symmetry check (it needs the
  /// coupling index over *persisted* docs).
  static bool signaturesMatch(List<Stunde> a, List<Stunde> b) =>
      _signaturesMatch(a, b);

  static bool _signaturesMatch(List<Stunde> a, List<Stunde> b) {
    if (a.length != b.length) return false;
    // Sort by teacherId so comparison is stable regardless of insertion order.
    final as_ = [...a]..sort((x, y) => x.teacherId.compareTo(y.teacherId));
    final bs_ = [...b]..sort((x, y) => x.teacherId.compareTo(y.teacherId));
    for (var i = 0; i < as_.length; i++) {
      if (as_[i].teacherId != bs_[i].teacherId) return false;
      if (as_[i].fachId != bs_[i].fachId) return false;
      // Coupling: the two slots' coupling *groups* differ by id (each slot is
      // its own same-slot group), so id equality is the wrong test. Require
      // only that both are coupled or both uncoupled — a coupled slot can never
      // collapse with an uncoupled one (the visible coupling differs). The
      // *symmetric partner-klasse* check (so both columns collapse together) is
      // enforced by [runAt]'s `_coupledPartnerKlassenMatch`, which has the
      // coupling index in hand (this matcher is static).
      if ((as_[i].couplingGroupId == null) != (bs_[i].couplingGroupId == null)) {
        return false;
      }
      // Explicit room override must agree. Both null = both inherit the
      // klasse's klassenRaumId (same klasse → same room). One null and one
      // set, or two different sets, means the visible room differs and
      // collapsing would hide that the lower slot shows a different room.
      if (as_[i].raumId != bs_[i].raumId) return false;
      // Attribute sets must agree too. Otherwise collapsing would hide the
      // discrepancy (the badge stack reads from the anchor stunde only) and
      // the user couldn't tell that slot N+1 differs.
      if (!_listEquals(as_[i].attributeIds, bs_[i].attributeIds)) return false;
      // Planner lock must agree — a half-locked pair rendering as one cell
      // would hide that only one slot is fixed (the lock badge reads from the
      // anchor stunde). Lock toggles fan across every covered slot, so in
      // practice pairs stay uniform and keep collapsing.
      if (as_[i].fixed != bs_[i].fixed) return false;
    }
    return true;
  }

  static bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // Write wrappers
  // ═══════════════════════════════════════════════════════════════════════════

  // All Stunde write wrappers below follow the same shape:
  //   1. Build planned doc(s) synchronously from the in-memory index.
  //   2. Hand them to [_persistOptimisticUpserts] (or
  //      [_persistOptimisticDelete]) which:
  //        a. locks every affected id (so change-feed echoes are buffered);
  //        b. applies the planned mutation to in-memory indices and fires
  //           cell notifiers — UI repaints in the same frame;
  //        c. issues parallel [_db.put] / [_db.remove] calls;
  //        d. on success: replaces the optimistic in-memory doc with the
  //           server-canonical one (now with a real rev), enrolls the rev,
  //           unlocks. The buffered change-feed echo replays into a
  //           CellState that is ==-equal to the current one, so the
  //           ValueNotifier short-circuits and no extra rebuild fires.
  //        e. on failure: triggers [_failSafeReload] which discards all
  //           in-memory state and re-seeds from the DB.
  //
  // Coupling-member resolution that used to happen via
  // [StundeRepository._loadCouplingMembers] is now done from the in-memory
  // [_byCouplingGroup] index — same data, no DB round-trip before the puts.

  /// [couplingGroupId]: assign the new stunde straight into an existing
  /// coupling group — used by the split-mode member replace from a sidebar
  /// source, where the created stunde takes over a replaced partner's spot in
  /// the partnership. Callers are responsible for group validity (the usual
  /// entry-point-only policy, see [couple]).
  Future<Stunde> assign({
    required String klasseId,
    required int day,
    required int slot,
    required String teacherId,
    String? fachId,
    String? raumId,
    List<String> attributeIds = const [],
    String? couplingGroupId,
  }) async {
    final planned = Stunde(
      id: _uuid.v4(),
      klasseId: klasseId,
      day: day,
      slot: slot,
      teacherId: teacherId,
      fachId: fachId,
      raumId: raumId,
      attributeIds: attributeIds,
      couplingGroupId: couplingGroupId,
    );
    final results = await _persistOptimisticUpserts([planned]);
    return results.single;
  }

  Future<List<Stunde>> move(
    Stunde stunde, {
    required String toKlasseId,
    required int toDay,
    required int toSlot,
  }) async {
    _log.info(
      'move: ${stunde.id} '
      'from (day=${stunde.day} slot=${stunde.slot}) '
      'to (day=$toDay slot=$toSlot)',
    );
    final planned = <Stunde>[];
    if (stunde.couplingGroupId != null) {
      if (toKlasseId != stunde.klasseId) {
        throw StateError(
          'Coupled Stunden cannot change class; uncouple first.',
        );
      }
      final dDay = toDay - stunde.day;
      final dSlot = toSlot - stunde.slot;
      // Resolve coupling members from the in-memory index (faster and more
      // reactive than the repo's view query, and consistent with the model
      // that's about to apply the optimistic shift).
      final memberIds = _byCouplingGroup[stunde.couplingGroupId!] ?? const {};
      for (final mid in memberIds) {
        final member = _stundenById[mid];
        if (member == null) continue;
        planned.add(
          member.copyWith(day: member.day + dDay, slot: member.slot + dSlot),
        );
      }
    } else {
      planned.add(
        stunde.copyWith(klasseId: toKlasseId, day: toDay, slot: toSlot),
      );
    }
    return _persistOptimisticUpserts(planned);
  }

  Future<Stunde> copy(
    Stunde stunde, {
    required String toKlasseId,
    required int toDay,
    required int toSlot,
  }) async {
    final planned = Stunde(
      id: _uuid.v4(),
      klasseId: toKlasseId,
      day: toDay,
      slot: toSlot,
      teacherId: stunde.teacherId,
      fachId: stunde.fachId,
    );
    final results = await _persistOptimisticUpserts([planned]);
    return results.single;
  }

  /// Copy an **entire coupling group**, shifting every member by the same
  /// `(Δday, Δslot)` as the dragged member (`target − stunde`) and re-coupling
  /// the copies into a fresh group. Each member stays in its own klasse (a
  /// coupled move/copy never crosses classes). Used by the wall copy-drag
  /// (Strg) of a full couple (#17): plain [copy] would duplicate only the one
  /// dragged member and drop the coupling. Callers gate on every destination
  /// cell being empty. Falls back to a solo [copy] when [stunde] isn't coupled.
  Future<List<Stunde>> coupledCopy(
    Stunde stunde, {
    required int toDay,
    required int toSlot,
  }) async {
    final groupId = stunde.couplingGroupId;
    if (groupId == null) {
      return [
        await copy(
          stunde,
          toKlasseId: stunde.klasseId,
          toDay: toDay,
          toSlot: toSlot,
        ),
      ];
    }
    final dDay = toDay - stunde.day;
    final dSlot = toSlot - stunde.slot;
    final newGroupId = _uuid.v4();
    final memberIds = _byCouplingGroup[groupId] ?? const {};
    final planned = <Stunde>[
      for (final mid in memberIds)
        if (_stundenById[mid] case final member?)
          Stunde(
            id: _uuid.v4(),
            klasseId: member.klasseId,
            day: member.day + dDay,
            slot: member.slot + dSlot,
            teacherId: member.teacherId,
            fachId: member.fachId,
            raumId: member.raumId,
            couplingGroupId: newGroupId,
            attributeIds: member.attributeIds,
          ),
    ];
    return _persistOptimisticUpserts(planned);
  }

  /// Shift every stunde in [members] by `(dDay, dSlot)`, keeping each one's
  /// klasse **and** `couplingGroupId`. Used to move a full couple as one atomic
  /// unit — both a single-slot couple *and* a **coupled run** (two consecutive
  /// slots, each its own coupling group). Unlike [move], which fans a single
  /// `couplingGroupId` out to its members, this moves exactly the supplied
  /// members, so a run's two groups both travel. Members are re-read live by id
  /// (the passed snapshot may be stale mid-drag); one [_persistOptimisticUpserts]
  /// batch = one undo entry.
  Future<List<Stunde>> moveCoupledMembers(
    Iterable<Stunde> members, {
    required int dDay,
    required int dSlot,
  }) async {
    final planned = <Stunde>[];
    for (final m in members) {
      final id = m.id;
      final latest = id == null ? null : _stundenById[id];
      if (latest == null) continue;
      planned.add(
        latest.copyWith(day: latest.day + dDay, slot: latest.slot + dSlot),
      );
    }
    if (planned.isEmpty) return const [];
    return _persistOptimisticUpserts(planned);
  }

  /// Copy of [moveCoupledMembers] for copy-drag: duplicate every member shifted
  /// by `(dDay, dSlot)`, re-coupling the copies. Members that shared a
  /// `couplingGroupId` get a **fresh shared** id (so each original group becomes
  /// one new group); a coupled run's two groups thus stay two groups in the
  /// copy. Each member keeps its own klasse (a coupled copy never crosses
  /// classes).
  Future<List<Stunde>> copyCoupledMembers(
    Iterable<Stunde> members, {
    required int dDay,
    required int dSlot,
  }) async {
    final newGroupByOld = <String, String>{};
    final planned = <Stunde>[];
    for (final m in members) {
      final id = m.id;
      final latest = id == null ? null : _stundenById[id];
      if (latest == null) continue;
      final oldGid = latest.couplingGroupId;
      final newGid = oldGid == null
          ? null
          : newGroupByOld.putIfAbsent(oldGid, () => _uuid.v4());
      planned.add(
        Stunde(
          id: _uuid.v4(),
          klasseId: latest.klasseId,
          day: latest.day + dDay,
          slot: latest.slot + dSlot,
          teacherId: latest.teacherId,
          fachId: latest.fachId,
          raumId: latest.raumId,
          couplingGroupId: newGid,
          attributeIds: latest.attributeIds,
        ),
      );
    }
    if (planned.isEmpty) return const [];
    return _persistOptimisticUpserts(planned);
  }

  /// Solo move/copy under the §Drag uniform rule. Sets the field matching
  /// the target's [ColumnAnchor] kind to `target.anchor.id`, applies the
  /// new (day, slot), and leaves the other anchor fields untouched. Caller
  /// is responsible for blocking coupled / group / collapsed-pair sessions
  /// when the target is non-klasse (see drag_validation).
  Future<Stunde> moveStundeToCell(Stunde stunde, CellKey target) async {
    final planned = _applyUniformRule(
      stunde,
      target,
      // Preserve id/rev — this is a move on the existing doc.
      id: stunde.id,
      rev: stunde.rev,
    );
    final results = await _persistOptimisticUpserts([planned]);
    return results.single;
  }

  Future<Stunde> copyStundeToCell(Stunde stunde, CellKey target) async {
    final planned = _applyUniformRule(stunde, target, id: _uuid.v4());
    final results = await _persistOptimisticUpserts([planned]);
    return results.single;
  }

  Stunde _applyUniformRule(
    Stunde source,
    CellKey target, {
    String? id,
    String? rev,
  }) {
    return switch (target.anchor) {
      KlasseAnchor a => Stunde(
        id: id,
        rev: rev,
        klasseId: a.id,
        day: target.day,
        slot: target.slot,
        teacherId: source.teacherId,
        fachId: source.fachId,
        raumId: source.raumId,
        couplingGroupId: source.couplingGroupId,
        attributeIds: source.attributeIds,
      ),
      LehrerAnchor a => Stunde(
        id: id,
        rev: rev,
        klasseId: source.klasseId,
        day: target.day,
        slot: target.slot,
        teacherId: a.id,
        fachId: source.fachId,
        raumId: source.raumId,
        couplingGroupId: source.couplingGroupId,
        attributeIds: source.attributeIds,
      ),
      RaumAnchor a => Stunde(
        id: id,
        rev: rev,
        klasseId: source.klasseId,
        day: target.day,
        slot: target.slot,
        teacherId: source.teacherId,
        fachId: source.fachId,
        raumId: a.id,
        couplingGroupId: source.couplingGroupId,
        attributeIds: source.attributeIds,
      ),
    };
  }

  Future<void> deleteStunde(Stunde stunde) async {
    await _persistOptimisticDelete(stunde);
  }

  /// Delete [stunden] together with every coupling partner of each. Coupled
  /// Stunden are a cross-class unit, so removing one member deletes the whole
  /// group instead of leaving a partner behind as an orphaned (and now
  /// invariant-violating) 1-member group. Matches the outside-drop trash
  /// behaviour, which already deletes every `session.partner`.
  ///
  /// Deletes are deduped by id and bracketed in [withSuppressedSanityChecks]
  /// so the transient "group dropped to 1 member" state between the partner
  /// deletes doesn't trip the coupling consistency check mid-loop.
  Future<void> deleteStundenWithCouplingGroups(Iterable<Stunde> stunden) async {
    // Re-read every id against the live index: callers may pass drag-snapshot
    // Stunden whose rev is stale, and `_persistOptimisticDelete` needs the
    // current rev for `_db.remove`.
    final toDelete = <String, Stunde>{};
    for (final s in stunden) {
      final id = s.id;
      if (id == null) continue;
      final live = _stundenById[id];
      if (live != null) toDelete[id] = live;
      for (final pid in couplingPartnersOf(id)) {
        final partner = _stundenById[pid];
        final partnerId = partner?.id;
        if (partner != null && partnerId != null) toDelete[partnerId] = partner;
      }
    }
    if (toDelete.isEmpty) return;
    await withSuppressedSanityChecks(() async {
      for (final s in toDelete.values) {
        await deleteStunde(s);
      }
    });
  }

  /// Delete a single coupling member that was split off (the "Paare öffnen"
  /// split gesture dropped on the trash / sidebar). Unlike
  /// [deleteStundenWithCouplingGroups], this removes **only** [stunde]; if that
  /// leaves its former group with a single member, the survivor is uncoupled
  /// so no invalid 1-member group remains. (A group of 3+ stays a valid couple
  /// after losing one member.)
  Future<void> deleteSplitCoupledMember(Stunde stunde) async {
    final id = stunde.id;
    if (id == null) return;
    final groupId = stunde.couplingGroupId;
    await withSuppressedSanityChecks(() async {
      final live = _stundenById[id];
      if (live != null) await deleteStunde(live);
      if (groupId == null) return;
      final remaining = _byCouplingGroup[groupId];
      if (remaining != null && remaining.length == 1) {
        final survivor = _stundenById[remaining.first];
        if (survivor != null) await uncouple(survivor);
      }
    });
  }

  /// The stunden that [clearStundenForKlassen] would remove for the given
  /// klassen ("Plan leeren"): every placed stunde whose `klasseId` is in
  /// [klasseIds], skipping planner-locked (`fixed`) ones unless [includeFixed],
  /// **plus** the coupling partners pulled in to keep every group well-formed.
  /// A partner living in an *unselected* klasse is therefore included too —
  /// deleting only one member would orphan the group (mirrors the Delete-key /
  /// trash behaviour). Deduplicated by id. Exposed so a confirmation dialog can
  /// preview the exact count that [clearStundenForKlassen] will delete.
  List<Stunde> stundenToClearForKlassen(
    Set<String> klasseIds, {
    bool includeFixed = false,
  }) {
    final result = <String, Stunde>{};
    for (final s in _stundenById.values) {
      final id = s.id;
      if (id == null) continue;
      if (!klasseIds.contains(s.klasseId)) continue;
      if (s.fixed && !includeFixed) continue;
      result[id] = s;
      for (final pid in couplingPartnersOf(id)) {
        final partner = _stundenById[pid];
        final partnerId = partner?.id;
        if (partner != null && partnerId != null) result[partnerId] = partner;
      }
    }
    return result.values.toList();
  }

  /// Delete every placed stunde of the klassen in [klasseIds] as a single undo
  /// entry. Planner-locked (`fixed`) stunden are kept unless [includeFixed].
  /// Coupling groups are removed whole (see [stundenToClearForKlassen]). Routes
  /// through [deleteStundenWithCouplingGroups], so the whole batch folds into
  /// one `withSuppressedSanityChecks` bracket = one undoable gesture.
  Future<void> clearStundenForKlassen(
    Set<String> klasseIds, {
    bool includeFixed = false,
  }) =>
      deleteStundenWithCouplingGroups(
        stundenToClearForKlassen(klasseIds, includeFixed: includeFixed),
      );

  Future<Stunde> changeFach(Stunde stunde, String? fachId) async {
    final planned = stunde.copyWith(fachId: fachId);
    final results = await _persistOptimisticUpserts([planned]);
    return results.single;
  }

  Future<Stunde> changeRaum(Stunde stunde, String? raumId) async {
    final planned = stunde.copyWith(raumId: raumId);
    final results = await _persistOptimisticUpserts([planned]);
    return results.single;
  }

  /// Toggle the persisted "Hervorheben" mark on [targets] (the visible
  /// Plättchen's stunden — see [setStundenAttributes] for the same
  /// per-Plättchen scoping rule). Persisted on the doc so the highlight is
  /// shared across every device/user. Deduplicated by id; no-op writes for
  /// docs already at [highlighted] are skipped.
  Future<List<Stunde>> setStundenHighlighted(
    List<Stunde> targets,
    bool highlighted,
  ) async {
    final plannedById = <String, Stunde>{};
    for (final stunde in targets) {
      final id = stunde.id;
      if (id == null || stunde.highlighted == highlighted) continue;
      plannedById[id] = stunde.copyWith(highlighted: highlighted);
    }
    if (plannedById.isEmpty) return const [];
    return _persistOptimisticUpserts(plannedById.values.toList());
  }

  /// Toggle the persisted "Fixiert" lock on [targets] — the automatic planner
  /// plans around locked stunden (see §Automatic plan generation).
  ///
  /// **Unit-atomic, unconditionally**: the solver plans whole placement units
  /// (a multi-teacher cell, a coupling group), so the lock always fans out to
  /// every same-cell partner *and* every cross-class coupling member — a
  /// half-locked unit would be ambiguous to plan around. The fan-out lives
  /// here (not in the callers) on purpose: split mode deliberately does NOT
  /// narrow the lock to one Plättchen the way it narrows delete/star — the
  /// split-scoped context menu passes a single stunde and still locks the
  /// whole unit. Deduplicated by id; no-op writes skipped; one undo entry
  /// (single upsert batch).
  Future<List<Stunde>> setStundenFixed(List<Stunde> targets, bool fixed) async {
    final plannedById = <String, Stunde>{};
    void add(Stunde? s) {
      final id = s?.id;
      if (s == null || id == null || s.fixed == fixed) return;
      plannedById[id] = s.copyWith(fixed: fixed);
    }

    for (final t in targets) {
      final id = t.id;
      if (id == null) continue;
      // Live read: the menu/tap may race a remote update.
      final live = _stundenById[id] ?? t;
      add(live);
      // Multi-teacher cell mates. A cell is either multi-teacher or coupled,
      // never both, so no recursive expansion is needed.
      for (final mate in _cells[CellKey(live.klasseId, live.day, live.slot)] ??
          const <Stunde>[]) {
        add(mate);
      }
      for (final pid in couplingPartnersOf(id)) {
        add(_stundenById[pid]);
      }
    }
    if (plannedById.isEmpty) return const [];
    return _persistOptimisticUpserts(plannedById.values.toList());
  }

  /// Re-anchor [stunde]'s teacher without touching klasse/day/slot. Used
  /// by the Plättchen context menu's "Lehrkraft ändern" action (Phase 6
  /// P6-103). The uniqueness invariant (one teacher per
  /// (klasse, day, slot)) is enforced post-write by the sanity checker;
  /// callers that would create a duplicate see the usual conflict UI.
  Future<Stunde> changeTeacher(Stunde stunde, String teacherId) async {
    if (stunde.teacherId == teacherId) return stunde;
    final planned = stunde.copyWith(teacherId: teacherId);
    final results = await _persistOptimisticUpserts([planned]);
    return results.single;
  }

  /// Replace [targets]' attribute set with [attributeIds].
  ///
  /// **Rule: every visible Plättchen owns its own attributes.** The caller
  /// decides which stunde docs make up "this Plättchen":
  /// - Solo cell, single slot → caller passes `[stunde]` (1 doc).
  /// - Multi-teacher cell, single slot → caller passes only the clicked
  ///   teacher's `[stunde]` (1 doc); the other teachers in the cell stay
  ///   independent.
  /// - Collapsed pair (slot N + N+1, same teacher, identical content) →
  ///   caller passes both slots' stunden for that teacher (2 docs); they
  ///   share an attribute set because they render as one Plättchen.
  /// - Cross-class coupled stunden → coupled members render as *separate*
  ///   Plättchen in their own klasse columns, so they keep independent
  ///   attribute sets. The caller passes only the clicked one. There is
  ///   no coupling fan-out at this layer.
  ///
  /// Planned writes are deduplicated by id.
  Future<List<Stunde>> setStundenAttributes(
    List<Stunde> targets,
    List<String> attributeIds,
  ) async {
    if (targets.isEmpty) return const [];
    final ids = List<String>.unmodifiable(attributeIds);
    final plannedById = <String, Stunde>{};
    for (final stunde in targets) {
      final id = stunde.id;
      if (id == null) continue;
      plannedById[id] = stunde.copyWith(attributeIds: ids);
    }
    if (plannedById.isEmpty) return const [];
    return _persistOptimisticUpserts(plannedById.values.toList());
  }

  /// Split-mode member **replace**: delete [member] and write [source] (move,
  /// or a fresh copy when [copy]) at member's exact cell position, adopting
  /// member's `couplingGroupId`. For a coupled member the partnership
  /// therefore survives with the incoming teacher/fach/raum; for a
  /// multi-teacher member (null group) it's a plain per-member replace —
  /// cell membership follows from sharing `(klasseId, day, slot)`.
  ///
  /// Callers gate teacher uniqueness up front (`memberOpSharesTeacher` in
  /// drag_validation) — same entry-point-only policy as [couple].
  ///
  /// One [withSuppressedSanityChecks] bracket = one undo entry; the transient
  /// 1-member group between the delete and the write never hits the checks.
  Future<Stunde?> replaceCellMember({
    required Stunde member,
    required Stunde source,
    bool copy = false,
  }) async {
    final memberId = member.id;
    final sourceId = source.id;
    if (memberId == null || sourceId == null) return null;
    return withSuppressedSanityChecks(() async {
      final liveMember = _stundenById[memberId];
      final liveSource = _stundenById[sourceId];
      if (liveMember == null || liveSource == null) {
        _log.warning(
          'replaceCellMember: member/source vanished before write; skipping',
        );
        return null;
      }
      await deleteStunde(liveMember);
      final planned = copy
          ? Stunde(
              id: _uuid.v4(),
              klasseId: liveMember.klasseId,
              day: liveMember.day,
              slot: liveMember.slot,
              teacherId: liveSource.teacherId,
              fachId: liveSource.fachId,
              raumId: liveSource.raumId,
              couplingGroupId: liveMember.couplingGroupId,
              attributeIds: liveSource.attributeIds,
              highlighted: liveSource.highlighted,
            )
          : liveSource.copyWith(
              klasseId: liveMember.klasseId,
              day: liveMember.day,
              slot: liveMember.slot,
              couplingGroupId: liveMember.couplingGroupId,
            );
      final results = await _persistOptimisticUpserts([planned]);
      return results.single;
    });
  }

  /// Split-mode member **swap**: [member] leaves its cell — and its coupling
  /// group, if any (`couplingGroupId` cleared; a 2-member group stays valid
  /// because [source] joins it in the same write) — and lands at [sourceCell]
  /// under the uniform rule; [source] takes member's exact cell position,
  /// adopting member's `couplingGroupId`. Both docs go out as **one**
  /// optimistic batch, so the swap is atomic (one undo entry, no transient
  /// state between the per-batch checks).
  Future<List<Stunde>> swapCellMember({
    required Stunde member,
    required Stunde source,
    required CellKey sourceCell,
  }) async {
    final memberId = member.id;
    final sourceId = source.id;
    if (memberId == null || sourceId == null) return const [];
    final liveMember = _stundenById[memberId];
    final liveSource = _stundenById[sourceId];
    if (liveMember == null || liveSource == null) {
      _log.warning(
        'swapCellMember: member/source vanished before write; skipping',
      );
      return const [];
    }
    final memberOut = _applyUniformRule(
      liveMember.copyWith(couplingGroupId: null),
      sourceCell,
      id: liveMember.id,
      rev: liveMember.rev,
    );
    final sourceIn = liveSource.copyWith(
      klasseId: liveMember.klasseId,
      day: liveMember.day,
      slot: liveMember.slot,
      couplingGroupId: liveMember.couplingGroupId,
    );
    return _persistOptimisticUpserts([memberOut, sourceIn]);
  }

  /// True iff [stunden] can form a valid coupling group: ≥2 Stunden, all in
  /// the same `(day, slot)`, in distinct klassen, **and** none sharing its
  /// slot with another teacher. The "Koppeln" action checks this and shows a
  /// SnackBar instead of building an invalid pair.
  ///
  /// Coupling and multi-teacher slots are **mutually exclusive** (see
  /// [_sharesSlotWithOtherTeacher]): a slot is either a cross-class couple or
  /// a multi-teacher cell, never both — that combination has no coherent
  /// drag/conflict semantics, so it's forbidden at creation on both sides
  /// (here, and by withholding "als 2." onto coupled cells).
  bool canCouple(List<Stunde> stunden) =>
      couplingGroupViolation(stunden) == null &&
      !stunden.any(_sharesSlotWithOtherTeacher) &&
      !_couplingSharesTeacher(stunden);

  /// True if [stunde]'s cell holds at least one *other* teacher — i.e. it's a
  /// multi-teacher slot, which may not be coupled.
  bool _sharesSlotWithOtherTeacher(Stunde stunde) {
    final cell = _cells[CellKey(stunde.klasseId, stunde.day, stunde.slot)];
    if (cell == null) return false;
    return cell.any((s) => s.id != stunde.id);
  }

  /// True iff two members of [stunden] share the same teacher. Coupling a
  /// teacher with themselves across classes would double-book that teacher at
  /// the slot (the conflict detector flags it red), so it's forbidden at every
  /// coupling entry point — same spirit as the multi-teacher exclusion.
  ///
  /// Kept **out** of [couplingGroupViolation] / `SanityChecker` on purpose: a
  /// same-teacher couple is a *valid, displayable* (if red) state, not index
  /// corruption, so a crashing check / auto-uncouple would only risk
  /// destroying rare pre-existing data. Prevention at the entry points is
  /// enough — mirrors the rationale for the multi-teacher exclusion.
  bool _couplingSharesTeacher(List<Stunde> stunden) {
    final teachers = <String>{};
    for (final s in stunden) {
      if (!teachers.add(s.teacherId)) return true;
    }
    return false;
  }

  Future<List<Stunde>> couple(List<Stunde> stunden) async {
    final violation = couplingGroupViolation(stunden);
    if (violation != null) {
      throw ArgumentError('Cannot couple these Stunden ($violation).');
    }
    if (stunden.any(_sharesSlotWithOtherTeacher)) {
      throw ArgumentError(
        'Cannot couple a Stunde that shares its slot with another teacher '
        '(coupling and multi-teacher slots are mutually exclusive).',
      );
    }
    if (_couplingSharesTeacher(stunden)) {
      throw ArgumentError(
        'Cannot couple Stunden that share a teacher '
        '(coupling the same teacher across classes double-books them).',
      );
    }
    final groupId = _uuid.v4();
    final planned = [
      for (final s in stunden) s.copyWith(couplingGroupId: groupId),
    ];
    return _persistOptimisticUpserts(planned);
  }

  /// Uncouple **every distinct coupling group** represented in [stunden] in a
  /// single atomic write (one undo entry). Used to dissolve a **coupled run**,
  /// whose two slots are two separate groups — calling [uncouple] twice in
  /// sequence is fragile (the first uncouple un-collapses the run and disposes
  /// the calling cell, and both ids may be externally locked by an open menu),
  /// so collapse it to one batch.
  Future<List<Stunde>> uncoupleAll(Iterable<Stunde> stunden) async {
    final groupIds = <String>{
      for (final s in stunden)
        if (s.couplingGroupId != null) s.couplingGroupId!,
    };
    if (groupIds.isEmpty) return const [];
    final planned = <Stunde>[];
    for (final gid in groupIds) {
      for (final mid in _byCouplingGroup[gid] ?? const <String>{}) {
        final member = _stundenById[mid];
        if (member == null) continue;
        planned.add(member.copyWith(couplingGroupId: null));
      }
    }
    if (planned.isEmpty) return const [];
    return _persistOptimisticUpserts(planned);
  }

  Future<List<Stunde>> uncouple(Stunde stunde) async {
    final groupId = stunde.couplingGroupId;
    if (groupId == null) return const [];
    final memberIds = _byCouplingGroup[groupId] ?? const {};
    final planned = <Stunde>[];
    for (final mid in memberIds) {
      final member = _stundenById[mid];
      if (member == null) continue;
      planned.add(member.copyWith(couplingGroupId: null));
    }
    return _persistOptimisticUpserts(planned);
  }

  /// Apply an automatically-generated plan as **one undo entry**: delete every
  /// stunde in [replacing], then write [planned], all bracketed in
  /// [withSuppressedSanityChecks] (the transaction boundary — see CLAUDE.md
  /// §Undo/redo). [planned] docs already carry their own ids and, for paired
  /// units, a shared `couplingGroupId`, so they go straight through the
  /// optimistic upsert path — no separate [couple] fan-out.
  ///
  /// The caller chooses the policy: pass the selected classes' existing stunden
  /// as [replacing] to *replace*, or an empty list to *fill only* (the planner
  /// having excluded occupied slots upstream). Validation is the normal
  /// post-write `SanityChecker` + `_verifyInMemoryIntegrity` that every batch
  /// runs; a solver bug therefore surfaces loudly rather than being papered over.
  Future<List<Stunde>> applyGeneratedPlan({
    required List<Stunde> planned,
    Iterable<Stunde> replacing = const [],
  }) async {
    return withSuppressedSanityChecks(() async {
      // Re-read replaced docs against the live index for current revs, and pull
      // in coupling partners so we never leave an orphaned 1-member group.
      final toDelete = <String, Stunde>{};
      for (final s in replacing) {
        final id = s.id;
        if (id == null) continue;
        final live = _stundenById[id];
        if (live != null) toDelete[id] = live;
        for (final pid in couplingPartnersOf(id)) {
          final partner = _stundenById[pid];
          final partnerId = partner?.id;
          if (partner != null && partnerId != null) toDelete[partnerId] = partner;
        }
      }
      for (final s in toDelete.values) {
        await deleteStunde(s);
      }
      if (planned.isEmpty) return const <Stunde>[];
      return _persistOptimisticUpserts(planned);
    });
  }

  /// Boot-time heal: uncouple any coupling group that already violates the
  /// same-slot / distinct-klasse / ≥2 invariant (see [couplingGroupViolation]).
  /// Such groups predate the validation added to [couple] and the drag/drop
  /// blocks, or were left behind by the swap/replace-on-coupled bug. Without
  /// this, the consistency checks ([_verifyInMemoryIntegrity] / [SanityChecker])
  /// would crash the wall on existing data. Loud by design — a repaired pair
  /// is data the user must re-establish.
  Future<void> _repairInvalidCouplingGroups() async {
    final badGroupIds = <String>[
      for (final entry in _byCouplingGroup.entries)
        if (couplingGroupViolation([
              for (final id in entry.value) ?_stundenById[id],
            ]) !=
            null)
          entry.key,
    ];
    if (badGroupIds.isEmpty) return;
    _log.warning(
      'repairCoupling: uncoupling ${badGroupIds.length} inconsistent '
      'group(s) $badGroupIds',
    );
    // Suppress per-uncouple sanity checks — intermediate state still holds the
    // other bad groups until the loop finishes. The bracket runs one check on
    // release, by which point every bad group is healed.
    await withSuppressedSanityChecks(() async {
      for (final gid in badGroupIds) {
        // Re-read inside the loop; the previous uncouple emptied its group.
        final group = _byCouplingGroup[gid];
        if (group == null || group.isEmpty) continue;
        final rep = _stundenById[group.first];
        if (rep == null) continue;
        await uncouple(rep);
      }
    });
  }

  Future<Klasse> renameKlasse(Klasse klasse, String name) =>
      _klasseWriteToleratingConflict('renameKlasse', klasse, () async {
        final result = await _klasseRepo.rename(klasse, name);
        _enrollLocalRev(result.id!, result.rev!);
        return result;
      });

  Future<Klasse> setKlasseColor(Klasse klasse, int color) =>
      _klasseWriteToleratingConflict('setKlasseColor', klasse, () async {
        final result = await _klasseRepo.setColor(klasse, color);
        _enrollLocalRev(result.id!, result.rev!);
        return result;
      });

  Future<Klasse> setKlassenRaum(Klasse klasse, String? raumId) =>
      _klasseWriteToleratingConflict('setKlassenRaum', klasse, () async {
        final result = await _klasseRepo.setKlassenRaum(klasse, raumId);
        _enrollLocalRev(result.id!, result.rev!);
        return result;
      });

  /// Set the klasse's `lehrerStundenFaktor` (teacher-load weight). Used by the
  /// Pre-Plan class sidebar's editable Gewicht property.
  Future<Klasse> setKlasseFaktor(Klasse klasse, double faktor) =>
      _klasseWriteToleratingConflict('setKlasseFaktor', klasse, () async {
        final result = await _klasseRepo.setLehrerStundenFaktor(klasse, faktor);
        _enrollLocalRev(result.id!, result.rev!);
        return result;
      });

  /// Runs a non-optimistic Klasse property write ([write]) that may lose a
  /// revision race with a concurrent editor. On a 409 the write is dropped and
  /// the unchanged [klasse] is returned ("fall back to unchanged data"): the
  /// continuous changes feed re-delivers the winning Klasse doc, which
  /// `_processBatch` applies so `klasseFor` re-emits the canonical value and the
  /// wall stays consistent with the DB. Non-conflict errors rethrow. Unlike the
  /// optimistic Stunde path these methods don't pre-apply to memory, so there is
  /// nothing to roll back — no `_failSafeReload` is needed.
  Future<Klasse> _klasseWriteToleratingConflict(
    String op,
    Klasse klasse,
    Future<Klasse> Function() write,
  ) async {
    try {
      return await write();
    } catch (e) {
      if (!isRevisionConflict(e)) rethrow;
      _log.info(
        '$op(${klasse.id}) dropped on revision conflict — another editor '
        'won; the changes feed will re-sync the canonical Klasse doc',
      );
      return klasse;
    }
  }

  Future<Lehrer> updateLehrer(Lehrer lehrer) async {
    final result = await _lehrerRepo.upsert(lehrer);
    _enrollLocalRev(result.id!, result.rev!);
    return result;
  }

  Future<Fach> updateFach(Fach fach) async {
    final result = await _fachRepo.upsert(fach);
    _enrollLocalRev(result.id!, result.rev!);
    return result;
  }

  Future<ProjectSettings> updateProjectSettings(ProjectSettings s) async {
    final result = await _settingsRepo.update(s);
    _enrollLocalRev(result.id!, result.rev!);
    return result;
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // Optimistic write engine
  // ═══════════════════════════════════════════════════════════════════════════

  /// Apply a planned upsert to the in-memory indices and notify the affected
  /// cells, exactly mirroring [_processStundeUpsert] minus the lock/origin
  /// handling. Synchronous so a batch of these inside one tick collapses into
  /// a single frame of UI work.
  void _applyOptimisticStundeUpsert(Stunde planned) {
    final id = planned.id!;
    final affected = <CellKey>{};
    final old = _stundenById[id];
    if (old != null) affected.addAll(_deindexStunde(old));
    _indexStunde(planned);
    affected.addAll(_anchorKeysFor(planned));
    affected.addAll(
      _cellsForTeacherSlot(planned.teacherId, planned.day, planned.slot),
    );
    if (old != null &&
        (old.teacherId != planned.teacherId ||
            old.day != planned.day ||
            old.slot != planned.slot)) {
      affected.addAll(_cellsForTeacherSlot(old.teacherId, old.day, old.slot));
    }
    for (final key in affected) {
      _notifyCell(key);
    }
  }

  /// Mirror of [_processStundeDelete] for the optimistic path.
  void _applyOptimisticStundeDelete(String id) {
    final old = _stundenById[id];
    if (old == null) return;
    final affected = _deindexStunde(old);
    affected.addAll(_cellsForTeacherSlot(old.teacherId, old.day, old.slot));
    for (final key in affected) {
      _notifyCell(key);
    }
  }

  /// Replace the in-memory doc for [result.id] with the server-canonical
  /// version (which has the new rev), and update the same reference inside
  /// `_cells[key]` so that the buffered change-feed echo, when replayed on
  /// unlock, finds matching state and produces a CellState that compares
  /// equal — letting [ValueNotifier] short-circuit.
  void _replaceWithCanonical(Stunde result) {
    final id = result.id!;
    _stundenById[id] = result;
    final key = CellKey(result.klasseId, result.day, result.slot);
    final cellList = _cells[key];
    if (cellList != null) {
      final idx = cellList.indexWhere((s) => s.id == id);
      if (idx >= 0) cellList[idx] = result;
    }
  }

  /// Optimistic batch upsert. See the high-level flow doc above the write
  /// wrappers. [planned] must be a non-empty list of distinct doc ids.
  Future<List<Stunde>> _persistOptimisticUpserts(List<Stunde> planned) async {
    if (planned.isEmpty) return const [];

    // Open an undo transaction (reentrant — see [recordUndoable]). The
    // before-images are captured in the apply loop below.
    _history.begin('Bearbeiten');
    try {
      final groupsBefore = _byCouplingGroup.keys.toSet();
      final ids = [for (final p in planned) p.id!];

      // 1. Lock every affected id so change-feed echoes from our own writes
      //    are buffered until we've enrolled their canonical revs.
      for (final id in ids) {
        _lockManager.lock(id);
      }

      // 2. Optimistic apply — synchronous, repaints in this frame. Capture the
      //    pre-write doc (or null for a creation) for undo before mutating.
      for (final p in planned) {
        _history.record(p.id!, _stundenById[p.id!], p);
        _applyOptimisticStundeUpsert(p);
      }
      _recomputeRaumConflicts();
      _recomputeTeacherConflicts();
      _rebuildStundeCountByTeacher();
      _rebuildStundeCountByAnchorCell();
      if (!_setEquals(groupsBefore, _byCouplingGroup.keys.toSet())) {
        _rebuildCouplingGroupNumbers();
      }
      // Notify external observers (PreplanModel → class sidebar) of the wall
      // change now, in the same frame as the optimistic apply — don't wait on
      // the reconciliation echo, which is designed to be a visual no-op and
      // arrives an indeterminate time later. The later echo ticks this again,
      // but the recompute is idempotent. Without this, edits whose CellState
      // doesn't change the wall reactivity the sidebar relies on (e.g. a Fach
      // change on one teacher in a multi-teacher slot) leave the sidebar stale.
      _stundenRevisionNotifier.value++;

      // 3. Parallel puts. Sanity checks are suppressed for the duration —
      //    multi-doc batches (swap, coupling shift) can briefly leave the DB
      //    with duplicate cell positions while the puts interleave.
      List<Stunde> results;
      _sanityPauseDepth++;
      try {
        results = await Future.wait([
          for (final p in planned) _db.put(p).then((d) => d as Stunde),
        ]);
      } catch (e, st) {
        _sanityPauseDepth--;
        // The recorded deltas describe state the reload is about to discard —
        // abort so the pending `end()` doesn't commit them as an undo entry.
        _history.abortOpen();
        // Locks dropped inside the reload; do not unlock here (state cleared).
        await _failSafeReload(error: e, stack: st);
        rethrow;
      }
      _sanityPauseDepth--;

      // 4. Replace optimistic docs with canonical (now with real revs) and
      //    enroll the revs — must happen before unlock so the buffered echo
      //    classifies as local and finds matching in-memory state.
      for (final r in results) {
        _replaceWithCanonical(r);
        _enrollLocalRev(r.id!, r.rev!);
      }

      // 5. Unlock — replays buffered echoes. Each lands as deindex+reindex of
      //    the same canonical doc, producing an ==-equal CellState, so the
      //    notifier doesn't fire and no extra rebuild happens.
      for (final id in ids) {
        _lockManager.unlock(id);
      }

      // 6. Arm the settled-state semantic check (debounced — this write may
      //    still be replicating out and back).
      _scheduleSemanticSanityCheck();

      return results;
    } finally {
      _history.end();
    }
  }

  /// Optimistic single-doc delete. Same lock/apply/persist/unlock dance as
  /// [_persistOptimisticUpserts] but tailored to a tombstone.
  Future<void> _persistOptimisticDelete(Stunde target) async {
    final id = target.id;
    final rev = target.rev;
    if (id == null || rev == null) return;

    _history.begin('Löschen');
    try {
      final groupsBefore = _byCouplingGroup.keys.toSet();

      _lockManager.lock(id);

      // Capture the pre-delete doc for undo (after = null → un-delete on undo).
      _history.record(id, _stundenById[id] ?? target, null);
      _applyOptimisticStundeDelete(id);
      _recomputeRaumConflicts();
      _recomputeTeacherConflicts();
      _rebuildStundeCountByTeacher();
      _rebuildStundeCountByAnchorCell();
      if (!_setEquals(groupsBefore, _byCouplingGroup.keys.toSet())) {
        _rebuildCouplingGroupNumbers();
      }
      // Notify observers (PreplanModel → class sidebar) in the same frame as
      // the optimistic apply; see [_persistOptimisticUpserts] for why we don't
      // rely on the reconciliation echo.
      _stundenRevisionNotifier.value++;

      String tombstoneRev;
      try {
        tombstoneRev = await _db.remove(id, rev);
      } catch (e, st) {
        _history.abortOpen();
        await _failSafeReload(error: e, stack: st);
        rethrow;
      }

      // Enroll the tombstone rev so the change-feed echo classifies as local.
      _enrollLocalRev(id, tombstoneRev);
      _lockManager.unlock(id);

      _scheduleSemanticSanityCheck();
    } finally {
      _history.end();
    }
  }

  /// Last-resort recovery: drop all in-memory state and re-seed from the DB.
  /// Triggered when an optimistic write throws (CouchDB conflict, local
  /// storage failure). Surfaces a [fatalReloads] event so the wall can show
  /// the user that something was lost.
  ///
  /// **Coalesced**: a reload requested while another is still running joins
  /// the running one instead of starting a second pass. Overlapping reloads
  /// used to seed every index twice (each klasse rendered as two columns) and
  /// leave the loser's changes subscription live, double-delivering every
  /// later change. Joining loses nothing: [init] captures its `since`
  /// sequence *before* querying, so anything the second trigger saw is
  /// replayed by the restarted feed.
  Future<void> _failSafeReload({Object? error, StackTrace? stack}) {
    final running = _reloadInFlight;
    if (running != null) {
      _log.severe(
        'fail-safe reload already running — joining it',
        error,
        stack,
      );
      return running;
    }
    late final Future<void> run;
    run = _runFailSafeReload(error: error, stack: stack).whenComplete(() {
      if (identical(_reloadInFlight, run)) _reloadInFlight = null;
    });
    _reloadInFlight = run;
    return run;
  }

  /// Drop every primary and derived index. Called at the top of [init] so a
  /// re-seed never stacks on existing entries; the notifiers keep their last
  /// values until [init] republishes them.
  void _clearIndices() {
    _klassenById.clear();
    _klasseOrderList.clear();
    _stundenById.clear();
    _lehrerById.clear();
    _fachById.clear();
    _raumById.clear();
    _attributeCategoriesById.clear();
    _attributesById.clear();
    _settings = null;

    _cells.clear();
    _byCouplingGroup.clear();
    _conflictIndex.clear();
    _raumIndex.clear();
    _lehrerCells.clear();
    _fachCells.clear();
    _stundeEffectiveRaum.clear();
  }

  Future<void> _runFailSafeReload({Object? error, StackTrace? stack}) async {
    _log.severe('fail-safe reload triggered', error, stack);

    // Tear down any pending state — we're about to replace everything
    // atomically via [init], which also cancels the changes subscription and
    // clears every index before re-seeding.
    _pendingChanges.clear();
    _flushScheduled = false;
    _lockManager.clear();
    _localRevs.clear();
    _sanityPauseDepth = 0;
    _sanitySettleTimer?.cancel();
    _sanitySettleTimer = null;

    // Undo/redo history references docs and revs that the reload invalidates.
    // Abort any in-flight transaction and drop both stacks.
    _history.abortOpen();
    _history.clear();

    // Re-seed everything (also restarts the changes subscription). The
    // in-memory layout doc is deliberately *not* cleared here: firing
    // `userLayout` mid-reload makes the wall re-compose its columns against
    // the (momentarily empty) klasse index and flash the empty-wall hint.
    // [init] re-projects it from the settings service.
    await init();

    // Tell the wall something went wrong so it can show a SnackBar.
    if (!_fatalReloadCtrl.isClosed) _fatalReloadCtrl.add(null);
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // Lock protocol
  // ═══════════════════════════════════════════════════════════════════════════

  void lock(String stundeId) => _lockManager.lock(stundeId);

  void unlock(String stundeId) => _lockManager.unlock(stundeId);

  bool isLocked(String stundeId) => _lockManager.isLocked(stundeId);

  /// Brackets a multi-step op whose intermediate DB state may transiently
  /// violate invariants (e.g. swap: write target → src cell while src still
  /// occupies that position). Per-batch sanity checks scheduled by
  /// [_processBatch] are suppressed for the duration; one check fires once
  /// the outermost bracket releases so any corruption the op itself
  /// introduces still surfaces. Reentrant via depth counting.
  Future<T> withSuppressedSanityChecks<T>(Future<T> Function() body) async {
    // Compound wall gestures (swap, replace, coupling-aware delete) bracket
    // their multi-doc writes here, so this doubles as the undo-transaction
    // boundary — every write inside [body] folds into one undo entry. Replay
    // and boot-heal also pass through here, but recording is suspended then so
    // begin/end are no-ops.
    _history.begin('Bearbeiten');
    _sanityPauseDepth++;
    try {
      return await body();
    } finally {
      _sanityPauseDepth--;
      if (_sanityPauseDepth == 0) _scheduleSemanticSanityCheck();
      _history.end();
    }
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // Changes dispatch (private)
  // ═══════════════════════════════════════════════════════════════════════════

  void _onChangeEntry(ChangeEntry entry) {
    _pendingChanges.add(entry);
    if (!_flushScheduled) {
      _flushScheduled = true;
      scheduleMicrotask(_flushPendingChanges);
    }
  }

  void _flushPendingChanges() {
    _flushScheduled = false;
    if (_disposed) return;
    final batch = List<ChangeEntry>.of(_pendingChanges);
    _pendingChanges.clear();
    _processBatch(batch);
  }

  void _processBatch(List<ChangeEntry> batch) {
    final groupsBefore = _byCouplingGroup.keys.toSet();
    // Classify each entry by doc type and upsert/delete, then process
    // in the ordering mandated by the plan.
    final settingsEntries = <ChangeEntry>[];
    final klasseUpserts = <ChangeEntry>[];
    final klasseDeletes = <ChangeEntry>[];
    final lehrerEntries = <ChangeEntry>[];
    final fachEntries = <ChangeEntry>[];
    final raumEntries = <ChangeEntry>[];
    final stundeUpserts = <ChangeEntry>[];
    final stundeDeletes = <ChangeEntry>[];
    final attributeCategoryEntries = <ChangeEntry>[];
    final attributeEntries = <ChangeEntry>[];

    for (final entry in batch) {
      final docType = _classifyDocType(entry);
      switch (docType) {
        case _DocType.projectSettings:
          settingsEntries.add(entry);
        case _DocType.klasse:
          (entry.deleted ? klasseDeletes : klasseUpserts).add(entry);
        case _DocType.lehrer:
          lehrerEntries.add(entry);
        case _DocType.fach:
          fachEntries.add(entry);
        case _DocType.raum:
          raumEntries.add(entry);
        case _DocType.stunde:
          (entry.deleted ? stundeDeletes : stundeUpserts).add(entry);
        case _DocType.attributeCategory:
          attributeCategoryEntries.add(entry);
        case _DocType.attribute:
          attributeEntries.add(entry);
        case _DocType.userWallLayout:
          break; // legacy doc — layout now flows through UserSettingsService.
        case null:
          break; // design docs, migration docs, etc.
      }
    }

    final affectedCells = <CellKey>{};
    var klasseOrderChanged = false;

    // Process in plan-mandated order.
    for (final e in settingsEntries) {
      _processSettings(e);
    }
    for (final e in klasseUpserts) {
      if (_processKlasseUpsert(e)) klasseOrderChanged = true;
    }
    for (final e in lehrerEntries) {
      affectedCells.addAll(_processLehrer(e));
    }
    if (lehrerEntries.isNotEmpty) _rebuildLehrerList();
    for (final e in fachEntries) {
      affectedCells.addAll(_processFach(e));
    }
    if (fachEntries.isNotEmpty) _rebuildFachList();
    for (final e in raumEntries) {
      _processRaum(e);
    }
    if (raumEntries.isNotEmpty) _rebuildRaumList();
    for (final e in attributeCategoryEntries) {
      _processAttributeCategory(e);
    }
    if (attributeCategoryEntries.isNotEmpty) {
      _rebuildAttributeCategoryList();
    }
    for (final e in attributeEntries) {
      _processAttribute(e);
    }
    if (attributeEntries.isNotEmpty) {
      _rebuildAttributeList();
      // Factor edits change every per-teacher weighted total — rebuild so
      // the sidebar's Stundendifferenz reflects the new factor immediately.
      _rebuildStundeCountByTeacher();
    }
    for (final e in stundeUpserts) {
      affectedCells.addAll(_processStundeUpsert(e));
    }
    for (final e in stundeDeletes) {
      affectedCells.addAll(_processStundeDelete(e));
    }
    for (final e in klasseDeletes) {
      if (_processKlasseDelete(e)) klasseOrderChanged = true;
    }

    // Notify klasseOrder if changed.
    if (klasseOrderChanged) {
      _klasseOrderNotifier.value = List.unmodifiable(_klasseOrderList);
    }

    // Rebuild affected cell notifiers.
    for (final key in affectedCells) {
      _notifyCell(key);
    }

    // Recompute room conflicts whenever stunden or klassen changed.
    _recomputeRaumConflicts();
    _recomputeTeacherConflicts();

    // Rebuild stunde count per teacher when stunden changed. The per-klasse
    // and per-room counters share the same rebuild trigger and additionally
    // refresh when a klasse upsert changes its klassenRaumId (the inherited-
    // room recompute path) — done unconditionally here because [klasseUpserts]
    // is small and rebuilding the count is O(stunden). Klasse upserts also
    // trigger the per-teacher rebuild so a lehrerStundenFaktor edit reflows
    // the Stundendifferenz immediately.
    if (stundeUpserts.isNotEmpty ||
        stundeDeletes.isNotEmpty ||
        klasseUpserts.isNotEmpty) {
      _rebuildStundeCountByTeacher();
    }
    if (stundeUpserts.isNotEmpty ||
        stundeDeletes.isNotEmpty ||
        klasseUpserts.isNotEmpty ||
        klasseDeletes.isNotEmpty) {
      _rebuildStundeCountByAnchorCell();
    }

    // Re-number coupling groups if the set of groupIds changed.
    final groupsAfter = _byCouplingGroup.keys.toSet();
    if (!_setEquals(groupsBefore, groupsAfter)) {
      _rebuildCouplingGroupNumbers();
    }

    // Structural integrity check: drift between `_stundenById`
    // (authoritative) and the derived indices (`_cells`, `_conflictIndex`,
    // `_raumIndex`, `_byCouplingGroup`, `_stundeEffectiveRaum`). This tier is
    // *always* valid after a batch — it only asserts that our own bookkeeping
    // matches the docs we hold, no matter which prefix of a remote
    // transaction the batch carried. A violation throws [IntegrityViolation];
    // we catch it here so the wall doesn't crash, surface a [fatalReloads]
    // event, and schedule a [_failSafeReload] to rebuild from the DB. The
    // original exception is re-thrown into a
    // `Zone.current.handleUncaughtError` call so the bug shows up in crash
    // reporters / `flutter logs` even though we recover.
    if (SanityChecker.enabled && _sanityPauseDepth == 0) {
      try {
        _verifyInMemoryIntegrity();
      } on IntegrityViolation catch (e, st) {
        _log.severe(
          'IntegrityViolation in _processBatch — scheduling failsafe reload',
          e,
          st,
        );
        Zone.current.handleUncaughtError(e, st);
        unawaited(_failSafeReload(error: e, stack: st));
        // Skip the semantic check — the indices are already known-bad and the
        // reload re-seeds them. The next settle gets a clean run.
        return;
      }
    }

    // Semantic invariants (coupling shape, unique teacher per cell, refs,
    // ranges) are *not* checked here: this batch may hold half of another
    // instance's group-atomic write. Arm the debounce instead.
    _scheduleSemanticSanityCheck();

    // Tick the stunde-revision so external observers (PreplanModel) recompute.
    _stundenRevisionNotifier.value++;
  }

  /// Audit every derived index against `_stundenById`. Throws
  /// [IntegrityViolation] on the first drift seen so a single bug doesn't
  /// drown the log in cascade errors. Each check uses a stable `kind`
  /// tag for grepping recurring failures.
  ///
  /// Invariants:
  ///   * Every stunde is in its klasse-cell, lehrer-cell, and effective
  ///     raum-cell (if any) — exactly once.
  ///   * Every cell list entry is backed by a live stunde at the same
  ///     position under the cell's anchor kind.
  ///   * `_stundeEffectiveRaum[id]` matches the recomputed effective
  ///     room (`stunde.raumId ?? klasse.klassenRaumId`).
  ///   * `_conflictIndex[(teacherId, day, slot)]` contains exactly the
  ///     stunde ids booking that teacher at that slot.
  ///   * `_raumIndex[(raumId, day, slot)]` contains exactly the stunde
  ///     ids whose effective room matches.
  ///   * `_byCouplingGroup[gid]` contains exactly the ids of stunden with
  ///     `couplingGroupId == gid`.
  ///   * `_klasseOrderList` matches `_klassenById.keys` as a set.
  void _verifyInMemoryIntegrity() {
    // Klasse-order ↔ klassenById parity. The list may be reordered for
    // display, but the *set* of ids has to match exactly.
    if (_klasseOrderList.length != _klassenById.length ||
        _klasseOrderList.toSet().length != _klasseOrderList.length ||
        !_klasseOrderList.every(_klassenById.containsKey)) {
      throw IntegrityViolation(
        'klasseOrder/byId-mismatch',
        'list=${_klasseOrderList.length} byId=${_klassenById.length}',
      );
    }

    // Per-stunde derived-index parity.
    final expectedConflict = <(String, int, int), Set<String>>{};
    final expectedRaum = <(String, int, int), Set<String>>{};
    final expectedCoupling = <String, Set<String>>{};
    for (final entry in _stundenById.entries) {
      final id = entry.key;
      final s = entry.value;

      // Cell membership: klasse, lehrer, raum (effective).
      final klasseKey = CellKey.klasse(s.klasseId, s.day, s.slot);
      if (!(_cells[klasseKey]?.any((x) => x.id == id) ?? false)) {
        throw IntegrityViolation(
          'cell-missing-klasse',
          'stunde=$id expected in $klasseKey',
        );
      }
      final lehrerKey = CellKey.lehrer(s.teacherId, s.day, s.slot);
      if (!(_cells[lehrerKey]?.any((x) => x.id == id) ?? false)) {
        throw IntegrityViolation(
          'cell-missing-lehrer',
          'stunde=$id expected in $lehrerKey',
        );
      }
      final expectedEff = s.raumId ?? _klassenById[s.klasseId]?.klassenRaumId;
      if (_stundeEffectiveRaum[id] != expectedEff) {
        throw IntegrityViolation(
          'effectiveRaum-mismatch',
          'stunde=$id recorded=${_stundeEffectiveRaum[id]} expected=$expectedEff',
        );
      }
      if (expectedEff != null) {
        final raumKey = CellKey.raum(expectedEff, s.day, s.slot);
        if (!(_cells[raumKey]?.any((x) => x.id == id) ?? false)) {
          throw IntegrityViolation(
            'cell-missing-raum',
            'stunde=$id expected in $raumKey',
          );
        }
        expectedRaum
            .putIfAbsent((expectedEff, s.day, s.slot), () => {})
            .add(id);
      }

      // Build expected derived indices for comparison below.
      expectedConflict
          .putIfAbsent((s.teacherId, s.day, s.slot), () => {})
          .add(id);
      final gid = s.couplingGroupId;
      if (gid != null) {
        expectedCoupling.putIfAbsent(gid, () => {}).add(id);
      }
    }

    // Reverse direction: every cell entry is backed by a live stunde at
    // the expected position under the cell's anchor.
    for (final entry in _cells.entries) {
      final key = entry.key;
      for (final s in entry.value) {
        final id = s.id;
        if (id == null || !_stundenById.containsKey(id)) {
          throw IntegrityViolation(
            'cell-orphan',
            'cell=$key holds stale stunde=$id',
          );
        }
        final live = _stundenById[id]!;
        if (live.day != key.day || live.slot != key.slot) {
          throw IntegrityViolation(
            'cell-position-mismatch',
            'cell=$key stunde=$id live=(d${live.day},s${live.slot})',
          );
        }
        final anchor = key.anchor;
        final anchorOk = switch (anchor) {
          KlasseAnchor() => live.klasseId == anchor.id,
          LehrerAnchor() => live.teacherId == anchor.id,
          RaumAnchor() => _stundeEffectiveRaum[id] == anchor.id,
        };
        if (!anchorOk) {
          throw IntegrityViolation(
            'cell-anchor-mismatch',
            'cell=$key stunde=$id live klasse=${live.klasseId} '
                'teacher=${live.teacherId} eff=${_stundeEffectiveRaum[id]}',
          );
        }
      }
    }

    // _conflictIndex parity (stundeIds per (teacherId,day,slot)).
    if (_conflictIndex.length != expectedConflict.length) {
      throw IntegrityViolation(
        'conflictIndex-key-count',
        'actual=${_conflictIndex.length} expected=${expectedConflict.length}',
      );
    }
    for (final entry in expectedConflict.entries) {
      final actual = _conflictIndex[entry.key];
      if (actual == null || !_setEquals(actual, entry.value)) {
        throw IntegrityViolation(
          'conflictIndex-set-mismatch',
          'key=${entry.key} actual=$actual expected=${entry.value}',
        );
      }
    }

    // _raumIndex parity (stundeIds per (raumId,day,slot)).
    if (_raumIndex.length != expectedRaum.length) {
      throw IntegrityViolation(
        'raumIndex-key-count',
        'actual=${_raumIndex.length} expected=${expectedRaum.length}',
      );
    }
    for (final entry in expectedRaum.entries) {
      final actual = _raumIndex[entry.key];
      if (actual == null || !_setEquals(actual, entry.value)) {
        throw IntegrityViolation(
          'raumIndex-set-mismatch',
          'key=${entry.key} actual=$actual expected=${entry.value}',
        );
      }
    }

    // _byCouplingGroup parity.
    if (_byCouplingGroup.length != expectedCoupling.length) {
      throw IntegrityViolation(
        'couplingGroup-key-count',
        'actual=${_byCouplingGroup.length} expected=${expectedCoupling.length}',
      );
    }
    for (final entry in expectedCoupling.entries) {
      final actual = _byCouplingGroup[entry.key];
      if (actual == null || !_setEquals(actual, entry.value)) {
        throw IntegrityViolation(
          'couplingGroup-set-mismatch',
          'group=${entry.key} actual=$actual expected=${entry.value}',
        );
      }
    }
    // The coupling-*content* invariant (well-formed cross-class same-slot
    // pair) is deliberately NOT checked here — it is semantic, not
    // structural, and a batch can hold a coupled pair mid-move or
    // mid-delete. It runs in [_verifySemanticInvariants] once the stream
    // settles.
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // Semantic invariants (settled state only)
  // ═══════════════════════════════════════════════════════════════════════════

  /// (Re)arm the debounced semantic check. Every batch pushes the deadline
  /// out, so the check runs exactly once per quiet period instead of once per
  /// batch — which is both the correctness fix (a mid-stream state is not a
  /// defined state) and a large win during a plan apply, where dozens of
  /// batches used to each start a full scan.
  void _scheduleSemanticSanityCheck() {
    if (!SanityChecker.enabled || _disposed) return;
    _sanitySettleTimer?.cancel();
    _sanitySettleTimer = Timer(_sanitySettleDelay, () {
      _sanitySettleTimer = null;
      // A compound gesture is still open (its intermediate state is allowed
      // to violate invariants) — re-arm and check after it releases.
      if (_sanityPauseDepth > 0) {
        _scheduleSemanticSanityCheck();
        return;
      }
      _verifySemanticInvariants();
    });
  }

  /// Everything the [SanityChecker] validates, read straight from the
  /// in-memory indices — one consistent instant, no view queries, no awaits.
  SanitySnapshot _sanitySnapshot() => SanitySnapshot(
    stunden: _stundenById.values.toList(growable: false),
    klasseIds: _klassenById.keys.toSet(),
    lehrerIds: _lehrerById.keys.toSet(),
    fachIds: _fachById.keys.toSet(),
    attributeIds: _attributesById.keys.toSet(),
    attributeCategoryIds: _attributeCategoriesById.keys.toSet(),
    attributes: _attributesById.values.toList(growable: false),
    settings: _settings,
  );

  /// Run the semantic invariants over the settled state: the coupling-group
  /// shape plus everything in [SanityChecker].
  ///
  /// A violation here is **real corruption** (the stream has stopped moving,
  /// so it is no longer a half-arrived transaction) — but it is *not* index
  /// drift, so a [_failSafeReload] would only re-read the same bad docs and
  /// re-trip the check in a loop. We therefore report loudly (severe log +
  /// `Zone.current.handleUncaughtError`, so crash reporters still see it) and
  /// leave the wall running on the data the user can actually see and fix.
  void _verifySemanticInvariants() {
    if (!SanityChecker.enabled || _disposed) return;
    try {
      for (final entry in _byCouplingGroup.entries) {
        final members = [for (final id in entry.value) ?_stundenById[id]];
        final violation = couplingGroupViolation(members);
        if (violation != null) {
          throw SanityViolation(
            'coupling group ${entry.key} inconsistent ($violation); '
            'members=${[for (final m in members) m.id]}',
          );
        }
      }
      _sanityChecker.runAll(_sanitySnapshot());
    } on SanityViolation catch (e, st) {
      _log.severe('SanityViolation on settled state', e, st);
      if (!_sanityViolationCtrl.isClosed) _sanityViolationCtrl.add(e);
      Zone.current.handleUncaughtError(e, st);
    }
  }

  /// Public counterpart of `_failSafeReload`: callable from outside the
  /// model when the caller has evidence of drift (e.g. a SanityChecker
  /// violation from a probe) and wants to recover without crashing. The
  /// reload is asynchronous; consumers should listen on [fatalReloads]
  /// for completion.
  Future<void> resyncFromDb({String? reason}) {
    return _failSafeReload(
      error: reason != null
          ? IntegrityViolation('manual-resync', reason)
          : null,
    );
  }

  /// Scans all indexed stunden, determines which have an effective-room
  /// conflict (same raumId in the same day+slot but a different klasseId),
  /// and pushes boolean updates to [_raumConflictNotifiers].
  ///
  /// Effective room = `stunde.raumId ?? klasse.klassenRaumId`.
  /// Called at end of every [_processBatch] and once during [init].
  void _recomputeRaumConflicts() {
    // (raumId, day, slot) → Set<stundeId>
    final Map<(String, int, int), Set<String>> slotRaumMap = {};
    for (final stunde in _stundenById.values) {
      final id = stunde.id;
      if (id == null) continue;
      final klasse = _klassenById[stunde.klasseId];
      final effectiveRaumId = stunde.raumId ?? klasse?.klassenRaumId;
      if (effectiveRaumId == null) continue;
      slotRaumMap
          .putIfAbsent((effectiveRaumId, stunde.day, stunde.slot), () => {})
          .add(id);
    }

    // Publish the full slot→room index for drag-time conflict queries.
    _raumIndex
      ..clear()
      ..addAll(slotRaumMap);

    // A pair within a slot-room bucket conflicts when it crosses klassen and
    // is not time-disjoint by attributes (mutually exclusive attributes from
    // one category never co-occur — see [attributesTimeDisjoint]).
    final Set<String> conflicting = {};
    for (final ids in slotRaumMap.values) {
      if (ids.length < 2) continue;
      final members = [for (final id in ids) ?_stundenById[id]];
      for (var i = 0; i < members.length; i++) {
        for (var j = i + 1; j < members.length; j++) {
          final a = members[i];
          final b = members[j];
          if (a.klasseId == b.klasseId) continue;
          if (attributesTimeDisjoint(a.attributeIds, b.attributeIds)) continue;
          conflicting.add(a.id!);
          conflicting.add(b.id!);
        }
      }
    }

    // Update every notifier that already exists, and seed new ones lazily.
    final allTracked = {...conflicting, ..._raumConflictNotifiers.keys};
    for (final id in allTracked) {
      _raumConflictNotifierFor(id).value = conflicting.contains(id);
    }
  }

  /// Scans all indexed stunden, determines which have a teacher conflict
  /// (same teacher booked in >1 Klasse in the same day+slot), and pushes
  /// boolean updates to [_teacherConflictNotifiers]. Mirrors
  /// [_recomputeRaumConflicts]; called from the same hooks.
  void _recomputeTeacherConflicts() {
    // Bucket by (teacherId, day, slot), then flag pairs that cross klassen
    // and are not time-disjoint by attributes — mirrors the pairwise rule in
    // [_recomputeRaumConflicts].
    final Map<(String, int, int), List<Stunde>> buckets = {};
    for (final stunde in _stundenById.values) {
      if (stunde.id == null) continue;
      buckets
          .putIfAbsent((stunde.teacherId, stunde.day, stunde.slot), () => [])
          .add(stunde);
    }
    final Set<String> conflicting = {};
    for (final bucket in buckets.values) {
      if (bucket.length < 2) continue;
      for (var i = 0; i < bucket.length; i++) {
        for (var j = i + 1; j < bucket.length; j++) {
          final a = bucket[i];
          final b = bucket[j];
          if (a.klasseId == b.klasseId) continue;
          if (attributesTimeDisjoint(a.attributeIds, b.attributeIds)) continue;
          conflicting.add(a.id!);
          conflicting.add(b.id!);
        }
      }
    }
    final allTracked = {...conflicting, ..._teacherConflictNotifiers.keys};
    for (final id in allTracked) {
      _teacherConflictNotifierFor(id).value = conflicting.contains(id);
    }
  }

  void _rebuildCouplingGroupNumbers() {
    final sorted = _byCouplingGroup.keys.toList()..sort();
    final numbers = <String, int>{};
    for (var i = 0; i < sorted.length; i++) {
      numbers[sorted[i]] = i + 1;
    }
    _couplingGroupNumbersNotifier.value = Map.unmodifiable(numbers);
  }

  void _rebuildLehrerList() {
    final list = _lehrerById.values.toList()
      ..sort((a, b) => a.shortName.compareTo(b.shortName));
    _lehrerListNotifier.value = List.unmodifiable(list);
  }

  void _rebuildFachList() {
    final list = _fachById.values.toList()
      ..sort((a, b) => a.shortName.compareTo(b.shortName));
    _fachListNotifier.value = List.unmodifiable(list);
  }

  void _rebuildRaumList() {
    final list = _raumById.values.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    _raumListNotifier.value = List.unmodifiable(list);
  }

  void _rebuildStundeCountByTeacher() {
    final weights = <String, double>{};
    for (final s in _stundenById.values) {
      weights[s.teacherId] = (weights[s.teacherId] ?? 0.0) + stundeValue(s);
    }
    _stundeCountByTeacherNotifier.value = Map.unmodifiable(weights);
  }

  /// Count distinct `(day, slot)` cells per klasse and per effective room.
  /// Multiple stunden in the same cell (multi-teacher slot, coupling) count
  /// as one occupied slot — that matches the visual "how many slots have
  /// content" semantics the header counter is meant to convey.
  void _rebuildStundeCountByAnchorCell() {
    final byKlasse = <String, Set<(int, int)>>{};
    final byRoom = <String, Set<(int, int)>>{};
    for (final s in _stundenById.values) {
      byKlasse.putIfAbsent(s.klasseId, () => {}).add((s.day, s.slot));
      final eff = s.raumId ?? _klassenById[s.klasseId]?.klassenRaumId;
      if (eff != null) {
        byRoom.putIfAbsent(eff, () => {}).add((s.day, s.slot));
      }
    }
    _stundeCountByKlasseNotifier.value = Map.unmodifiable({
      for (final entry in byKlasse.entries) entry.key: entry.value.length,
    });
    _stundeCountByRoomNotifier.value = Map.unmodifiable({
      for (final entry in byRoom.entries) entry.key: entry.value.length,
    });
  }

  void _rebuildAttributeCategoryList() {
    final list = _attributeCategoriesById.values.toList()
      ..sort((a, b) => a.order.compareTo(b.order));
    _attributeCategoryListNotifier.value = List.unmodifiable(list);
  }

  void _rebuildAttributeList() {
    final list = _attributesById.values.toList()
      ..sort((a, b) {
        final c = a.categoryId.compareTo(b.categoryId);
        if (c != 0) return c;
        return a.order.compareTo(b.order);
      });
    _attributeListNotifier.value = List.unmodifiable(list);
  }

  static bool _setEquals(Set<String> a, Set<String> b) {
    if (a.length != b.length) return false;
    for (final x in a) {
      if (!b.contains(x)) return false;
    }
    return true;
  }

  _DocType? _classifyDocType(ChangeEntry entry) {
    // For non-deleted entries the doc carries the discriminator.
    final doc = entry.doc;
    if (doc is ProjectSettings) return _DocType.projectSettings;
    if (doc is Klasse) return _DocType.klasse;
    if (doc is Lehrer) return _DocType.lehrer;
    if (doc is Fach) return _DocType.fach;
    if (doc is Raum) return _DocType.raum;
    if (doc is Stunde) return _DocType.stunde;
    if (doc is AttributeCategory) return _DocType.attributeCategory;
    if (doc is Attribute) return _DocType.attribute;
    if (doc is UserWallLayout) return _DocType.userWallLayout;

    // For tombstones (deleted, doc may be plain CouchDocumentBase), look up
    // the id in our indices.
    if (entry.deleted) {
      final id = entry.id;
      if (id == ProjectSettings.singletonId) return _DocType.projectSettings;
      if (_klassenById.containsKey(id)) return _DocType.klasse;
      if (_lehrerById.containsKey(id)) return _DocType.lehrer;
      if (_fachById.containsKey(id)) return _DocType.fach;
      if (_raumById.containsKey(id)) return _DocType.raum;
      if (_stundenById.containsKey(id)) return _DocType.stunde;
      if (_attributeCategoriesById.containsKey(id)) {
        return _DocType.attributeCategory;
      }
      if (_attributesById.containsKey(id)) return _DocType.attribute;
      if (_userLayoutDoc?.id == id) return _DocType.userWallLayout;
    }
    return null;
  }

  // ── Settings ──────────────────────────────────────────────────────────────

  void _processSettings(ChangeEntry entry) {
    if (entry.deleted) {
      _settings = null;
    } else if (entry.doc is ProjectSettings) {
      _settings = entry.doc as ProjectSettings;
    }
    _settingsNotifier.value = _settings;
  }

  // ── Klasse ────────────────────────────────────────────────────────────────

  bool _processKlasseUpsert(ChangeEntry entry) {
    final klasse = entry.doc as Klasse;
    final id = klasse.id!;
    final isRemote = !_isLocalRev(id, _latestRev(entry));

    final oldKlassenRaumId = _klassenById[id]?.klassenRaumId;
    _deindexKlasse(id);
    _indexKlasse(klasse);
    _klasseNotifierFor(id).value = klasse;

    // When the inherited room changes, every Stunde of this klasse with
    // `raumId == null` switches its effective room — re-anchor those in
    // [_cells] under the new raum key (and out of the old one). Klasse cells
    // are unaffected because their key is (klasse, day, slot).
    if (oldKlassenRaumId != klasse.klassenRaumId) {
      for (final stunde in _stundenById.values) {
        if (stunde.klasseId != id || stunde.raumId != null) continue;
        final recordedEff = _stundeEffectiveRaum[stunde.id!];
        if (recordedEff != null) {
          _removeStundeFromCell(
            CellKey.raum(recordedEff, stunde.day, stunde.slot),
            stunde.id!,
          );
        }
        _stundeEffectiveRaum[stunde.id!] = klasse.klassenRaumId;
        if (klasse.klassenRaumId != null) {
          _addStundeToCell(
            CellKey.raum(klasse.klassenRaumId!, stunde.day, stunde.slot),
            stunde,
          );
        }
      }
    }

    if (isRemote) {
      // Klasse changes don't map to a single cell; no RemoteChange emission.
    }
    return true; // order potentially changed
  }

  bool _processKlasseDelete(ChangeEntry entry) {
    final id = entry.id;
    _deindexKlasse(id);
    _klasseNotifierFor(id).value = null;
    return true;
  }

  // ── Lehrer ────────────────────────────────────────────────────────────────

  Set<CellKey> _processLehrer(ChangeEntry entry) {
    final id = entry.id;
    final isRemote = !_isLocalRev(id, _latestRev(entry));
    final affected = <CellKey>{};

    if (entry.deleted) {
      affected.addAll(_lehrerCells[id] ?? {});
      _lehrerById.remove(id);
      _lehrerNotifierFor(id).value = null;
    } else if (entry.doc is Lehrer) {
      final lehrer = entry.doc as Lehrer;
      _lehrerById[id] = lehrer;
      affected.addAll(_lehrerCells[id] ?? {});
      _lehrerNotifierFor(id).value = lehrer;
    }

    if (isRemote && affected.isNotEmpty) {
      for (final cell in affected) {
        _remoteChangesCtrl.add(
          RemoteChange(cell: cell, kind: ChangeKind.upserted),
        );
      }
    }
    return affected;
  }

  // ── Fach ──────────────────────────────────────────────────────────────────

  Set<CellKey> _processFach(ChangeEntry entry) {
    final id = entry.id;
    final isRemote = !_isLocalRev(id, _latestRev(entry));
    final affected = <CellKey>{};

    if (entry.deleted) {
      affected.addAll(_fachCells[id] ?? {});
      _fachById.remove(id);
      _fachNotifierFor(id).value = null;
    } else if (entry.doc is Fach) {
      final fach = entry.doc as Fach;
      _fachById[id] = fach;
      affected.addAll(_fachCells[id] ?? {});
      _fachNotifierFor(id).value = fach;
    }

    if (isRemote && affected.isNotEmpty) {
      for (final cell in affected) {
        _remoteChangesCtrl.add(
          RemoteChange(cell: cell, kind: ChangeKind.upserted),
        );
      }
    }
    return affected;
  }

  // ── Raum ──────────────────────────────────────────────────────────────────

  void _processRaum(ChangeEntry entry) {
    final id = entry.id;
    if (entry.deleted) {
      _raumById.remove(id);
      _raumNotifierFor(id).value = null;
    } else if (entry.doc is Raum) {
      final raum = entry.doc as Raum;
      _raumById[id] = raum;
      _raumNotifierFor(id).value = raum;
    }
  }

  // ── AttributeCategory / Attribute ─────────────────────────────────────────
  //
  // Attribute master-data changes (rename, factor edit, delete) do not by
  // themselves change which Stunden exist or where they sit, so they don't
  // dirty cell notifiers. The badge widget subscribes to [attributeFor] and
  // the per-Lehrer hour total subscribes to [attributeListListenable], so
  // those re-render automatically when the per-id notifier or list fires.

  void _processAttributeCategory(ChangeEntry entry) {
    final id = entry.id;
    if (entry.deleted) {
      _attributeCategoriesById.remove(id);
      _attributeCategoryNotifierFor(id).value = null;
    } else if (entry.doc is AttributeCategory) {
      final cat = entry.doc as AttributeCategory;
      _attributeCategoriesById[id] = cat;
      _attributeCategoryNotifierFor(id).value = cat;
    }
  }

  void _processAttribute(ChangeEntry entry) {
    final id = entry.id;
    if (entry.deleted) {
      _attributesById.remove(id);
      _attributeNotifierFor(id).value = null;
    } else if (entry.doc is Attribute) {
      final attr = entry.doc as Attribute;
      _attributesById[id] = attr;
      _attributeNotifierFor(id).value = attr;
    }
  }

  // ── Stunde ────────────────────────────────────────────────────────────────

  Set<CellKey> _processStundeUpsert(ChangeEntry entry) {
    final stunde = entry.doc as Stunde;
    final id = stunde.id!;
    final rev = _latestRev(entry);
    final isRemote = !_isLocalRev(id, rev);

    _log.fine(
      '_processStundeUpsert: $id rev=$rev isRemote=$isRemote '
      '(day=${stunde.day} slot=${stunde.slot})',
    );

    // A remote edit to a doc we have queued for undo/redo makes the history
    // ambiguous — drop it (see [WallHistory.noteRemoteChange]).
    if (isRemote) _history.noteRemoteChange(id);

    // Check lock — if this stunde is locked, buffer the event.
    if (_lockManager.isLocked(id)) {
      _log.fine('  → buffered (locked)');
      _lockManager.buffer(id, entry);
      return const {};
    }

    final affected = <CellKey>{};

    // De-index old version (if any).
    final old = _stundenById[id];
    if (old != null) {
      affected.addAll(_deindexStunde(old));
    }

    // Index new version.
    _indexStunde(stunde);
    affected.addAll(_anchorKeysFor(stunde));
    final newKey = CellKey(stunde.klasseId, stunde.day, stunde.slot);

    // Conflict fan-out: all cells sharing (teacherId, day, slot).
    affected.addAll(
      _cellsForTeacherSlot(stunde.teacherId, stunde.day, stunde.slot),
    );
    if (old != null &&
        (old.teacherId != stunde.teacherId ||
            old.day != stunde.day ||
            old.slot != stunde.slot)) {
      affected.addAll(_cellsForTeacherSlot(old.teacherId, old.day, old.slot));
    }

    if (isRemote) {
      _remoteChangesCtrl.add(
        RemoteChange(cell: newKey, kind: ChangeKind.upserted, stundeId: id),
      );
    }

    return affected;
  }

  Set<CellKey> _processStundeDelete(ChangeEntry entry) {
    final id = entry.id;
    final isRemote = !_isLocalRev(id, _latestRev(entry));

    // A remote delete of a doc we have queued for undo/redo invalidates the
    // history (computed before the lock/early-return so it can't be missed).
    if (isRemote) _history.noteRemoteChange(id);

    if (_lockManager.isLocked(id)) {
      _lockManager.buffer(id, entry);
      return const {};
    }

    final old = _stundenById[id];
    if (old == null) return const {};

    final affected = _deindexStunde(old);

    // Conflict fan-out.
    affected.addAll(_cellsForTeacherSlot(old.teacherId, old.day, old.slot));

    if (isRemote) {
      final key = CellKey(old.klasseId, old.day, old.slot);
      _remoteChangesCtrl.add(
        RemoteChange(cell: key, kind: ChangeKind.deleted, stundeId: id),
      );
    }

    return affected;
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // Index helpers (private)
  // ═══════════════════════════════════════════════════════════════════════════

  void _indexKlasse(Klasse klasse) {
    final id = klasse.id!;
    _klassenById[id] = klasse;
    // Insert into alphabetic order by name. Per-user wall reordering lives
    // in `UserWallLayout` (Phase 2 T2-5); this list is just the default
    // unfiltered ordering — Klasse docs no longer carry an `order` field.
    var idx = 0;
    while (idx < _klasseOrderList.length) {
      final other = _klassenById[_klasseOrderList[idx]];
      if (other != null && other.name.compareTo(klasse.name) > 0) break;
      idx++;
    }
    _klasseOrderList.insert(idx, id);
  }

  void _deindexKlasse(String id) {
    _klassenById.remove(id);
    _klasseOrderList.remove(id);
  }

  void _indexLehrer(Lehrer lehrer) {
    _lehrerById[lehrer.id!] = lehrer;
  }

  void _indexFach(Fach fach) {
    _fachById[fach.id!] = fach;
  }

  void _indexRaum(Raum raum) {
    _raumById[raum.id!] = raum;
  }

  void _indexAttributeCategory(AttributeCategory cat) {
    _attributeCategoriesById[cat.id!] = cat;
  }

  void _indexAttribute(Attribute attr) {
    _attributesById[attr.id!] = attr;
  }

  void _indexStunde(Stunde stunde) {
    final id = stunde.id!;
    _stundenById[id] = stunde;

    // Klasse-anchored cell (the one rendered today). Multi-teacher cells
    // render their teachers as half-width Plättchen sorted alphabetically by
    // shortName — falls back to teacherId when the lehrer is not yet indexed
    // (init race).
    final klasseKey = CellKey.klasse(stunde.klasseId, stunde.day, stunde.slot);
    _addStundeToCell(klasseKey, stunde);
    _cells[klasseKey]!.sort((a, b) {
      final an = _lehrerById[a.teacherId]?.shortName ?? a.teacherId;
      final bn = _lehrerById[b.teacherId]?.shortName ?? b.teacherId;
      return an.compareTo(bn);
    });

    // Lehrer-anchored cell. Phase 0 doesn't render this; Phase 1 will pick a
    // proper klasse-based sort. For now we keep insertion order.
    final lehrerKey = CellKey.lehrer(stunde.teacherId, stunde.day, stunde.slot);
    _addStundeToCell(lehrerKey, stunde);

    // Raum-anchored cell using the *effective* room (explicit or inherited
    // from [Klasse.klassenRaumId]). Tracked in [_stundeEffectiveRaum] so
    // [_deindexStunde] can find the exact cell it was added to even if the
    // klasse's klassenRaumId later changes.
    final eff = stunde.raumId ?? _klassenById[stunde.klasseId]?.klassenRaumId;
    _stundeEffectiveRaum[id] = eff;
    if (eff != null) {
      _addStundeToCell(CellKey.raum(eff, stunde.day, stunde.slot), stunde);
    }

    // Teacher-slot index (klasse-cell semantics — teacher booked in >1 klasse).
    _conflictIndex
        .putIfAbsent((stunde.teacherId, stunde.day, stunde.slot), () => {})
        .add(id);

    // Lehrer→cells reverse index (used to invalidate klasse cells when a
    // lehrer doc changes). Holds klasse-anchored keys — that's all the wall
    // currently renders.
    _lehrerCells.putIfAbsent(stunde.teacherId, () => {}).add(klasseKey);

    // Fach→cells reverse index (also klasse-anchored).
    if (stunde.fachId != null) {
      _fachCells.putIfAbsent(stunde.fachId!, () => {}).add(klasseKey);
    }

    // Coupling group index.
    if (stunde.couplingGroupId != null) {
      _byCouplingGroup.putIfAbsent(stunde.couplingGroupId!, () => {}).add(id);
    }
  }

  /// Remove a stunde from all indices; returns the set of affected cell
  /// keys across **every** anchor kind (klasse, lehrer, and the effective
  /// raum if any). Callers fire `_notifyCell` on each so the wall stays
  /// in sync regardless of which mode is currently rendered — and so a
  /// lehrer/raum notifier created on an earlier visit doesn't go stale
  /// after a klasse-mode edit.
  Set<CellKey> _deindexStunde(Stunde stunde) {
    final id = stunde.id!;
    final klasseKey = CellKey.klasse(stunde.klasseId, stunde.day, stunde.slot);
    final lehrerKey = CellKey.lehrer(stunde.teacherId, stunde.day, stunde.slot);
    final affected = <CellKey>{klasseKey, lehrerKey};

    _stundenById.remove(id);
    _removeStundeFromCell(klasseKey, id);
    _removeStundeFromCell(lehrerKey, id);

    // Raum-anchored cell — use the effective raumId we recorded at index
    // time, not a freshly recomputed one, so a klasse.klassenRaumId change
    // between index and deindex doesn't leak a stunde in the old cell.
    final recordedEff = _stundeEffectiveRaum.remove(id);
    if (recordedEff != null) {
      final raumKey = CellKey.raum(recordedEff, stunde.day, stunde.slot);
      _removeStundeFromCell(raumKey, id);
      affected.add(raumKey);
    }

    // Teacher-slot index — remove this doc only; a sibling stunde in the same
    // klasse/slot (transient during a batch) keeps its own entry.
    final tKey = (stunde.teacherId, stunde.day, stunde.slot);
    _conflictIndex[tKey]?.remove(id);
    if (_conflictIndex[tKey]?.isEmpty ?? false) _conflictIndex.remove(tKey);

    // Lehrer→cells: only remove if no other stunde from this teacher in cell.
    final remainingInCell = _cells[klasseKey] ?? [];
    if (!remainingInCell.any((s) => s.teacherId == stunde.teacherId)) {
      _lehrerCells[stunde.teacherId]?.remove(klasseKey);
      if (_lehrerCells[stunde.teacherId]?.isEmpty ?? false) {
        _lehrerCells.remove(stunde.teacherId);
      }
    }

    // Fach→cells.
    if (stunde.fachId != null) {
      if (!remainingInCell.any((s) => s.fachId == stunde.fachId)) {
        _fachCells[stunde.fachId!]?.remove(klasseKey);
        if (_fachCells[stunde.fachId!]?.isEmpty ?? false) {
          _fachCells.remove(stunde.fachId!);
        }
      }
    }

    // Coupling.
    if (stunde.couplingGroupId != null) {
      _byCouplingGroup[stunde.couplingGroupId!]?.remove(id);
      if (_byCouplingGroup[stunde.couplingGroupId!]?.isEmpty ?? false) {
        _byCouplingGroup.remove(stunde.couplingGroupId!);
      }
    }

    return affected;
  }

  void _addStundeToCell(CellKey key, Stunde stunde) {
    _cells.putIfAbsent(key, () => []).add(stunde);
  }

  void _removeStundeFromCell(CellKey key, String id) {
    final list = _cells[key];
    if (list == null) return;
    list.removeWhere((s) => s.id == id);
    if (list.isEmpty) _cells.remove(key);
  }

  Set<CellKey> _cellsForTeacherSlot(String teacherId, int day, int slot) {
    final klasseIds = _klassenBookingTeacherAt(teacherId, day, slot);
    return {for (final k in klasseIds) CellKey(k, day, slot)};
  }

  /// The three (or two, when no effective room) cell keys that a single
  /// stunde occupies — klasse, lehrer, and (when known) raum-anchored.
  /// Callers union this with the deindex set + conflict fan-out before
  /// firing `_notifyCell` so every mode the wall might be rendering stays
  /// in sync after a write.
  Set<CellKey> _anchorKeysFor(Stunde stunde) {
    final keys = <CellKey>{
      CellKey.klasse(stunde.klasseId, stunde.day, stunde.slot),
      CellKey.lehrer(stunde.teacherId, stunde.day, stunde.slot),
    };
    final eff = _stundeEffectiveRaum[stunde.id];
    if (eff != null) {
      keys.add(CellKey.raum(eff, stunde.day, stunde.slot));
    }
    return keys;
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // Notifier helpers
  // ═══════════════════════════════════════════════════════════════════════════

  ValueNotifier<Klasse?> _klasseNotifierFor(String id) =>
      _klasseNotifiers.putIfAbsent(id, () => ValueNotifier(null));

  ValueNotifier<Lehrer?> _lehrerNotifierFor(String id) =>
      _lehrerNotifiers.putIfAbsent(id, () => ValueNotifier(null));

  ValueNotifier<Fach?> _fachNotifierFor(String id) =>
      _fachNotifiers.putIfAbsent(id, () => ValueNotifier(null));

  ValueNotifier<Raum?> _raumNotifierFor(String id) =>
      _raumNotifiers.putIfAbsent(id, () => ValueNotifier(null));

  ValueNotifier<AttributeCategory?> _attributeCategoryNotifierFor(String id) =>
      _attributeCategoryNotifiers.putIfAbsent(id, () => ValueNotifier(null));

  ValueNotifier<Attribute?> _attributeNotifierFor(String id) =>
      _attributeNotifiers.putIfAbsent(id, () => ValueNotifier(null));

  ValueNotifier<bool> _raumConflictNotifierFor(String id) =>
      _raumConflictNotifiers.putIfAbsent(id, () => ValueNotifier(false));

  ValueNotifier<bool> _teacherConflictNotifierFor(String id) =>
      _teacherConflictNotifiers.putIfAbsent(id, () => ValueNotifier(false));

  ValueNotifier<CellState> _cellNotifierFor(CellKey key) {
    final existing = _cellNotifiers[key];
    if (existing != null) return existing;
    final state = _buildCellState(key);
    // Seed with the real current state so that notifiers created AFTER
    // _notifyCell already ran (e.g. UI renders after a move) start correct.
    // _log.fine(
    //   '_cellNotifierFor NEW notifier: $key '
    //   'stunden=${state.stunden.map((s) => '${s.id?.substring(0, s.id!.length.clamp(0, 8))} t=${s.teacherId}').toList()}',
    // );
    final notifier = ValueNotifier(state);
    _cellNotifiers[key] = notifier;
    return notifier;
  }

  CellState _buildCellState(CellKey key) {
    final stunden = _cells[key] ?? const [];
    if (stunden.isEmpty) return CellState.empty;

    // Conflict: any teacher booked in another klasse for this (day, slot)
    // by a stunde that is not time-disjoint by attributes (mutually
    // exclusive attributes from one category never co-occur).
    var hasConflict = false;
    outer:
    for (final s in stunden) {
      final booked = _klassenBookingTeacherAt(s.teacherId, s.day, s.slot);
      if (booked.length < 2) continue;
      for (final klasseId in booked) {
        if (klasseId == s.klasseId) continue;
        final cellStunden =
            _cells[CellKey(klasseId, s.day, s.slot)] ?? const [];
        for (final x in cellStunden) {
          if (x.teacherId != s.teacherId) continue;
          if (attributesTimeDisjoint(s.attributeIds, x.attributeIds)) continue;
          hasConflict = true;
          break outer;
        }
      }
    }

    // Coupling partners.
    final partnerCells = <CellKey>{};
    for (final s in stunden) {
      if (s.couplingGroupId != null) {
        final partners = _byCouplingGroup[s.couplingGroupId!] ?? {};
        for (final partnerId in partners) {
          if (partnerId == s.id) continue;
          final partner = _stundenById[partnerId];
          if (partner != null) {
            partnerCells.add(
              CellKey(partner.klasseId, partner.day, partner.slot),
            );
          }
        }
      }
    }

    return CellState(
      stunden: List.unmodifiable(stunden),
      hasConflict: hasConflict,
      couplingPartnerCells: Set.unmodifiable(partnerCells),
    );
  }

  void _notifyCell(CellKey key) {
    // Always use _cellNotifierFor so that a notifier created here (before
    // the UI has called cellAt for this key) is seeded correctly and fires
    // when the UI later subscribes via cellAt → putIfAbsent returns the
    // already-existing notifier with the right value.
    final state = _buildCellState(key);
    _log.finest(
      '_notifyCell: $key stunden=${state.stunden.map((s) => '${s.id?.substring(0, s.id!.length.clamp(0, 8))} t=${s.teacherId.substring(0, s.teacherId.length.clamp(0, 8))}').toList()}',
    );
    _cellNotifierFor(key).value = state;
  }

  void _rebuildAllCellNotifiers() {
    // Ensure every populated cell has an up-to-date notifier.
    for (final key in _cells.keys) {
      _cellNotifierFor(key).value = _buildCellState(key);
    }
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // Origin bookkeeping
  // ═══════════════════════════════════════════════════════════════════════════

  void _enrollLocalRev(String docId, String rev) =>
      _localRevs.enroll(docId, rev);

  bool _isLocalRev(String docId, String rev) => _localRevs.isLocal(docId, rev);

  String _latestRev(ChangeEntry entry) {
    if (entry.changes.isNotEmpty) return entry.changes.last.rev;
    return entry.doc?.rev ?? '';
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // Dispose
  // ═══════════════════════════════════════════════════════════════════════════

  void dispose() {
    _disposed = true;
    _changesSub?.cancel();
    // Detach from the settings service (a di singleton owned by the boot code;
    // we don't dispose it here).
    _userSettings?.settings.removeListener(_onUserSettingsChanged);
    _layoutSaveTimer?.cancel();
    _layoutSaveTimer = null;
    _sanitySettleTimer?.cancel();
    _sanitySettleTimer = null;
    _remoteChangesCtrl.close();
    _overwrittenCtrl.close();
    _fatalReloadCtrl.close();
    _sanityViolationCtrl.close();
    _lockManager.clear();
    _localRevs.clear();
    _history.dispose();

    _settingsNotifier.dispose();
    _stundenRevisionNotifier.dispose();
    _klasseOrderNotifier.dispose();
    _couplingGroupNumbersNotifier.dispose();
    _lehrerListNotifier.dispose();
    _fachListNotifier.dispose();
    _raumListNotifier.dispose();
    _stundeCountByTeacherNotifier.dispose();
    _stundeCountByKlasseNotifier.dispose();
    _stundeCountByRoomNotifier.dispose();
    _userLayoutNotifier.dispose();
    _attributeCategoryListNotifier.dispose();
    _attributeListNotifier.dispose();
    for (final n in _klasseNotifiers.values) {
      n.dispose();
    }
    for (final n in _lehrerNotifiers.values) {
      n.dispose();
    }
    for (final n in _fachNotifiers.values) {
      n.dispose();
    }
    for (final n in _raumNotifiers.values) {
      n.dispose();
    }
    for (final n in _attributeCategoryNotifiers.values) {
      n.dispose();
    }
    for (final n in _attributeNotifiers.values) {
      n.dispose();
    }
    for (final n in _raumConflictNotifiers.values) {
      n.dispose();
    }
    for (final n in _teacherConflictNotifiers.values) {
      n.dispose();
    }
    for (final n in _cellNotifiers.values) {
      n.dispose();
    }
  }
}

enum _DocType {
  projectSettings,
  klasse,
  lehrer,
  fach,
  raum,
  stunde,
  attributeCategory,
  attribute,
  userWallLayout,
}
