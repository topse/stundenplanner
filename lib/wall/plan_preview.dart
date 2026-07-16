/// Wall ghost preview of an automatic-plan proposal (plan.md Item 7).
///
/// [buildPlanPreview] is the **pure** derivation from a proposal's
/// `planned` / `replacing` doc lists to a per-[CellKey] change map: a planned
/// doc whose id already exists on the wall is a **move** (ghost at the
/// destination, dimmed source), a fresh id is a **create**, and every
/// `replacing` doc (plus its coupling partners, mirroring
/// `applyGeneratedPlan`) is a **delete**. Every change fans out across all
/// three anchor kinds (klasse / lehrer / effective-raum cell), so the ghosts
/// render identically on every wall preset (CLAUDE.md §⚑1 + Engineering
/// Principle 5).
///
/// [PlanPreviewController] is the wall-side owner of the transient preview
/// state: the flow helpers hand it a proposal via [PlanPreviewController.confirm]
/// and await the planner's Anwenden / Abbrechen from the floating confirm bar.
/// While active it watches [TimetableDataModel.remoteChanges] and cancels the
/// preview when a remote edit touches an affected id or cell (same philosophy
/// as `WallHistory.noteRemoteChange` — previewing over a concurrent editor has
/// no defined meaning). **Nothing here writes** — the accepted proposal is
/// applied by the caller through the normal `applyGeneratedPlan` path (§⚑2).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/stunde.dart';
import 'cell_key.dart';
import 'column_anchor.dart';
import 'remote_change.dart';
import 'timetable_data_model.dart';

/// How a single stunde participates in a previewed cell.
enum PreviewChangeKind {
  /// A fresh doc the plan will write here.
  created,

  /// An existing doc the plan moves **into** this cell (from
  /// [PreviewEntry.otherDay]/[PreviewEntry.otherSlot]).
  movedIn,

  /// An existing doc the plan moves **out of** this cell (to
  /// [PreviewEntry.otherDay]/[PreviewEntry.otherSlot]).
  movedOut,

  /// An existing doc the plan deletes.
  deleted,
}

/// One stunde-level change at one cell. [stunde] is the post-apply image for
/// [PreviewChangeKind.created]/[PreviewChangeKind.movedIn] and the current
/// wall image for [PreviewChangeKind.movedOut]/[PreviewChangeKind.deleted].
class PreviewEntry {
  const PreviewEntry({
    required this.kind,
    required this.stunde,
    this.otherDay,
    this.otherSlot,
  });

  final PreviewChangeKind kind;
  final Stunde stunde;

  /// The move's counterpart slot: source for [PreviewChangeKind.movedIn],
  /// destination for [PreviewChangeKind.movedOut]. Null for create/delete.
  final int? otherDay;
  final int? otherSlot;
}

/// Aggregated changes for one [CellKey]. A cell can gain and lose stunden in
/// the same proposal (one lesson moves out, another moves in), and a
/// multi-teacher cell can carry several entries per direction.
class PreviewCellChange {
  const PreviewCellChange({
    this.incoming = const [],
    this.outgoing = const [],
  });

  /// [PreviewChangeKind.created] / [PreviewChangeKind.movedIn] entries —
  /// rendered as ghost Plättchen at this cell.
  final List<PreviewEntry> incoming;

  /// [PreviewChangeKind.movedOut] / [PreviewChangeKind.deleted] entries —
  /// rendered as a dim / red scrim over the settled content.
  final List<PreviewEntry> outgoing;

  bool get hasDeletion =>
      outgoing.any((e) => e.kind == PreviewChangeKind.deleted);
  bool get hasMoveOut =>
      outgoing.any((e) => e.kind == PreviewChangeKind.movedOut);
}

/// The derived, render-ready preview of one proposal.
class PlanPreview {
  const PlanPreview({
    required this.cells,
    required this.affectedStundeIds,
    required this.createdCount,
    required this.movedCount,
    required this.deletedCount,
    this.notes = const [],
  });

  /// Every affected cell across all three anchor kinds.
  final Map<CellKey, PreviewCellChange> cells;

