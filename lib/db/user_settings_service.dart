import 'dart:async';

import 'package:dart_couch/dart_couch.dart';
import 'package:logging/logging.dart';

import '../models/models.dart';
import 'repositories/user_plan_settings_repository.dart';
import 'repositories/user_wall_layout_repository.dart';

final _log = Logger('UserSettingsService');

/// The single per-user settings store, registered as a `di` singleton for the
/// active session. Owns one [LiveDocHandle] over the user's [UserSettings] doc
/// so every field (wall layout, Planer state, Vorplanung-matrix checkboxes) is
/// **persisted, live-synced across the user's devices, and conflict-safe**: a
/// concurrent per-field edit from another device re-applies our unconfirmed
/// mutations on top of the fresh base instead of clobbering them.
///
/// Created only when a session username exists; anonymous/default sessions get
/// no service (callers treat that as "no persistence, use defaults").
class UserSettingsService {
  UserSettingsService(DartCouchDb db, String username)
      : _db = db,
        _username = username {
    final docId = UserSettings.docIdFor(username);
    _writer = SaveDocWriter(db: CouchDocDb(db), docId: docId);
    _handle = LiveDocHandle<UserSettings>(
      writer: _writer,
      emptyValue: UserSettings(id: docId, username: username),
    );
  }

  final DartCouchDb _db;
  final String _username;
  late final SaveDocWriter _writer;
  late final LiveDocHandle<UserSettings> _handle;

  /// Reactive settings state (optimistic — reflects local writes immediately).
  DcValueListenable<UserSettings> get settings => _handle.state;

  /// Current snapshot.
  UserSettings get current => _handle.current;

  /// Load the doc + start watching for cross-device changes, then fold any
  /// legacy per-user docs. Call once at session start.
  Future<void> start() async {
    await _handle.start();
    await _migrateLegacyIfNeeded();
  }

  /// Await every queued write (used by tests; production is fire-and-forget).
  Future<void> settle() => _handle.settle();

  void dispose() {
    _handle.dispose();
    _writer.dispose();
  }

  // ── Mutators (fire-and-forget, optimistic, conflict-safe) ───────────────────

  void setKlassenOrder(List<String> ids) =>
      _handle.update((s) => s.copyWith(klassenOrder: ids));

  void setLehrerOrder(List<String> ids) =>
      _handle.update((s) => s.copyWith(lehrerOrder: ids));

  void setRaumOrder(List<String> ids) =>
      _handle.update((s) => s.copyWith(raumOrder: ids));

  void setHybridLayout(List<AnchorRef> refs) =>
      _handle.update((s) => s.copyWith(hybridLayout: refs));

  /// Set the wall-column order for one anchor [kind] (`klasse`/`lehrer`/`raum`).
  void setOrderForKind(String kind, List<String> ids) {
    switch (kind) {
      case 'klasse':
        setKlassenOrder(ids);
      case 'lehrer':
        setLehrerOrder(ids);
      case 'raum':
        setRaumOrder(ids);
    }
  }

  void setActivePreset(String? presetId) =>
      _handle.update((s) => s.copyWith(activePresetId: presetId));

  void setAutosave(bool value) =>
      _handle.update((s) => s.copyWith(autosave: value));

  void setSelection({
    List<String> selectedKlasseIds = const [],
    String nlConstraints = '',
  }) =>
      _handle.update((s) => s.copyWith(
            selectedKlasseIds: selectedKlasseIds,
            nlConstraints: nlConstraints,
          ));

  /// Persist the whole Planer dialog state in one delta (the model's
  /// `savePlanSettings`).
  void savePlanState({
    required List<String> selectedKlasseIds,
    required String nlConstraints,
    String? activePresetId,
    required bool autosave,
  }) =>
      _handle.update((s) => s.copyWith(
            selectedKlasseIds: selectedKlasseIds,
            nlConstraints: nlConstraints,
            activePresetId: activePresetId,
            autosave: autosave,
          ));

  void setMatrix({
    required bool weightCells,
    required bool weightSums,
    required bool istCells,
    required bool istSums,
  }) =>
      _handle.update((s) => s.copyWith(
            matrixWeightCells: weightCells,
            matrixWeightSums: weightSums,
            matrixIstCells: istCells,
            matrixIstSums: istSums,
          ));

  // ── Lazy migration (fold the two legacy docs, once) ─────────────────────────

  Future<void> _migrateLegacyIfNeeded() async {
    if (_handle.current.rev != null) return; // userSettings already exists
    final layout = await UserWallLayoutRepository(_db).load(_username);
    final plan = await UserPlanSettingsRepository(_db).load(_username);
    if (layout == null && plan == null) return;
    _log.info(
      'folding legacy per-user docs for "$_username" '
      '(layout=${layout != null}, plan=${plan != null})',
    );
    final (klassen, lehrer, raeume) = _layoutOrders(layout);
    _handle.update((s) => s.copyWith(
          klassenOrder: klassen ?? s.klassenOrder,
          lehrerOrder: lehrer ?? s.lehrerOrder,
          raumOrder: raeume ?? s.raumOrder,
          hybridLayout: layout?.hybridLayout ?? s.hybridLayout,
          activePresetId: plan?.activePresetId ?? s.activePresetId,
          autosave: plan?.autosave ?? s.autosave,
          selectedKlasseIds: plan?.selectedKlasseIds ?? s.selectedKlasseIds,
          nlConstraints: plan?.nlConstraints ?? s.nlConstraints,
        ));
    await _handle.settle();
  }

  /// The three kind orders from a legacy [layout], or `(null,null,null)` when
  /// absent. Handles the Phase-2 flat `anchorOrder` (an unmapped prop) that the
  /// old model used to migrate on load — split it by kind here instead.
  (List<String>?, List<String>?, List<String>?) _layoutOrders(
      UserWallLayout? layout) {
    if (layout == null) return (null, null, null);
    if (layout.klassenOrder.isNotEmpty ||
        layout.lehrerOrder.isNotEmpty ||
        layout.raumOrder.isNotEmpty) {
      return (layout.klassenOrder, layout.lehrerOrder, layout.raumOrder);
    }
    final legacy = layout.unmappedProps['anchorOrder'];
    if (legacy is! List || legacy.isEmpty) {
      return (layout.klassenOrder, layout.lehrerOrder, layout.raumOrder);
    }
    final klassen = <String>[];
    final lehrer = <String>[];
    final raeume = <String>[];
    for (final entry in legacy) {
      if (entry is! Map) continue;
      final kind = entry['kind'];
      final id = entry['id'];
      if (kind is! String || id is! String) continue;
      switch (kind) {
        case 'klasse':
          klassen.add(id);
        case 'lehrer':
          lehrer.add(id);
        case 'raum':
          raeume.add(id);
      }
    }
    return (klassen, lehrer, raeume);
  }
}
