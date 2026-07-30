import 'dart:async';
import 'dart:convert';

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:watch_it/watch_it.dart';

import '../db/repositories/llm_settings_repository.dart';
import '../db/repositories/plan_preset_repository.dart';
import '../models/models.dart';
import '../planner/default_plan_constraints.dart';
import '../planner/llm/constraint_spec.dart';
import '../planner/llm/constraint_translator.dart';
import '../planner/llm/llm_config_service.dart';
import '../planner/llm/llm_provider.dart';
import '../planner/llm/personal_key_store.dart';
import '../planner/plan_generation_service.dart';
import '../planner/plan_qa_context.dart';
import '../planner/plan_request.dart';
import '../planner/plan_solve_isolate.dart';
import '../planner/solver/timetable_model.dart';
import '../screens/wall/generate_plan_flow.dart';
import '../wall/app_events.dart';
import '../wall/plan_preview.dart';
import '../wall/preplan_model.dart';
import '../wall/timetable_data_model.dart';
import 'conflict_tolerant_save.dart';
import 'multi_select_dialog.dart';
import 'planner_transcript.dart';

const _sidebarWidth = 320.0;

/// One rule in the sidebar's in-memory **working set** (the active preset's
/// constraints, as currently edited). [spec] is a mutable `ConstraintSpec
/// .toJson()` map so the Hart/Weich toggle can rewrite the `soft` flag in place;
/// [enabled] mirrors the per-rule switch. Persisted only on Speichern (into a
/// [PlanPresetDoc]).
class _WorkingConstraint {
  _WorkingConstraint(this.spec, this.enabled);

  Map<String, dynamic> spec;
  bool enabled;
}

/// Intent for the chat's Enter-to-send shortcut (Shift+Enter falls through to a
/// newline). See `_chatArea`.
class _SendIntent extends Intent {
  const _SendIntent();
}

/// Interactive planner panel (THEMENSPEICHER "automatic plan calculation"): the
/// persistent replacement for the modal generate-plan chain. Top to bottom:
/// **Vorlagen** (constraint presets), planning **mode**, **class** selection,
/// the active preset's **constraint** list (toggle / Hart-Weich / delete, with
/// add-defaults / clear-all), a free-text **chat** (add a rule, change the plan,
/// or ask — intent auto-detected), and the **Berechnen** button.
///
/// Presets *replace* the former always-on constraint set: a run uses only the
/// active preset's enabled constraints (the built-in "Standard" preset is
/// virtual). It is a presentation over [PlanGenerationService] +
/// [PlanPresetRepository] — the actual solve/translate/apply (incl. the
/// data-consistency diff-confirm, §⚑2) is the shared [solvePreviewApply] /
/// [applyEditFromText] / [translateAndConfirmRules] from the generate-plan flow.
class PlannerSidebar extends StatefulWidget {
  const PlannerSidebar({
    required this.model,
    required this.preplan,
    required this.presetRepo,
    required this.onClose,
    this.previewController,
    super.key,
  });

  final TimetableDataModel model;
  final PreplanModel preplan;
  final PlanPresetRepository presetRepo;
  final VoidCallback onClose;

  /// Wall ghost-preview hook (plan.md Item 7), owned by `_WallBody`. When
  /// supplied, Berechnen and chat-edit confirm on the wall (ghosts + floating
  /// Anwenden/Abbrechen bar) instead of the count-only dialogs. Null in
  /// standalone/test mounts — the flows then keep their modal fallback.
  final PlanPreviewController? previewController;

  @override
  State<PlannerSidebar> createState() => _PlannerSidebarState();
}

class _PlannerSidebarState extends State<PlannerSidebar> {
  late final PlanGenerationService _service = PlanGenerationService(
    wall: widget.model,
    preplan: widget.preplan,
  );

  final Set<String> _selected = {};
  GenerateMode _mode = GenerateMode.adjust;
  final TextEditingController _chat = TextEditingController();
  bool _busy = false;

  // Active-preset working set (THEMENSPEICHER presets). The constraint list
  // renders this; solves read its enabled entries. Persisted only on Speichern.
  final List<_WorkingConstraint> _working = [];
  String _activePresetId = kDefaultPresetId;
  String _activePresetName = kDefaultPresetName;

  // Unsaved-edit flag. Wrapped in a setter so *every* edit (constraints, class
  // selection, Hart/Weich, …) can trigger the preset's autosave when enabled.
  bool _dirtyValue = false;
  bool get _dirty => _dirtyValue;
  set _dirty(bool v) {
    _dirtyValue = v;
    if (v) _scheduleAutosave();
  }

  /// **Autosave** (THEMENSPEICHER): when on for a saved preset, every edit
  /// persists automatically after a short debounce — no manual Speichern. It is
  /// a **per-user preference** ([UserPlanSettings.autosave], default on),
  /// recalled for whatever preset is active — not a per-preset flag. Has no
  /// effect on the virtual Standard preset (which is never stored).
  bool _autosave = true;
  Timer? _autosaveTimer;

  bool _initialized = false;
  List<PlanPresetDoc> _savedPresets = const [];
  StreamSubscription<List<PlanPresetDoc>>? _presetSub;

  /// Maps the [ConstraintSpec] instances handed to a solve back to their working
  /// entry, so the relax dialog's "Deaktivieren" can flip the right switch.
  final Map<ConstraintSpec, _WorkingConstraint> _specOwners = {};

  /// Session transcript (plan.md Item 4): every chat exchange and Berechnen
  /// outcome stays visible in the sidebar. In-memory; dies with this state.
  final TranscriptController _transcript = TranscriptController();
  final ScrollController _scroll = ScrollController();

  // Inline solve progress (plan.md Item 2): while a Berechnen solve runs, the
  // Berechnen button becomes a progress row with Abbrechen; the solutions
  // themselves stream live to the wall ghost preview (see [_driveSolve]).
  bool _solving = false;
  SolveCancelToken? _cancelToken;
  final ValueNotifier<String?> _solveDetail = ValueNotifier(null);
  (int, int)? _lastHeartbeat; // (steps, bestCost)
  Stopwatch? _solveStopwatch;
  Timer? _solveTicker;