  /// Ids of existing docs the proposal touches (moved + deleted, incl.
  /// coupling partners of deletions). A remote change to any of them cancels
  /// the preview.
  final Set<String> affectedStundeIds;

  final int createdCount;
  final int movedCount;
  final int deletedCount;

  /// Free-text context lines for the confirm bar (e.g. the chat-edit's
  /// applied-edit labels and "nicht umgesetzt" items).
  final List<String> notes;

  bool get isEmpty => cells.isEmpty;

  /// Compact German summary for the confirm bar / transcript.
  String get summary {
    final parts = <String>[
      if (createdCount > 0) '$createdCount neu',
      if (movedCount > 0) '$movedCount verschoben',
      if (deletedCount > 0) '$deletedCount gelöscht',
    ];
    return parts.isEmpty ? 'Keine Änderungen' : parts.join(' · ');
  }
}

/// Derive the per-cell preview from a proposal. Pure — every wall lookup is
/// injected:
///
/// * [existingById] resolves a planned doc's id to its current wall image
///   (non-null = the plan **moves** that doc; null = it **creates** one).
/// * [klassenRaumOf] supplies the klasse's inherited room so the effective
///   raum cell (`stunde.raumId ?? klassenRaum`) fans out correctly.
/// * [couplingPartnerIdsOf] expands each deletion to its coupling group —
///   `applyGeneratedPlan` deletes group-atomically, so the preview must show
///   the partners going too.
///
/// A planned doc whose position and effective room are unchanged contributes
/// nothing (and doesn't count as moved).
PlanPreview buildPlanPreview({
  required Iterable<Stunde> planned,
  required Iterable<Stunde> replacing,
  required Stunde? Function(String id) existingById,
  required String? Function(String klasseId) klassenRaumOf,
  Iterable<String> Function(String id) couplingPartnerIdsOf = _noPartners,
  List<String> notes = const [],
}) {
  final cells = <CellKey, _MutableCellChange>{};
  final affectedIds = <String>{};

  List<CellKey> keysFor(Stunde s) => [
        CellKey.klasse(s.klasseId, s.day, s.slot),
        CellKey.lehrer(s.teacherId, s.day, s.slot),
        if (s.raumId ?? klassenRaumOf(s.klasseId) case final raum?)
          CellKey.raum(raum, s.day, s.slot),
      ];

  void add(Stunde s, PreviewEntry entry) {
    for (final key in keysFor(s)) {
      cells.putIfAbsent(key, _MutableCellChange.new).add(entry);
    }
  }

  // Deletions first (incl. coupling partners), so the planned loop can skip
  // any doc that is being replaced wholesale.
  final deletedIds = <String>{};
  final toDelete = <String, Stunde>{};
  for (final s in replacing) {
    final id = s.id;
    if (id == null) continue;
    toDelete[id] = existingById(id) ?? s;
    for (final pid in couplingPartnerIdsOf(id)) {
      final partner = existingById(pid);
      if (partner != null) toDelete[pid] = partner;
    }
  }
  for (final entry in toDelete.entries) {
    deletedIds.add(entry.key);
    affectedIds.add(entry.key);
    add(entry.value,
        PreviewEntry(kind: PreviewChangeKind.deleted, stunde: entry.value));
  }

  var created = 0;
  var moved = 0;
  for (final p in planned) {
    final id = p.id;
    final existing =
        (id != null && !deletedIds.contains(id)) ? existingById(id) : null;
    if (existing == null) {
      created++;
      add(p, PreviewEntry(kind: PreviewChangeKind.created, stunde: p));
      continue;
    }
    final oldRaum = existing.raumId ?? klassenRaumOf(existing.klasseId);
    final newRaum = p.raumId ?? klassenRaumOf(p.klasseId);
    final unchanged = existing.day == p.day &&
        existing.slot == p.slot &&
        existing.klasseId == p.klasseId &&
        existing.teacherId == p.teacherId &&
        oldRaum == newRaum;
    if (unchanged) continue;
    moved++;
    affectedIds.add(id!);
    add(
      existing,
      PreviewEntry(
        kind: PreviewChangeKind.movedOut,
        stunde: existing,
        otherDay: p.day,
        otherSlot: p.slot,
      ),
    );
    add(
      p,
      PreviewEntry(
        kind: PreviewChangeKind.movedIn,
        stunde: p,
        otherDay: existing.day,
        otherSlot: existing.slot,
      ),
    );
  }

  return PlanPreview(
    cells: {
      for (final e in cells.entries) e.key: e.value.freeze(),
    },
    affectedStundeIds: affectedIds,
    createdCount: created,
    movedCount: moved,
    deletedCount: toDelete.length,
    notes: notes,
  );
}

Iterable<String> _noPartners(String _) => const [];

class _MutableCellChange {
  final List<PreviewEntry> incoming = [];
  final List<PreviewEntry> outgoing = [];

  void add(PreviewEntry e) {
    switch (e.kind) {
      case PreviewChangeKind.created || PreviewChangeKind.movedIn:
        incoming.add(e);
      case PreviewChangeKind.movedOut || PreviewChangeKind.deleted:
        outgoing.add(e);
    }
  }

  PreviewCellChange freeze() => PreviewCellChange(
        incoming: List.unmodifiable(incoming),
        outgoing: List.unmodifiable(outgoing),
      );
}

/// Hidden columns holding previewed cells, to be appended transiently at the
/// end of the wall's column list while the preview is active — same cosmetic
/// mechanism as `revealedAnchorsForHover` (never mutates the layout). Only
/// anchors of kinds already present in [visibleAnchors] are revealed, so each
/// preset reveals its own kind (Klassen preset → hidden klasse columns, Lehrer
/// preset → hidden lehrer columns, …) and a mixed Custom layout reveals the
/// kinds it shows. Sorted by [nameOf] for a stable, explainable order.
List<ColumnAnchor> previewRevealAnchors({
  required PlanPreview preview,
  required Iterable<ColumnAnchor> visibleAnchors,
  required String? Function(ColumnAnchor anchor) nameOf,
}) {
  final visible = visibleAnchors.toSet();
  final visibleKinds = {for (final a in visible) a.runtimeType};
  if (visibleKinds.isEmpty) return const [];
  final out = <ColumnAnchor>{};
  for (final key in preview.cells.keys) {
    final a = key.anchor;
    if (!visibleKinds.contains(a.runtimeType)) continue;
    if (visible.contains(a)) continue;
    if (nameOf(a) == null) continue; // dangling id — nothing to render
    out.add(a);
  }
  final sorted = out.toList()
    ..sort((a, b) => (nameOf(a) ?? a.id).compareTo(nameOf(b) ?? b.id));
  return sorted;
}

/// One selectable solution offered to the preview. [cost] is the solver
/// objective (lower = better); null when unknown (single-plan runs). [score]
/// is the normalised 0–10 quality (10 = at the provable floor) — **static**,
/// derived from this plan + the instance bounds only, so it never changes as
/// other solutions stream in. [costByConstraint] splits the cost per soft goal
/// (label → penalty) for the solution detail pane; [floorByConstraint] /
/// [ceilingByConstraint] carry each goal's provable minimum / worst case (the
/// pane renders a penalty equal to its floor as „Minimum erreicht" and scores
/// each goal between the two). [provenOptimal] flags a plan certified optimal
/// („Besser-geht-nicht-Lösung" — cost reached the summed floor, or the solver
/// exhausted its tree); false only means "no proof". Kept as its own type so
/// this library stays free of planner-layer imports.
class PreviewVariant {
  const PreviewVariant({
    required this.planned,
    this.cost,
    this.score,
    this.costByConstraint,
    this.floorByConstraint,
    this.ceilingByConstraint,
    this.provenOptimal = false,
  });

  final List<Stunde> planned;
  final int? cost;
  final double? score;
  final Map<String, int>? costByConstraint;
  final Map<String, int>? floorByConstraint;
  final Map<String, int>? ceilingByConstraint;
  final bool provenOptimal;
}