  /// Cost of the certified-optimal plan of the running solve (from the
  /// streamed variants' `provenOptimal` flag), or null while no proof exists —
  /// flips the progress line to „Optimum erreicht" (see [_updateSolveDetail]).
  int? _provenOptimalCost;

  /// Pending decision of the **live** wall-preview session opened by
  /// [_driveSolve] at the first streamed solution (THEMENSPEICHER "solver
  /// ui"). Non-null only between that first solution and either
  /// [_previewConfirm] taking the session over or [_closeLiveSession].
  Future<PreviewVariant?>? _liveDecision;

  @override
  void initState() {
    super.initState();
    _presetSub = widget.presetRepo.watchAll().listen(_onPresetsChanged);
    _init();
    // Rule-from-gesture (plan.md Item 3): consume a rule sentence published by
    // the Plättchen context menu — on mount (sidebar was closed) and via the
    // listener (sidebar already open).
    di<AppEvents>().plannerRulePrefill.addListener(_onRulePrefill);
    _onRulePrefill();
    _transcript.addListener(_scrollToBottom);
  }

  /// Load the user's last selection + active preset, then populate the working
  /// set from that preset (or the virtual default).
  Future<void> _init() async {
    final saved = await _service.loadSettings();
    final presets = await widget.presetRepo.loadAll();
    if (!mounted) return;
    setState(() {
      _savedPresets = presets;
      // Autosave is a per-user preference (default on), recalled regardless of
      // which preset loads below — so set it before applying the preset.
      _autosave = saved?.autosave ?? true;
      final activeId = saved?.activePresetId;
      final preset = (activeId != null && activeId != kDefaultPresetId)
          ? _lookup(presets, activeId)
          : null;
      if (preset != null) {
        _applyPreset(preset);
      } else {
        // The virtual Standard preset owns no class selection, so it always
        // starts empty. Class selection is preset state (a saved preset carries
        // its own `klasseIds`); `userPlanSettings` no longer pre-fills it, so a
        // fresh open on Standard never silently preselects classes. It also
        // opens in "Ersetzen" — see `_loadDefault`.
        _loadDefault();
      }
      _initialized = true;
    });
  }

  /// Keep the picker items live and, when the active saved preset is deleted
  /// elsewhere (and we have no unsaved edits to protect), fall back to Standard.
  void _onPresetsChanged(List<PlanPresetDoc> list) {
    if (!mounted) return;
    setState(() {
      _savedPresets = list;
      if (_initialized &&
          _activePresetId != kDefaultPresetId &&
          _lookup(list, _activePresetId) == null &&
          !_dirty) {
        _loadDefault(fallbackSelected: _selected);
      }
    });
  }

  /// Keep the newest transcript entry visible: the transcript sits at the end
  /// of the sidebar's scrollable, so every append scrolls the list down.
  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  /// Take a pending rule prefill into the chat and clear the portal so a remount
  /// doesn't replay it. Auto-classification will route it as a rule.
  void _onRulePrefill() {
    final portal = di<AppEvents>().plannerRulePrefill;
    final text = portal.value;
    if (text == null || !mounted) return;
    setState(() => _chat.text = text);
    portal.value = null; // consumed (re-notifies with null; guarded above)
  }

  @override
  void dispose() {
    // A live preview session must not outlive the sidebar that drives it —
    // closing it also aborts a still-running solve (the decision listener
    // cancels the token).
    _closeLiveSession();
    di<AppEvents>().plannerRulePrefill.removeListener(_onRulePrefill);
    _presetSub?.cancel();
    _autosaveTimer?.cancel();
    _solveTicker?.cancel();
    _solveDetail.dispose();
    _transcript.dispose();
    _scroll.dispose();
    _chat.dispose();
    super.dispose();
  }

  Future<LlmConfig?> _resolveLlmConfig() => LlmConfigService(
        repo: LlmSettingsRepository(di<DartCouchDb>()),
        personalKeys: const SharedPrefsLlmKeyStore(),
      ).resolveConfig();

  // ---- Preset working-set helpers ------------------------------------------

  bool _validKlasse(String id) =>
      widget.model.allKlassen.any((k) => k.id == id);