/// Wall-side owner of the transient preview mode. `_WallBody` creates one and
/// renders from [preview]; the plan flows hand it solution [PreviewVariant]s
/// and await the planner's decision from the floating confirm bar: the
/// **chosen variant** (resolved at click time, so a late-arriving better
/// solution can never shift the pick) on Anwenden, `null` on Abbrechen / Esc /
/// auto-cancel. The bar pages through the variants via [selectVariant] — the
/// ghosts re-render per solution before anything is written.
///
/// Two entry shapes over one session model:
/// * [confirm] — the complete variant list is known up front (chat-edit, the
///   modal-fallback paths).
/// * **Live session** (THEMENSPEICHER "solver ui") — [beginSession] opens the
///   pending decision before any solution exists; [updateVariants] streams
///   the solver's improving incumbents in (the *first* call shows the ghosts,
///   so the wall switches to a solution the moment one exists while the
///   search keeps running); [searchDone] flips [searching] off when the
///   solver finishes. The decision can complete at any point in between —
///   the caller stops the solver when it does.
///
/// The variant list is **append-only in arrival order** (the pool never
/// reorders or evicts), and the shown ghosts **never switch on their own**
/// (THEMENSPEICHER solution list view: "if a new solution comes in, our
/// current view focus does not change"): the first solution opens the preview
/// and stays focused until the planner selects another; the pick is kept
/// across updates by the planned-docs identity.
///
/// Only one preview can be active at a time — a second [beginSession] /
/// [confirm] while one is pending cancels the first (its awaiter gets `null`).
class PlanPreviewController {
  PlanPreviewController({
    required this.model,
    this.onNotice,
    this.liveUpdateThrottle = const Duration(milliseconds: 300),
  }) {
    _remoteSub = model.remoteChanges.listen(_onRemoteChange);
  }

  final TimetableDataModel model;

  /// Surface for auto-cancel messages ("Vorschau verworfen — …"). Wired to the
  /// app SnackBar bus by the wall; null in tests.
  final void Function(String message)? onNotice;

  /// Minimum interval between ghost rebuilds while variants stream in — early
  /// branch-and-bound improvements arrive in bursts, and re-deriving N
  /// previews plus repainting every affected cell per incumbent would churn.
  /// Trailing-edge: the newest queued list always lands. Zero in tests.
  final Duration liveUpdateThrottle;

  /// The active preview (the currently selected variant's), or null. Cells
  /// subscribe and render ghosts.
  final ValueNotifier<PlanPreview?> preview = ValueNotifier(null);

  /// Index of the variant currently shown, `0` = the first-found solution
  /// (arrival order). Only meaningful while a preview is active; the confirm
  /// bar's solution list subscribes for its selection highlight.
  final ValueNotifier<int> variantIndex = ValueNotifier(0);

  /// True while a live session's solver is still searching — the confirm bar
  /// shows its "Suche läuft…" indicator from this.
  final ValueNotifier<bool> searching = ValueNotifier(false);

  List<PreviewVariant> _variants = const [];
  List<PlanPreview> _previews = const [];
  List<Stunde> _replacing = const [];
  List<String> _notes = const [];
  Completer<PreviewVariant?>? _decision;
  StreamSubscription<RemoteChange>? _remoteSub;
  Timer? _pendingUpdate;
  List<PreviewVariant>? _queuedVariants;
  DateTime? _lastVariantsApplied;

  bool get isActive => preview.value != null;

  int get variantCount => _variants.length;

  /// Solver cost of variant [index]; null when unknown.
  int? costOf(int index) =>
      (index >= 0 && index < _variants.length) ? _variants[index].cost : null;

  /// Normalised 0–10 quality of variant [index]; null when unknown.
  double? scoreOf(int index) =>
      (index >= 0 && index < _variants.length) ? _variants[index].score : null;

  /// Per-soft-goal cost split of variant [index] (label → penalty), for the
  /// solution detail pane; null when unknown / no objective.
  Map<String, int>? costBreakdownOf(int index) =>
      (index >= 0 && index < _variants.length)
          ? _variants[index].costByConstraint
          : null;

  /// Per-soft-goal provable minimums of variant [index] (label → floor), for
  /// the detail pane's „Minimum erreicht" rendering; null when not computed.
  Map<String, int>? costFloorsOf(int index) =>
      (index >= 0 && index < _variants.length)
          ? _variants[index].floorByConstraint
          : null;

  /// Per-soft-goal worst-case ceilings of variant [index] (label → ceiling),
  /// the 0 end of each goal's score; null when not computed.
  Map<String, int>? costCeilingsOf(int index) =>
      (index >= 0 && index < _variants.length)
          ? _variants[index].ceilingByConstraint
          : null;

  /// Whether variant [index] is certified optimal („Besser-geht-nicht-Lösung");
  /// false only means "no proof", never "not optimal".
  bool provenOptimalOf(int index) =>
      index >= 0 && index < _variants.length && _variants[index].provenOptimal;

  /// Enter preview mode for a proposal's complete solution [variants]
  /// (arrival order) and complete with the planner's decision: the chosen
  /// [PreviewVariant] on Anwenden (the caller then applies its `planned`
  /// through `applyGeneratedPlan`), `null` on Abbrechen / Esc / auto-cancel.
  Future<PreviewVariant?> confirm({
    required List<PreviewVariant> variants,
    required List<Stunde> replacing,
    List<String> notes = const [],
  }) {
    if (variants.isEmpty) {
      cancel();
      return Future.value(null);
    }
    final decision = beginSession(replacing: replacing, notes: notes);
    updateVariants(variants);
    searchDone();
    return decision;
  }

  /// Open a live session: the decision future exists from here on (so the
  /// caller can react the moment the planner decides), but nothing renders
  /// until the first [updateVariants] delivers a solution.
  Future<PreviewVariant?> beginSession({
    required List<Stunde> replacing,
    List<String> notes = const [],
  }) {
    cancel(); // a stale pending preview loses to the new one
    _replacing = replacing;
    _notes = notes;
    searching.value = true;
    final decision = _decision = Completer<PreviewVariant?>();
    return decision.future;
  }

  /// Replace the session's variant list (arrival order, append-only upstream)
  /// — throttled to [liveUpdateThrottle]. No-op once the decision is made (a
  /// late incumbent must not resurrect a closed session).
  void updateVariants(List<PreviewVariant> variants) {
    if (_decision == null || variants.isEmpty) return;
    final last = _lastVariantsApplied;
    final sinceLast =
        last == null ? liveUpdateThrottle : DateTime.now().difference(last);
    if (sinceLast < liveUpdateThrottle) {
      _queuedVariants = variants;
      _pendingUpdate ??=
          Timer(liveUpdateThrottle - sinceLast, _flushQueuedVariants);
      return;
    }
    _applyVariants(variants);
  }

  /// The solver finished — no more variants will arrive. The pending decision
  /// (and the ghosts) stay until the planner decides.
  void searchDone() {
    if (_decision == null) return;
    _flushQueuedVariants();
    searching.value = false;
    // An all-empty preview is hidden *while* searching (see [_applyVariants]);
    // once the search is over it is the final answer, so show it ("Keine
    // Änderungen" in the bar) rather than leaving the decision invisible.
    if (preview.value == null && _previews.isNotEmpty) {
      preview.value = _previews[variantIndex.value];
    }
  }

  void _flushQueuedVariants() {
    _pendingUpdate?.cancel();
    _pendingUpdate = null;
    final queued = _queuedVariants;
    _queuedVariants = null;
    if (queued != null && _decision != null) _applyVariants(queued);
  }