  PlanPresetDoc? _lookup(List<PlanPresetDoc> list, String id) {
    for (final p in list) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// Whether a real, saved preset is active (vs the virtual Standard).
  bool get _isSavedActive =>
      _activePresetId != kDefaultPresetId &&
      _lookup(_savedPresets, _activePresetId) != null;

  /// The dropdown value, guarded so it always matches one of the items (a
  /// vanished active id shows Standard).
  String get _dropdownValue => _isSavedActive ? _activePresetId : kDefaultPresetId;

  /// A preset's stored `GenerateMode` name → enum, defaulting to `replace` for
  /// an unknown/absent value (mirrors the service's fallback).
  GenerateMode _modeFromName(String name) =>
      GenerateMode.values.asNameMap()[name] ?? GenerateMode.replace;

  void _loadDefault({Set<String> fallbackSelected = const {}}) {
    _autosaveTimer?.cancel();
    // Mode is preset state (PlanPresetDoc.mode). The virtual Standard preset has
    // no doc and plans from scratch, so its mode is hard-coded to "Ersetzen".
    _mode = GenerateMode.replace;
    _working
      ..clear()
      ..addAll([
        for (final m in defaultPlanConstraintSpecMaps)
          _WorkingConstraint({...m}, true),
      ]);
    _activePresetId = kDefaultPresetId;
    _activePresetName = kDefaultPresetName;
    // _autosave is a per-user preference — left untouched across preset loads.
    _selected
      ..clear()
      ..addAll(fallbackSelected.where(_validKlasse));
    _dirty = false;
  }

  void _applyPreset(PlanPresetDoc preset) {
    _autosaveTimer?.cancel();
    _mode = _modeFromName(preset.mode);
    _working
      ..clear()
      ..addAll([
        for (final c in preset.constraints)
          _WorkingConstraint({...c.spec}, c.enabled),
      ]);
    _activePresetId = preset.id!;
    _activePresetName = preset.name;
    // _autosave is a per-user preference — not read from the preset.
    _selected
      ..clear()
      ..addAll(preset.klasseIds.where(_validKlasse));
    _dirty = false;
  }

  /// Debounced autosave: with [_autosave] on for a saved preset, persist the
  /// working set shortly after the last edit (rapid toggles coalesce into one
  /// write). A no-op for the virtual Standard preset (nothing to save into).
  void _scheduleAutosave() {
    if (!_autosave || !_isSavedActive) return;
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(const Duration(milliseconds: 500), () {
      if (mounted && _dirty && _autosave && _isSavedActive) _savePreset();
    });
  }

  /// Toggle the **per-user** autosave preference (recalled for every preset).
  /// The preference itself persists immediately; turning it on also flushes any
  /// pending edit to the active saved preset right away ("initial save if
  /// needed"). Not preset state, so it never marks the preset dirty.
  Future<void> _toggleAutosave(bool value) async {
    setState(() => _autosave = value);
    _persistUserSettings();
    if (value && _isSavedActive && _dirty) {
      _autosaveTimer?.cancel();
      await _savePreset();
    }
  }

  /// The enabled working rules as validated specs, recording each spec's owner
  /// entry so [_onRulesDisabled] can flip the matching switch.
  List<ConstraintSpec> _enabledWorkingSpecs() {
    _specOwners.clear();
    final out = <ConstraintSpec>[];
    for (final wc in _working) {
      if (!wc.enabled) continue;
      final spec = constraintSpecFromJson(wc.spec);
      if (spec == null) continue;
      _specOwners[spec] = wc;
      out.add(spec);
    }
    return out;
  }

  /// Relax-loop callback: disable the working entries behind the [disabled]
  /// specs (the sidebar marks the preset "geändert"; persists on Speichern).
  void _onRulesDisabled(List<ConstraintSpec> disabled) {
    var changed = false;
    for (final s in disabled) {
      final wc = _specOwners[s];
      if (wc != null && wc.enabled) {
        wc.enabled = false;
        changed = true;
      }
    }
    if (changed && mounted) setState(() => _dirty = true);
  }

  /// Persist the per-user Planer settings (fire-and-forget; tolerates a revision
  /// race by dropping the write): the active preset id + the autosave
  /// preference. The class selection is **not** persisted here — it belongs to
  /// the active preset, so remembering it separately would resurrect the
  /// "Standard preselects classes" bug. Nor is the mode — that's preset state
  /// now ([PlanPresetDoc.mode]).
  void _persistUserSettings() {
    _service.saveSettings(
      klasseIds: const {},
      activePresetId: _activePresetId,
      autosave: _autosave,
    );
  }

  Future<void> _selectPreset(String id) async {
    if (id == _dropdownValue) return;
    if (_dirty && !(await _confirm('Änderungen verwerfen?',
        'Die aktuelle Vorlage wurde geändert. Beim Wechsel gehen die '
            'Änderungen verloren.'))) {
      return;
    }
    if (!mounted) return;
    setState(() {
      if (id == kDefaultPresetId) {
        _loadDefault(fallbackSelected: _selected);
      } else {
        final p = _lookup(_savedPresets, id);
        if (p != null) _applyPreset(p);
      }
    });
    _persistUserSettings();
  }

  Future<void> _savePreset() async {
    if (!_isSavedActive) return;
    final existing = _lookup(_savedPresets, _activePresetId);
    final doc = PlanPresetDoc(
      id: _activePresetId,
      rev: existing?.rev,
      name: _activePresetName,
      constraints: _workingAsPresetConstraints(),
      klasseIds: _selected.toList(),
      mode: _mode.name,
    );
    await saveToleratingConflict(context, () => widget.presetRepo.upsert(doc));
    if (mounted) setState(() => _dirty = false);
  }

  Future<void> _savePresetAs() async {
    final name = await _promptName(
        title: 'Vorlage speichern unter…',
        initial: _isSavedActive ? _activePresetName : '');
    if (name == null || name.trim().isEmpty || !mounted) return;
    PlanPresetDoc? saved;
    await saveToleratingConflict(context, () async {
      saved = await widget.presetRepo.upsert(PlanPresetDoc(
        name: name.trim(),
        constraints: _workingAsPresetConstraints(),
        klasseIds: _selected.toList(),
        mode: _mode.name,
      ));
    });
    if (!mounted || saved == null) return;
    setState(() {
      _activePresetId = saved!.id!;
      _activePresetName = saved!.name;
      _dirty = false;
    });
    _persistUserSettings();
  }

  Future<void> _renamePreset() async {
    final existing = _lookup(_savedPresets, _activePresetId);
    if (existing == null) return;
    final name =
        await _promptName(title: 'Vorlage umbenennen', initial: existing.name);
    if (name == null || name.trim().isEmpty || !mounted) return;
    await saveToleratingConflict(
        context, () => widget.presetRepo.upsert(existing.copyWith(name: name.trim())));
    if (mounted) setState(() => _activePresetName = name.trim());
  }

  Future<void> _deletePreset() async {
    final existing = _lookup(_savedPresets, _activePresetId);
    if (existing == null) return;
    if (!await _confirm('Vorlage löschen?',
        'Die Vorlage „${existing.name}" wird gelöscht.')) {
      return;
    }
    if (!mounted) return;
    await saveToleratingConflict(
        context, () => widget.presetRepo.delete(existing));
    if (!mounted) return;
    setState(() => _loadDefault(fallbackSelected: _selected));
    _persistUserSettings();
  }

  List<PresetConstraint> _workingAsPresetConstraints() => [
        for (final wc in _working)
          PresetConstraint(spec: {...wc.spec}, enabled: wc.enabled),
      ];

  Future<String?> _promptName({required String title, String initial = ''}) {
    final controller = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Name',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Speichern'),
          ),
        ],
      ),
    );
  }

  Future<bool> _confirm(String title, String message) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Weiter'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  /// Adapter from the flows' [PreviewConfirm] hook to the wall's
  /// [PlanPreviewController]. Null when no controller is wired, so the flows
  /// fall back to their dialogs.
  ///
  /// When [_driveSolve] already opened a **live** session (Berechnen with
  /// streamed solutions), that session is taken over instead of starting a
  /// fresh confirm: the final variant list lands, the "Suche läuft" indicator
  /// goes off, and the same — possibly already made — decision is awaited.
  PreviewConfirm? get _previewConfirm {
    final controller = widget.previewController;
    if (controller == null) return null;
    return (proposal, notes) async {
      final variants = [
        for (final v in proposal.variants)
          PreviewVariant(
            planned: v.planned,
            cost: v.cost,
            score: v.score,
            costByConstraint: v.costByConstraint,
            floorByConstraint: v.floorByConstraint,
            ceilingByConstraint: v.ceilingByConstraint,
            provenOptimal: v.provenOptimal,
          ),
      ];
      final Future<PreviewVariant?> decision;
      if (_liveDecision case final live?) {
        _liveDecision = null;
        controller.updateVariants(variants);
        controller.searchDone();
        decision = live;
      } else {
        decision = controller.confirm(
          variants: variants,
          replacing: proposal.replacing,
          notes: notes,
        );
      }
      return (await decision)?.planned;
    };
  }

  Future<void> _pickClasses() async {
    final sorted = [...widget.model.allKlassen]
      ..sort((a, b) => a.name.compareTo(b.name));
    final picked = await showMultiSelectDialog<Klasse>(
      context: context,
      title: 'Klassen wählen',
      items: sorted,
      selected: _selected,
      idOf: (k) => k.id!,
      labelOf: (k) => k.name,
      searchHint: 'Klasse suchen…',
      emptyHint: 'Keine Klassen',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _selected
        ..clear()
        ..addAll(picked);
      _dirty = true; // the selection is part of the preset
    });
    _persistUserSettings();
  }

  Future<void> _calculate() async {
    if (_selected.isEmpty) {
      _snack('Bitte zuerst Klassen wählen.');
      return;
    }
    setState(() => _busy = true);
    try {
      await _service.saveSettings(
        klasseIds: const {}, // selection is preset state, not per-user memory
        activePresetId: _activePresetId,
        autosave: _autosave,
      );
      final llmConfig = await _resolveLlmConfig();
      if (!mounted) return;
      final outcome = await solvePreviewApply(
        context: context,
        service: _service,
        selected: _selected,
        mode: _mode,
        specs: _enabledWorkingSpecs(),
        onRulesDisabled: _onRulesDisabled,
        llmConfig: llmConfig,
        solveDriver: _driveSolve,
        previewConfirm: _previewConfirm,
      );
      if (!mounted) return;
      _transcript.add(switch (outcome.kind) {
        PlanFlowResultKind.applied => SolveResultEntry(
            'Plan erstellt: ${outcome.planned} Stunden platziert'
            '${outcome.deleted > 0 ? ', ${outcome.deleted} gelöscht' : ''}.',
            success: true,
          ),
        PlanFlowResultKind.nothingToPlan =>
          SolveResultEntry('Nichts zu planen.', success: false),
        PlanFlowResultKind.infeasible => SolveResultEntry(
            'Kein gültiger Plan mit den aktuellen Vorgaben gefunden.',
            success: false,
          ),
        PlanFlowResultKind.aborted =>
          SolveResultEntry('Berechnung abgebrochen.', success: false),
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Inline-progress [SolveDriver] (plan.md Item 2): runs one solve pass with
  /// the progress row + Abbrechen in the sidebar footer instead of the modal
  /// dialog, so the wall stays interactive. Called again by the relax loop
  /// after each rule relaxation. Returns null when the user aborts.
  ///
  /// **Live wall preview** (THEMENSPEICHER "solver ui"): the first complete
  /// solution the search finds opens the wall ghost preview *while the search
  /// keeps running*; every further incumbent streams into it (the ◀ Lösung
  /// x/N ▶ pager grows live). The bar's decision also ends the search —
  /// Anwenden completes the solve with the best incumbent (the flow then
  /// applies the variant chosen on the bar), Abbrechen/Esc aborts the run.
  Future<({PlanProposal proposal, SolverInput input})?> _driveSolve(
    List<ConstraintSpec> specs,
    EntityCatalog catalog,
  ) async {
    // One cancel token for both platforms: native kills its isolates, the web
    // cooperative solve checks it between slices (see solveWithProgress).
    final token = SolveCancelToken();
    _closeLiveSession(); // no session may leak in from an earlier pass
    _lastHeartbeat = null;
    _provenOptimalCost = null;
    _solveStopwatch = Stopwatch()..start();
    _updateSolveDetail();
    _solveTicker?.cancel();
    _solveTicker = Timer.periodic(
        const Duration(seconds: 1), (_) => _updateSolveDetail());
    setState(() {
      _solving = true;
      _cancelToken = token;
    });
    void onProgress(int steps, int bestCost) {
      _lastHeartbeat = (steps, bestCost);
      _updateSolveDetail();
    }

    void onVariants(List<PlanVariant> variants, List<Stunde> replacing) {
      final controller = widget.previewController;
      if (controller == null) return;
      if (_liveDecision == null) {
        final decision = controller.beginSession(replacing: replacing);
        _liveDecision = decision;
        decision.then((chosen) {
          // Decided on the wall bar while the search may still run: stop it.
          // Anwenden resolves the solve with the best incumbent (every shown
          // variant is in the kept tail, and the chosen one travels in the
          // decision itself); Abbrechen aborts. Both are no-ops on a solve
          // that already completed.
          if (chosen == null) {
            token.cancel();
          } else {
            token.cancel(useBest: true);
          }
        });
      }
      // A certified optimum flips the progress line to „Optimum erreicht".
      // Variants arrive in arrival order (not best-first), so scan for any
      // proven plan and keep the cheapest proven cost.
      int? proven;
      for (final v in variants) {
        final c = v.cost;
        if (!v.provenOptimal || c == null) continue;
        if (proven == null || c < proven) proven = c;
      }
      _provenOptimalCost = proven;
      _updateSolveDetail();
      controller.updateVariants([
        for (final v in variants)
          PreviewVariant(
            planned: v.planned,
            cost: v.cost,
            score: v.score,
            costByConstraint: v.costByConstraint,
            floorByConstraint: v.floorByConstraint,
            ceilingByConstraint: v.ceilingByConstraint,
            provenOptimal: v.provenOptimal,
          ),
      ]);
    }

    try {
      final ({PlanProposal proposal, SolverInput input}) result;
      // untilCancelled: the interactive Berechnen search never self-terminates —
      // it re-seeds forever (fresh per-seed budget, plateau abandons stale
      // seeds) and settles only via the token (footer-Abbrechen, or the preview
      // bar's Anwenden/Abbrechen) or a proven/pre-checked infeasibility.
      if (_mode == GenerateMode.adjust) {
        result = await _service.solveAdjust(
          selectedKlasseIds: _selected,
          constraintSpecs: specs,
          catalog: catalog,
          onProgress: onProgress,
          onVariants: (variants) => onVariants(variants, const []),
          cancelToken: token,
          untilCancelled: true,
        );
      } else {
        final request = _service.buildRequest(
          selectedKlasseIds: _selected,
          mode: _mode,
          constraintSpecs: specs,
          catalog: catalog,
        );
        final proposal = await _service.solve(
          request,
          onProgress: onProgress,
          onVariants: (variants) => onVariants(variants, request.replacing),
          cancelToken: token,
          untilCancelled: true,
        );
        result = (proposal: proposal, input: request.input);
      }
      // Only a previewable outcome hands the live session on to
      // [_previewConfirm]; infeasible / nothing-to-plan exits via dialogs.
      if (!result.proposal.feasible || result.proposal.nothingToPlan) {
        _closeLiveSession();
      }
      return result;
    } on SolveCancelled {
      _closeLiveSession();
      return null; // user aborted — the flow exits without a dialog
    } finally {
      _solveTicker?.cancel();
      _solveTicker = null;
      _solveStopwatch = null;
      if (mounted) {
        setState(() {
          _solving = false;
          _cancelToken = null;
        });
      }
    }
  }

  /// Discard a live preview session that won't reach [_previewConfirm]
  /// (abort / infeasible / nothing to plan / sidebar dispose). Cancelling a
  /// session whose decision was already made is a no-op.
  void _closeLiveSession() {
    if (_liveDecision == null) return;
    _liveDecision = null;
    widget.previewController?.cancel();
  }

  void _updateSolveDetail() {
    final sw = _solveStopwatch;
    if (sw == null) return;
    final hb = _lastHeartbeat;
    final proven = _provenOptimalCost;
    _solveDetail.value = hb == null
        ? '${sw.elapsed.inSeconds}s'
        : '${sw.elapsed.inSeconds}s · ${solveDetailText(hb.$1, hb.$2, provenOptimal: proven != null && hb.$2 <= proven)}';
  }

  Future<void> _sendChat() async {
    final text = _chat.text.trim();
    if (text.isEmpty) return;
    final llmConfig = await _resolveLlmConfig();
    if (!mounted) return;
    if (llmConfig == null) {
      _snack('Bitte zuerst unter „Plan-KI" ein Sprachmodell einrichten.');
      return;
    }
    // Conversation history *before* this message (plan.md Item 6) — captured
    // ahead of the transcript append so the current message isn't doubled.
    final history = historyFromEntries(_transcript.entries);
    setState(() => _busy = true);
    try {
      // Auto intent (plan.md Item 5): a tiny strict-schema call routes the
      // message. Degrades to a SnackBar, never a silently wrong action.
      // Wrapped in the blocking "thinking" dialog so Enter gives immediate
      // feedback: this first LLM call hits the model warm-up (can take ~a
      // minute), and without a spinner the sidebar just looks frozen. The
      // per-branch flows below show their own progress after this.
      final kind = await runWithThinkingDialog(
        context,
        'Anfrage wird verarbeitet…',
        () => _classifyIntent(llmConfig, text, history),
      );
      if (kind == null || !mounted) return; // snacked in _classifyIntent
      switch (kind) {
        case ChatIntentKind.rule:
          _transcript.add(UserChatMessage(text, intentLabel: 'Regel · Auto'));
          // Blueprint labels included: a rule may name a Vorplanung
          // ("Mathe der 10a am Stück" → consecutive).
          final specs = await translateAndConfirmRules(
            context: context,
            service: _service,
            llmConfig: llmConfig,
            catalog: _service.buildFullCatalog(includeBlueprints: true),
            text: text,
            history: history,
          );
          if (specs == null || !mounted) return;
          _addRules(specs);
        case ChatIntentKind.edit:
          _transcript
              .add(UserChatMessage(text, intentLabel: 'Plan ändern · Auto'));
          final outcome = await applyEditFromText(
            context: context,
            service: _service,
            text: text,
            llmConfig: llmConfig,
            specs: _enabledWorkingSpecs(),
            history: history,
            previewConfirm: _previewConfirm,
          );
          if (!mounted) return;
          if (outcome != null) {
            _transcript.add(EditResultEntry(
              editLabels: outcome.editLabels,
              planned: outcome.planned,
              deleted: outcome.deleted,
            ));
            _chat.clear();
          }
        case ChatIntentKind.question:
          _transcript.add(UserChatMessage(text, intentLabel: 'Frage · Auto'));
          await _streamAnswer(llmConfig, text, history);
          if (mounted) _chat.clear();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Auto-mode intent classification (plan.md Item 5): a tiny strict-schema
  /// call. Degrades to a SnackBar asking to rephrase — never a silently wrong
  /// action.
  Future<ChatIntentKind?> _classifyIntent(
    LlmConfig llmConfig,
    String text,
    List<LlmTurn> history,
  ) async {
    final provider = LlmConfigService.buildProvider(llmConfig);
    try {
      final kind = await ConstraintTranslator(provider)
          .classifyIntent(text, history: history);
      if (kind == null && mounted) {
        _snack('Absicht nicht erkannt — bitte als Regel, Änderung oder '
            'Frage umformulieren.');
      }
      return kind;
    } on LlmException catch (e) {
      if (mounted) _snack('Absicht konnte nicht erkannt werden: ${e.message}');
      return null;
    } finally {
      provider.close();
    }
  }

  /// "Frage" answers stream **inline into the transcript** (plan.md Item 4):
  /// an [AnswerEntry] is appended immediately and replaced on every streamed
  /// delta. Grounded in the working rules *and* a plan excerpt for the entities
  /// the question names (plan.md Item 9, [buildPlanQaContext]).
  Future<void> _streamAnswer(
    LlmConfig llmConfig,
    String question,
    List<LlmTurn> history,
  ) async {
    final rulesText = _activeRulesText();
    final model = widget.model;
    final planText = buildPlanQaContext(
      question: question,
      stunden: model.allStunden,
      lehrer: model.lehrerList(),
      classNames: {
        for (final k in model.allKlassen)
          if (k.id != null) k.id!: k.name,
      },
      roomNames: {
        for (final r in model.allRaeume)
          if (r.id != null) r.id!: r.name,
      },
      fachNames: {
        for (final f in model.fachListListenable.value)
          if (f.id != null) f.id!: f.shortName,
      },
      klassenRaum: {
        for (final k in model.allKlassen)
          if (k.id != null) k.id!: k.klassenRaumId,
      },
    );
    final started = DateTime.now();
    _transcript.add(AnswerEntry('', done: false, time: started));
    final provider = LlmConfigService.buildProvider(llmConfig);
    try {
      final full = await ConstraintTranslator(provider).answerQuestion(
        rulesText: rulesText,
        question: question,
        planText: planText,
        history: history,
        onDelta: (soFar) => _transcript
            .replaceLast(AnswerEntry(soFar, done: false, time: started)),
      );
      _transcript.replaceLast(AnswerEntry(full, done: true, time: started));
    } on LlmException catch (e) {
      _transcript.replaceLast(
          ErrorEntry('Antwort fehlgeschlagen: ${e.message}', time: started));
    } finally {
      provider.close();
    }
  }

  /// Append confirmed rule [specs] to the working set, skipping any already
  /// present (byte-identical spec after a canonicalising round-trip — repeated
  /// adds must not accumulate duplicates, which would double soft weights).
  void _addRules(List<ConstraintSpec> specs) {
    if (specs.isEmpty) return; // dialog already reported "nichts erkannt"
    String? canonical(Map<String, dynamic> spec) {
      final parsed = constraintSpecFromJson(spec);
      return parsed == null ? null : jsonEncode(parsed.toJson());
    }

    final stored = {for (final wc in _working) ?canonical(wc.spec)};
    final added = <ConstraintSpec>[];
    var skipped = 0;
    for (final s in specs) {
      if (stored.contains(jsonEncode(s.toJson()))) {
        skipped++;
        continue;
      }
      _working.add(_WorkingConstraint(s.toJson(), true));
      stored.add(jsonEncode(s.toJson()));
      added.add(s);
    }
    final catalog = _service.buildFullCatalog(includeBlueprints: true);
    _transcript.add(RuleResultEntry(
      savedLabels: [for (final s in added) s.label(catalog)],
      skipped: skipped,
    ));
    _chat.clear();
    if (added.isNotEmpty) setState(() => _dirty = true);
    _snack(added.isEmpty
        ? 'Regel(n) bereits vorhanden — nichts hinzugefügt.'
        : '${added.length} Regel(n) hinzugefügt'
            '${skipped > 0 ? ', $skipped bereits vorhanden' : ''}.');
  }

  /// One labelled rule per line for the chat "Frage" context: the rule text plus
  /// its aktiv/inaktiv and hart/weich markers.
  String _activeRulesText() {
    final catalog = _service.buildFullCatalog(includeBlueprints: true);
    return [
      for (final wc in _working)
        '- ${constraintSpecFromJson(wc.spec)?.label(catalog) ?? 'Unlesbar'} '
            '[${wc.enabled ? 'aktiv' : 'inaktiv'}, '
            '${specMapIsEffectivelySoft(wc.spec) ? 'weich' : 'hart'}]',
    ].join('\n');
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg),
        behavior: SnackBarBehavior.floating,
        // Float the toast in the wall area, clear of this sidebar, so it never
        // covers the "Berechnen" button / chat box the user just used (it would
        // otherwise block them until the snackbar expired).
        margin: const EdgeInsets.only(
            left: 16, right: _sidebarWidth + 16, bottom: 16),
      ));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      width: _sidebarWidth,
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: scheme.outlineVariant)),
        color: scheme.surface,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(theme, scheme),
          const Divider(height: 1),
          // Fixed top section (Vorlage / Modus / Klassen): always visible above
          // the fold, regardless of how long the rule list or transcript below
          // it grows.
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _sectionLabel(theme, 'Vorlage'),
                _presetBar(theme, scheme),
                const SizedBox(height: 16),
                _sectionLabel(theme, 'Modus'),
                _modeSelector(theme),
                const SizedBox(height: 16),
                _sectionLabel(theme, 'Klassen'),
                _classPicker(theme, scheme),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
              children: [
                _sectionLabel(theme, 'Regeln'),
                _constraintList(theme, scheme),
                _constraintActions(theme, scheme),
                const SizedBox(height: 16),
                // Session transcript (plan.md Item 4). Lives at the end of the
                // scrollable so appends read like a chat; auto-scrolled via
                // _scrollToBottom.
                Row(
                  children: [
                    Expanded(child: _sectionLabel(theme, 'Verlauf')),
                    ListenableBuilder(
                      listenable: _transcript,
                      builder: (context, _) => _transcript.isEmpty
                          ? const SizedBox.shrink()
                          : IconButton(
                              icon: const Icon(Icons.delete_sweep_outlined,
                                  size: 18),
                              tooltip: 'Verlauf leeren',
                              visualDensity: VisualDensity.compact,
                              onPressed: _busy ? null : _transcript.clear,
                            ),
                    ),
                  ],
                ),
                PlannerTranscript(controller: _transcript),
              ],
            ),
          ),
          const Divider(height: 1),
          _chatArea(theme, scheme),
          _calculateBar(theme),
        ],
      ),
    );
  }

  Widget _header(ThemeData theme, ColorScheme scheme) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Row(
          children: [
            Icon(Icons.auto_awesome, color: scheme.primary, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text('Planer', style: theme.textTheme.titleMedium),
            ),
            IconButton(
              icon: const Icon(Icons.close),
              tooltip: 'Schließen',
              onPressed: widget.onClose,
            ),
          ],
        ),
      );

  Widget _sectionLabel(ThemeData theme, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text, style: theme.textTheme.titleSmall),
      );

  /// Preset picker + Speichern / Speichern unter… / Umbenennen / Löschen.
  Widget _presetBar(ThemeData theme, ColorScheme scheme) {
    final ids = {kDefaultPresetId, for (final p in _savedPresets) ?p.id};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: InputDecorator(
                decoration: const InputDecoration(
                  isDense: true,
                  border: OutlineInputBorder(),
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    isDense: true,
                    isExpanded: true,
                    value: ids.contains(_dropdownValue)
                        ? _dropdownValue
                        : kDefaultPresetId,
                    items: [
                      const DropdownMenuItem(
                        value: kDefaultPresetId,
                        child: Text(kDefaultPresetName),
                      ),
                      for (final p in _savedPresets)
                        if (p.id != null)
                          DropdownMenuItem(
                            value: p.id,
                            child:
                                Text(p.name, overflow: TextOverflow.ellipsis),
                          ),
                    ],
                    onChanged: _busy
                        ? null
                        : (v) {
                            if (v != null) _selectPreset(v);
                          },
                  ),
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.save_outlined),
              tooltip: _isSavedActive ? 'Speichern' : 'Als Vorlage speichern',
              // Enabled on *any* unsaved change — constraints or class selection.
              // The virtual Standard preset can't be overwritten, so saving it
              // creates a new preset ("Speichern unter…") instead.
              onPressed: (_busy || !_dirty)
                  ? null
                  : (_isSavedActive ? _savePreset : _savePresetAs),
            ),
            PopupMenuButton<String>(
              tooltip: 'Weitere Aktionen',
              enabled: !_busy,
              onSelected: (v) {
                switch (v) {
                  case 'saveAs':
                    _savePresetAs();
                  case 'rename':
                    _renamePreset();
                  case 'delete':
                    _deletePreset();
                }
              },
              itemBuilder: (ctx) => [
                const PopupMenuItem(
                  value: 'saveAs',
                  child: Text('Speichern unter…'),
                ),
                if (_isSavedActive) ...[
                  const PopupMenuItem(
                    value: 'rename',
                    child: Text('Umbenennen'),
                  ),
                  const PopupMenuItem(
                    value: 'delete',
                    child: Text('Löschen'),
                  ),
                ],
              ],
            ),
          ],
        ),
        // With autosave on, edits persist on their own, so the "geändert" nag
        // would be misleading — hide it.
        if (_dirty && !_autosave)
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 2),
            child: Text(
              _isSavedActive
                  ? 'Geändert — „Speichern" übernimmt es in die Vorlage.'
                  : 'Standard-Vorlage geändert — mit „Speichern unter…" sichern.',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        // Autosave toggle — only for a real saved preset (the virtual Standard
        // preset can't be saved into). Its state lives on the preset.
        if (_isSavedActive)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(
              children: [
                Checkbox(
                  value: _autosave,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onChanged: _busy ? null : (v) => _toggleAutosave(v ?? false),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: GestureDetector(
                    onTap: _busy ? null : () => _toggleAutosave(!_autosave),
                    child: Text(
                      'Automatisch speichern',
                      style: theme.textTheme.labelMedium
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _modeSelector(ThemeData theme) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SegmentedButton<GenerateMode>(
            segments: const [
              ButtonSegment(
                value: GenerateMode.adjust,
                label: Text('Anpassen'),
                icon: Icon(Icons.auto_fix_high, size: 18),
              ),
              ButtonSegment(
                value: GenerateMode.replace,
                label: Text('Ersetzen'),
                icon: Icon(Icons.restart_alt, size: 18),
              ),
            ],
            selected: {_mode},
            showSelectedIcon: false,
            onSelectionChanged: (s) {
              // Mode is preset state (PlanPresetDoc.mode) — mark the preset
              // dirty (autosaves when enabled; else persisted on Speichern).
              setState(() {
                _mode = s.first;
                _dirty = true;
              });
            },
          ),
          const SizedBox(height: 6),
          Text(
            switch (_mode) {
              GenerateMode.adjust =>
                'Bestehender Plan bleibt erhalten, wird aber für die Regeln '
                    'mit möglichst wenig Verschiebungen angepasst; fehlende '
                    'Stunden werden ergänzt.',
              GenerateMode.replace =>
                'Bestehende Stunden der gewählten Klassen werden gelöscht '
                    'und neu geplant.',
            },
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      );

  Widget _classPicker(ThemeData theme, ColorScheme scheme) {
    final names = [
      for (final k in widget.model.allKlassen)
        if (_selected.contains(k.id)) k.name,
    ]..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.checklist, size: 18),
          label: Text(_selected.isEmpty
              ? 'Klassen wählen'
              : '${_selected.length} Klasse(n) gewählt'),
          onPressed: _busy ? null : _pickClasses,
        ),
        if (names.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final n in names)
                  Chip(
                    label: Text(n),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _constraintList(ThemeData theme, ColorScheme scheme) {
    final catalog = _service.buildFullCatalog(includeBlueprints: true);
    if (_working.isEmpty) {
      return Text(
        'Keine Regeln. Füge unten welche in normaler Sprache hinzu oder '
        'setze die Standardregeln.',
        style:
            theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
      );
    }
    return Column(
      children: [
        for (final wc in _working) _constraintRow(theme, scheme, wc, catalog),
      ],
    );
  }

  /// Add-defaults (shown only when a default rule is missing) + clear-all.
  Widget _constraintActions(ThemeData theme, ColorScheme scheme) {
    final presentTypes = {for (final wc in _working) wc.spec['type']};
    final missing = [
      for (final m in defaultPlanConstraintSpecMaps)
        if (!presentTypes.contains(m['type'])) m,
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          if (missing.isNotEmpty)
            TextButton.icon(
              icon: const Icon(Icons.playlist_add_check, size: 18),
              label: const Text('Standardregeln'),
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        for (final m in missing) {
                          _working.add(_WorkingConstraint({...m}, true));
                        }
                        _dirty = true;
                      }),
            ),
          const Spacer(),
          if (_working.isNotEmpty)
            TextButton.icon(
              icon: const Icon(Icons.delete_sweep_outlined, size: 18),
              label: const Text('Alle löschen'),
              style: TextButton.styleFrom(foregroundColor: scheme.error),
              onPressed: _busy
                  ? null
                  : () async {
                      if (await _confirm('Alle Regeln löschen?',
                          'Alle Regeln dieser Vorlage werden entfernt.')) {
                        setState(() {
                          _working.clear();
                          _dirty = true;
                        });
                      }
                    },
            ),
        ],
      ),
    );
  }

  Widget _constraintRow(
    ThemeData theme,
    ColorScheme scheme,
    _WorkingConstraint wc,
    EntityCatalog catalog,
  ) {
    final spec = constraintSpecFromJson(wc.spec);
    final label = spec?.label(catalog) ?? 'Unlesbare Regel';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Switch(
            value: wc.enabled,
            onChanged: _busy
                ? null
                : (v) => setState(() {
                      wc.enabled = v;
                      _dirty = true;
                    }),
          ),
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: wc.enabled ? null : scheme.onSurfaceVariant,
                decoration: spec == null ? TextDecoration.lineThrough : null,
              ),
            ),
          ),
          _hardSoftControl(theme, scheme, wc),
          IconButton(
            icon: const Icon(Icons.delete_outline, size: 18),
            tooltip: 'Entfernen',
            onPressed: _busy
                ? null
                : () => setState(() {
                      _working.remove(wc);
                      _dirty = true;
                    }),
          ),
        ],
      ),
    );
  }

  /// Per-rule Hart/Weich control. Toggleable for the domain-filter rules;
  /// otherwise a fixed, greyed label (hard-only counting/structural rules, or
  /// the always-soft preferences) with a tooltip explaining why.
  Widget _hardSoftControl(
      ThemeData theme, ColorScheme scheme, _WorkingConstraint wc) {
    final type = wc.spec['type'] as String? ?? '';
    if (constraintTypeSupportsSoft(type)) {
      final isSoft = specMapIsSoft(wc.spec);
      return Tooltip(
        message: 'Zwischen harter Regel und Wunsch umschalten',
        child: TextButton(
          onPressed: _busy ? null : () => _toggleSoft(wc),
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
          child: Text(isSoft ? 'weich' : 'hart'),
        ),
      );
    }
    final isSoftOnly = ConstraintSpec.softOnlyTypes.contains(type);
    return Tooltip(
      message: isSoftOnly
          ? 'Diese Regel ist immer ein Wunsch (weich)'
          : 'Diese Regel kann nur hart sein',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(
          isSoftOnly ? 'weich' : 'hart',
          style: theme.textTheme.labelMedium
              ?.copyWith(color: scheme.onSurfaceVariant.withValues(alpha: 0.6)),
        ),
      ),
    );
  }

  /// Flip a toggleable rule between hard and soft by rewriting its spec's `soft`
  /// flag in the working set.
  void _toggleSoft(_WorkingConstraint wc) {
    setState(() {
      final spec = {...wc.spec};
      if (specMapIsSoft(spec)) {
        spec.remove('soft');
        spec.remove('weight');
      } else {
        spec['soft'] = true;
        spec['weight'] ??= 1;
      }
      wc.spec = spec;
      _dirty = true;
    });
  }

  Widget _chatArea(ThemeData theme, ColorScheme scheme) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Shortcuts(
                shortcuts: const {
                  SingleActivator(LogicalKeyboardKey.enter): _SendIntent(),
                  SingleActivator(LogicalKeyboardKey.numpadEnter): _SendIntent(),
                },
                child: Actions(
                  actions: {
                    _SendIntent: CallbackAction<_SendIntent>(
                      onInvoke: (_) {
                        if (!_busy) _sendChat();
                        return null;
                      },
                    ),
                  },
                  child: TextField(
                    controller: _chat,
                    minLines: 1,
                    maxLines: 4,
                    enabled: !_busy,
                    decoration: const InputDecoration(
                      isDense: true,
                      border: OutlineInputBorder(),
                      hintText: 'Regel, Änderung oder Frage — Enter sendet',
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            IconButton.filledTonal(
              icon: const Icon(Icons.send),
              tooltip: 'Senden (Enter)',
              onPressed: _busy ? null : _sendChat,
            ),
          ],
        ),
      );

  Widget _calculateBar(ThemeData theme) {
    if (!_solving) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        child: FilledButton.icon(
          icon: const Icon(Icons.play_arrow),
          label: const Text('Berechnen'),
          onPressed: _busy ? null : _calculate,
        ),
      );
    }
    // Inline solve progress (plan.md Item 2): the wall stays interactive.
    // Solutions show themselves: each incumbent streams straight into the wall
    // ghost preview (see [_driveSolve]), where Anwenden stops the search and
    // takes the shown solution — so the only affordance here is Abbrechen
    // (non-null on both platforms now while a solve runs).
    final token = _cancelToken;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const LinearProgressIndicator(),
          const SizedBox(height: 6),
          ValueListenableBuilder<String?>(
            valueListenable: _solveDetail,
            builder: (context, text, _) => Text(
              text == null
                  ? 'Plan wird berechnet…'
                  : 'Plan wird berechnet… $text',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          if (token != null) ...[
            const SizedBox(height: 6),
            OutlinedButton(
              onPressed: () => token.cancel(),
              child: const Text('Abbrechen'),
            ),
          ],
        ],
      ),
    );
  }
}