  void _applyVariants(List<PreviewVariant> variants) {
    _lastVariantsApplied = DateTime.now();
    final previous = variantIndex.value < _variants.length
        ? _variants[variantIndex.value]
        : null;
    _variants = List.unmodifiable(variants);
    _previews = [
      for (final v in variants)
        buildPlanPreview(
          planned: v.planned,
          replacing: _replacing,
          existingById: model.stundeById,
          klassenRaumOf: (kid) => model.klasseFor(kid).value?.klassenRaumId,
          couplingPartnerIdsOf: model.couplingPartnersOf,
          notes: _notes,
        ),
    ];
    // The focus never moves on its own (THEMENSPEICHER list view): re-locate
    // the shown variant by identity — the list is append-only upstream, so it
    // is normally still there; if a caller replaced the list wholesale, hold
    // the index rather than jumping to another plan. A fresh session starts at
    // the first-found solution (index 0).
    var index = 0;
    if (previous != null) {
      final kept = _indexOfVariant(previous);
      index = kept >= 0
          ? kept
          : variantIndex.value.clamp(0, _variants.length - 1);
    }
    variantIndex.value = index;
    // While the search is still running, a session whose every variant changes
    // nothing (the adjust mode's "keep everything" incumbent) stays invisible —
    // an empty "Vorschau" bar mid-search would only confuse. [searchDone]
    // reveals it if it is the final answer.
    final allEmpty = _previews.every((p) => p.isEmpty);
    preview.value = (searching.value && allEmpty) ? null : _previews[index];
  }

  /// Locate [previous] in the updated [_variants]. Each plan's `planned` doc
  /// list is mapped **once** upstream (the pool dedups by placement), so it is a
  /// stable object across live updates and identity is a reliable key — a
  /// proven-optimal upgrade re-wraps the variant but preserves the `planned`
  /// list. Returns -1 when the plan is gone (wholesale list replacement).
  ///
  /// **No cost fallback**: in multi-solution mode many plans share the same cost
  /// (several tied at the optimum), so a `v.cost == previous.cost` match would
  /// wrongly snap to the *first* same-cost plan and jump the user off their pick.
  int _indexOfVariant(PreviewVariant previous) {
    for (var i = 0; i < _variants.length; i++) {
      final v = _variants[i];
      if (identical(v, previous) || identical(v.planned, previous.planned)) {
        return i;
      }
    }
    return -1;
  }

  /// Show variant [index]'s ghosts (clamped). The pending decision stays
  /// open; the pick is kept across live updates.
  void selectVariant(int index) {
    if (_previews.isEmpty) return;
    final i = index.clamp(0, _previews.length - 1);
    variantIndex.value = i;
    preview.value = _previews[i];
  }

  /// Anwenden: clear the ghosts first (so the optimistic writes repaint a
  /// clean wall), then release the awaiting flow with the selected variant.
  void apply() => _finish(
      variantIndex.value < _variants.length ? _variants[variantIndex.value] : null);

  /// Abbrechen / Esc / remote-change auto-cancel: leaves zero trace.
  void cancel() => _finish(null);

  void _finish(PreviewVariant? selected) {
    final decision = _decision;
    _decision = null;
    _variants = const [];
    _previews = const [];
    _replacing = const [];
    _notes = const [];
    _pendingUpdate?.cancel();
    _pendingUpdate = null;
    _queuedVariants = null;
    _lastVariantsApplied = null;
    if (searching.value) searching.value = false;
    if (preview.value != null) preview.value = null;
    if (decision != null && !decision.isCompleted) decision.complete(selected);
  }

  /// A remote edit to an affected id (moved/deleted doc) or into an affected
  /// cell invalidates the previewed state — cancel loudly instead of letting
  /// the ghosts drift from reality. Checked across **every** variant, not just
  /// the visible one: the user may page to any of them before deciding.
  void _onRemoteChange(RemoteChange change) {
    if (_previews.isEmpty) return;
    final hit = _previews.any((p) =>
        (change.stundeId != null &&
            p.affectedStundeIds.contains(change.stundeId)) ||
        p.cells.containsKey(change.cell));
    if (hit) {
      cancel();
      onNotice?.call(
          'Vorschau verworfen — der Plan wurde von anderer Stelle geändert.');
    }
  }

  void dispose() {
    _finish(null);
    _remoteSub?.cancel();
    _remoteSub = null;
    preview.dispose();
    variantIndex.dispose();
    searching.dispose();
  }
}
