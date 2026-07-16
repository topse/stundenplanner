part of 'wall_screen.dart';

/// Plättchen cell. Renders a block spanning `cellKeys.length` consecutive
/// slots × teachers-in-the-first-cell. Single cell = `cellKeys.length == 1`;
/// 2-slot collapsed run = `cellKeys.length == 2`; future 3+ slot runs use
/// the same widget without further changes.
///
/// Wraps the entire teacher Row in **one** Draggable + GestureDetector. The
/// drag picks up every stunde across every cell key (modulo coupling and
/// Space-expand single-cell scope); `childWhenDragging` fades the whole
/// block so multi-teacher and multi-slot sources both show their full
/// "what's moving" footprint without per-teacher fade tracking. The
/// click/touch hit-test uses pointer.localDx to choose which teacher's
/// half-width column was touched — applied to the drag-session anchor,
/// the coupling-group lookup, and the context-menu `attributeTargets`.
class _PlaettchenCell extends StatefulWidget {
  const _PlaettchenCell({
    required this.model,
    required this.anchor,
    required this.cellKeys,
    required this.isFirstOfDay,
    required this.ui,
    this.suppressBodyConflictBorder = false,
  });

  final TimetableDataModel model;
  final ColumnAnchor anchor;

  /// When true, the per-teacher conflict **borders** are suppressed so the
  /// single cell-level conflict border (drawn by the surrounding
  /// `_OccupiedCell`/`_CollisionVisual`) is the only red outline — a
  /// multi-teacher conflict cell reads as one bordered cell instead of one
  /// border per contained Plättchen. The per-teacher red name/room badges are
  /// kept (they still say *which* teacher/room collides). Set by `_OccupiedCell`
  /// while a drag is active over a single-slot cell (the cell-level border
  /// then carries both the settled and the predicted conflict); off
  /// (per-teacher borders shown) in the settled state and for multi-slot runs.
  final bool suppressBodyConflictBorder;

  /// Cell keys covered by this block, in slot order. Length 1 for single
  /// cells; length 2 for today's collapsed pairs; length 3+ when a future
  /// `runAt` returns longer runs. Invariants: same klasseId + day, slot
  /// ascending and contiguous.
  final List<CellKey> cellKeys;

  /// Day-divider top border. Only meaningful for the multi-slot case
  /// (single cells get the divider from their `_CellView` wrapper).
  final bool isFirstOfDay;
  final _WallUiState ui;

  @override
  State<_PlaettchenCell> createState() => _PlaettchenCellState();
}

class _PlaettchenCellState extends State<_PlaettchenCell>
    with _PlaettchenDragMixin<_PlaettchenCell> {
  bool _hovered = false;

  /// Local x of the last pointer-down on the body, in the cell's coordinate
  /// system. Used to pick which teacher's half-width column was touched so
  /// `buildDragSession()` anchors the session on the grabbed teacher (and
  /// the context menus target the right teacher's attributes).
  double? _pointerLocalDx;

  @override
  TimetableDataModel get dragModel => widget.model;

  @override
  _WallUiState get dragUi => widget.ui;

  @override
  String get dragLogLabel =>
      _isMultiSlot ? 'PlaettchenCell.run' : 'PlaettchenCell';

  bool get _isMultiSlot => widget.cellKeys.length > 1;

  CellKey get _firstKey => widget.cellKeys.first;

  List<int> get _slots => [for (final k in widget.cellKeys) k.slot];

  /// Stunden in the first (anchor) cell, in render order. The teacher row
  /// iterates this list (one Expanded body per teacher); the even-slot
  /// stunden are paired by teacherId for conflict aggregation.
  List<Stunde> _firstCellStunden() =>
      widget.model.cellAt(_firstKey).value.stunden;

  /// Every stunde across every cell key — drag partners, group-scope
  /// context menu, partner-pulse aggregation.
  List<Stunde> _allPartners() {
    final out = <Stunde>[];
    for (final k in widget.cellKeys) {
      out.addAll(widget.model.cellAt(k).value.stunden);
    }
    return out;
  }

  /// Dissolve the coupling of every covered slot. A single coupled cell has
  /// one group; a **coupled run** has one per slot — uncouple each. Shared by
  /// the hover affordance, the touch menu and the right-click menu so every
  /// entry point (mouse *and* touch) can uncouple a run.
  ///
  /// Captures one representative per covered slot, then dissolves every
  /// distinct group in **one atomic write** ([TimetableDataModel.uncoupleAll]):
  /// uncoupling slot 1 un-collapses the run and disposes this cell, so a
  /// two-step sequence is fragile — a single batch is robust and folds into one
  /// undo entry.
  Future<void> _uncoupleCoveredSlots() async {
    final reps = <Stunde>[
      for (final k in widget.cellKeys)
        if (widget.model.cellAt(k).value.stunden.firstOrNull
            case final s? when s.couplingGroupId != null)
          s,
    ];
    _wallLog.info(
      'PlaettchenCell.uncouple: ${reps.length} group(s)='
      '[${reps.map((s) => s.couplingGroupId).join(',')}]',
    );
    await widget.model.uncoupleAll(reps);
  }

  /// Drag feedback for a **coupled run**: one tall card per coupled class
  /// column (the lowest-slot member of each), positioned at its column offset
  /// so the whole couple shows in flight — mirrors the single-slot couple
  /// feedback ([_PlaettchenDragFeedback]) but with double-height cards.
  Widget _buildCoupledRunFeedback(
    DragSession session,
    double scale,
    bool isHighlighted,
  ) {
    final model = widget.model;
    final klasseOrder = model.klasseOrder.value;
    final anchorCol = klasseOrder.indexOf(session.stunde.klasseId);
    final slotCount = widget.cellKeys.length;

    // One representative (lowest-slot) stunde per klasse column.
    final byKlasse = <String, Stunde>{};
    for (final p in session.partners) {
      final cur = byKlasse[p.klasseId];
      if (cur == null || p.slot < cur.slot) byKlasse[p.klasseId] = p;
    }
    final entries = <({int offset, Stunde stunde})>[];
    for (final s in byKlasse.values) {
      final col = klasseOrder.indexOf(s.klasseId);
      final offset = (anchorCol >= 0 && col >= 0) ? col - anchorCol : 0;
      entries.add((offset: offset, stunde: s));
    }
    final minOffset = entries.map((e) => e.offset).reduce(min);
    final maxOffset = entries.map((e) => e.offset).reduce(max);
    final totalWidth = (maxOffset - minOffset + 1) * _cellWidth - 8;
    final totalHeight = _cellHeight * slotCount - 8;
    final anchorLeft = (-minOffset) * _cellWidth.toDouble();

    _DragFeedback cardFor(Stunde s) {
      final klasse = model.klasseFor(s.klasseId).value;
      final roomId = s.raumId ?? klasse?.klassenRaumId;
      return _DragFeedback(
        anchor: KlasseAnchor(s.klasseId),
        klasse: klasse,
        lehrer: model.lehrerFor(s.teacherId).value,
        fach: s.fachId != null ? model.fachFor(s.fachId!).value : null,
        raumName: roomId != null ? model.raumFor(roomId).value?.name : null,
        raumIsInherited: s.raumId == null && roomId != null,
        slotCount: slotCount,
        isHighlighted: isHighlighted,
      );
    }

    return Transform.translate(
      offset: Offset(
        -(anchorLeft + (_cellWidth - 8) / 2) * scale,
        -(_cellHeight * slotCount - 8) * scale / 2,
      ),
      child: Transform.scale(
        scale: scale,
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: totalWidth,
          height: totalHeight,
          child: Stack(
            children: [
              for (final e in entries)
                Positioned(
                  left: (e.offset - minOffset) * _cellWidth.toDouble(),
                  top: 0,
                  child: cardFor(e.stunde),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Every stunde across every cell key matching this teacher. Used for
  /// per-teacher conflict OR across slots and for `attributeTargets`.
  List<Stunde> _stundenForTeacher(String teacherId) {
    final out = <Stunde>[];
    for (final k in widget.cellKeys) {
      for (final s in widget.model.cellAt(k).value.stunden) {
        if (s.teacherId == teacherId) out.add(s);
      }
    }
    return out;
  }

  /// Hit-test the touched teacher by horizontal pointer position. Falls
  /// back to the first teacher when [localDx] is null or the cell shape
  /// can't be resolved (transient: render box not laid out yet).
  Stunde? _hitTestTeacher(double? localDx) {
    final stunden = _firstCellStunden();
    if (stunden.isEmpty) return null;
    final box = context.findRenderObject();
    final width = box is RenderBox ? box.size.width : 0.0;
    final n = stunden.length;
    if (n <= 1 || width <= 0 || localDx == null) return stunden.first;
    final idx = (localDx / (width / n)).floor().clamp(0, n - 1);
    return stunden[idx];
  }

  /// True when the cell holds ≥2 teachers and is acting as a "group" —
  /// i.e. drags / context menus apply atomically to every member. The
  /// multi-slot case is always group (the user picked up a coherent run);
  /// the single-slot case follows the legacy rule: multi-teacher cell,
  /// not coupled, Space-expand off.
  bool _isGroupScope() {
    if (_isMultiSlot) return true;
    final first = _firstCellStunden();
    if (first.isEmpty) return false;
    if (first.first.couplingGroupId != null) return false;
    if (widget.ui.expandEffective.value) return false;
    return first.length > 1;
  }

  /// True when "Zweite Lehrkraft" / "Gekoppelten Partner" apply: a
  /// single-teacher non-coupled cell — single-slot OR a double-height run (the
  /// add-teacher write fans across every covered slot; coupling a run creates a
  /// coupled run). Multi-teacher and already-coupled cells are excluded.
  bool get _canAddTeacher {
    final first = _firstCellStunden();
    return first.length == 1 && first.first.couplingGroupId == null;
  }

  /// Cell-level hover (any teacher's body or the gap between them).
  /// Drives affordance visibility at the cell corners.
  void _setCellHovered(bool h) {
    if (!mounted || _hovered == h) return;
    setState(() => _hovered = h);
  }

  /// Per-teacher hover. Publishes the cross-klasse partner-pulse signal
  /// (own stunde ids across every covered slot — N=1 for a single cell,
  /// N=cellKeys.length for a run), the coupling-group pulse signal, and
  /// the per-teacher elevation lift (`_hoveredTeacherIndex`) so multi-
  /// teacher cells stay precise: hovering teacher A only lifts A's body
  /// and only pulses A's cross-klasse conflict partners.
  void _setTeacherHovered({
    required int index,
    required Stunde stunde,
    required bool h,
  }) {
    if (!mounted) return;
    if (h) {
      if (_hoveredTeacherIndex != index) {
        setState(() => _hoveredTeacherIndex = index);
      }
    } else if (_hoveredTeacherIndex == index) {
      setState(() => _hoveredTeacherIndex = null);
    }
    // Coupling-group glow: publish while a coupled teacher is hovered.
    final groupId = stunde.couplingGroupId;
    if (groupId != null) {
      final notifier = widget.ui.hoveredCouplingGroupId;
      if (h) {
        notifier.value = groupId;
      } else if (notifier.value == groupId) {
        notifier.value = null;
      }
    }
    // Static-hover partner flash: publish only this teacher's ids
    // across every covered slot — keeps the partner-pulse tight to the
    // hovered teacher even in multi-teacher / multi-slot cells.
    final ids = <String>[
      for (final ts in _stundenForTeacher(stunde.teacherId))
        if (ts.id != null) ts.id!,
    ];
    final hoverIds = widget.ui.hoveredStundeIds;
    if (h) {
      hoverIds.value = ids.isEmpty ? null : ids;
    } else {
      final cur = hoverIds.value;
      if (cur != null && ids.isNotEmpty && _listEquals(cur, ids)) {
        hoverIds.value = null;
      }
    }
  }

  /// Index of the teacher currently under the pointer (within the first
  /// cell's stunden list). Drives per-teacher body elevation lift so a
  /// hover on a multi-teacher cell doesn't lift every body at once.
  int? _hoveredTeacherIndex;

  static bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _toggleSelection(String stundeId) {
    final current = widget.ui.selection.value;
    final next = {...current};
    final added = !next.remove(stundeId);
    if (added) next.add(stundeId);
    widget.ui.selection.value = Set.unmodifiable(next);
    _wallLog.info(
      'PlaettchenCell.toggleSelection: ${added ? '+' : '-'}'
      '${shortId(stundeId)} size=${next.length}',
    );
  }

  /// Toggle the planner lock on the whole cell (every partner across covered
  /// slots; the model fans out coupling members). Cell-atomic on purpose: the
  /// solver plans whole cells/couples, so a per-teacher lock would have no
  /// distinct meaning — "Fixieren wirkt immer auf die ganze Zelle".
  Future<void> _toggleFixed() async {
    final partners = _allPartners();
    if (partners.isEmpty) return;
    final anyFixed = partners.any((s) => s.fixed);
    _wallLog.info(
      'PlaettchenCell.toggleFixed: ${partners.length} ids='
      '[${partners.map((s) => shortId(s.id)).join(',')}] '
      '→ ${!anyFixed}',
    );
    await widget.model.setStundenFixed(partners, !anyFixed);
  }

  @override
  void onPointerDownEvent(PointerDownEvent event) {
    _pointerLocalDx = event.localPosition.dx;
    super.onPointerDownEvent(event);
  }

  @override
  DragSession? buildDragSession() {
    if (_isMultiSlot) {
      // Multi-slot: anchor on the hit-tested teacher's first-slot stunde
      // (representative for source cell / day / slot) and pick up every
      // stunde across every covered slot.
      final hit = _hitTestTeacher(_pointerLocalDx);
      final anchor = hit ?? _firstCellStunden().firstOrNull;
      if (anchor == null || anchor.id == null) return null;
      final partners = <Stunde>[..._allPartners()];
      // Coupled run: the two collapsed slots are each their own cross-class
      // coupling group, so also pick up every slot's cross-column coupling
      // partner(s). The whole couple then moves/replaces/swaps as one unit via
      // the full-coupled drop machinery (the session reads as `isCoupledRun`).
      if (anchor.couplingGroupId != null) {
        final model = widget.model;
        final seen = {for (final p in partners) p.id};
        for (final p in [...partners]) {
          final pid = p.id;
          if (pid == null || p.couplingGroupId == null) continue;
          for (final mid in model.couplingPartnersOf(pid)) {
            if (!seen.add(mid)) continue;
            final m = model.stundeById(mid);
            if (m != null) partners.add(m);
          }
        }
      }
      return DragSession(
        stunde: anchor,
        sourceAnchor: widget.anchor,
        copyMode: widget.ui.copyEffective.value,
        partners: List.unmodifiable(partners),
        sourceSlotCount: widget.cellKeys.length,
        // Matches the Draggable's `data: firstStunde` so drop gates accept
        // regardless of which teacher in the cell was grabbed.
        dragDataId: _firstCellStunden().first.id,
      );
    }
    // Single-slot path: coupling / multi-teacher cell / expand branches.
    final hit = _hitTestTeacher(_pointerLocalDx);
    final anchor = hit ?? _firstCellStunden().firstOrNull;
    if (anchor == null) return null;
    final id = anchor.id;
    if (id == null) return null;
    final model = widget.model;
    final expand = widget.ui.expandEffective.value;
    final partners = <Stunde>[anchor];
    var splitCoupled = false;
    // Coupling-group and multi-teacher group capture are klasse-mode
    // concepts; on Lehrer / Raum columns every drag is solo under the
    // §Drag uniform rule.
    if (widget.anchor is KlasseAnchor) {
      if (anchor.couplingGroupId != null) {
        if (expand) {
          // Split gesture ("Paare öffnen" / Space): drag only this member.
          // It may move to another klasse at the same slot; its partners stay
          // put. Same "pick the individual piece" intent as expanding a
          // collapsed pair or splitting a multi-teacher cell.
          splitCoupled = true;
        } else {
          for (final pid in model.couplingPartnersOf(id)) {
            if (pid == id) continue;
            final p = model.stundeById(pid);
            if (p != null) partners.add(p);
          }
        }
      } else if (!expand) {
        // Multi-teacher cell: pick up every other stunde in this cell so
        // the group moves as one. Expand flips this to single-stunde.
        final cell = model.cellAt(_firstKey).value;
        for (final s in cell.stunden) {
          if (s.id != id) partners.add(s);
        }
      }
    }
    return DragSession(
      stunde: anchor,
      sourceAnchor: widget.anchor,
      copyMode: widget.ui.copyEffective.value,
      partners: List.unmodifiable(partners),
      splitCoupled: splitCoupled,
      // Matches the Draggable's `data: firstStunde` so drop gates accept
      // regardless of which teacher in the cell was grabbed.
      dragDataId: _firstCellStunden().first.id,
    );
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;

    // Merge cell-wide listenables. The first-cell notifier drives the
    // teacher row composition; for the multi-slot case we also listen to
    // every other cell so even-slot conflict OR-ing stays live.
    final cellListenables = <Listenable>[
      for (final k in widget.cellKeys) model.cellAt(k),
    ];

    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.ui.filter,
        widget.ui.dragSession,
        ...cellListenables,
      ]),
      builder: (context, _) {
        final firstStunden = _firstCellStunden();
        if (firstStunden.isEmpty) return const SizedBox.shrink();
        final filterState = widget.ui.filter.value;
        final session = widget.ui.dragSession.value;
        final isDragActive = session != null;
        // Highlight is a persisted per-doc flag; the cell already rebuilds on
        // its cell notifier when the doc changes.
        final isHighlighted = firstStunden.any((s) => s.highlighted);
        // Planner lock. Locks are group-atomic (toggle fans across partners +
        // coupling members) and part of the collapse signature, so the first
        // cell is representative for a run; `any` covers a defensive
        // partially-flagged multi-teacher cell (the solver pins any-fixed
        // units whole).
        final isFixed = firstStunden.any((s) => s.fixed);

        // Coupling badge / uncouple affordance apply to any single-teacher
        // coupled cell — single-slot *or* a coupled run (two collapsed slots
        // each their own cross-class group). A multi-teacher cell is never
        // coupled (coupling ⟂ multi-teacher), so the length-1 guard is enough.
        final couplingGroupId = firstStunden.length == 1
            ? firstStunden.first.couplingGroupId
            : null;
        final isCoupled = couplingGroupId != null;

        // "Zweite Lehrkraft" / "Gekoppelten Partner" apply to any single-teacher
        // non-coupled cell — single-slot *or* a double-height run (a Doppelstunde
        // can gain a second teacher in both slots, or be coupled to a partner
        // class in both slots → a coupled run). Multi-teacher (length > 1) and
        // already-coupled cells are excluded (coupling ⟂ multi-teacher).
        final canAddTeacher = firstStunden.length == 1 && !isCoupled;

        // Multi-slot drop targeting flags. Recomputed here so the drop-
        // stripe overlay (rendered later in the Stack) and the per-teacher
        // conflict flags both see the same drag-state read.
        final isSourceTarget = session != null &&
            widget.cellKeys.any((k) => isSourceCell(session, k));
        // Multi-slot source (collapsed pair, future longer run) dragged
        // onto this multi-slot block as a non-source target → show
        // ersetzen / tauschen / als-2. stripes spanning every slot.
        final isMultiSlotSourceOccupiedTarget = _isMultiSlot &&
            session != null &&
            session.isMultiSlotSource &&
            !isSourceTarget;
        // Solo non-coupled non-group source dragged onto this multi-slot
        // block → show ersetzen / als-2. stripes spanning every slot.
        final isSoloDropOnMultiSlot = _isMultiSlot &&
            session != null &&
            !session.isMultiSlotSource &&
            !session.isCoupled &&
            !session.isGroup &&
            !isSourceTarget;
        // Full coupled source (single-slot couple OR coupled run) whose dragged
        // member would land on THIS run's odd slot and at least one destination
        // is occupied → render the coupled replace/swap stripes spanning the run
        // (the bare `_PlaettchenCell` for a run has no surrounding `_OccupiedCell`
        // to host them). The action fans out across every partner destination.
        final settings = model.projectSettings.value;
        final coupledRunNumSlots = settings?.slotsPerDay ?? 0;
        final coupledRunNumDays = (settings?.includeSaturday ?? false) ? 6 : 5;
        final coupledMode = (_isMultiSlot &&
                session != null &&
                session.isFullCoupled &&
                !isSourceTarget)
            ? coupledDropModeAt(
                model,
                session,
                _firstKey,
                numDays: coupledRunNumDays,
                numSlots: coupledRunNumSlots,
              )
            : null;
        final isCoupledDropOnMultiSlot =
            coupledMode == CoupledDropMode.replaceSwap;
        // Blocked-drop feedback: a coupled run can't accept a non-coupled
        // source (its slots hold cross-class couples → foreign-coupled block)
        // nor a coupled source whose landing is invalid. Grey the body so the
        // user sees "not here" instead of a silent dead drop — mirrors the
        // single-cell `foreignCoupledBlocked` / `coupledInvalid` greying.
        final runIsCoupled =
            _isMultiSlot && firstStunden.first.couplingGroupId != null;
        final dropBlocked = runIsCoupled &&
            session != null &&
            !isSourceTarget &&
            (session.isFullCoupled
                ? coupledMode == CoupledDropMode.invalid
                : true);

        // Drag-time conflict prediction (multi-slot only). The settled
        // per-teacher flags reflect current DB state; a drop that would
        // *create* a conflict (e.g. dropping a teacher into a slot
        // already booked elsewhere by that teacher in a different
        // klasse) only materialises after the optimistic write. OR'ing
        // the prediction into the per-teacher flags surfaces the
        // conflict immediately during the drag. Aggregated across slots
        // because the multi-slot block renders one shared body row;
        // per-slot prediction would require splitting the body, which
        // is a bigger restructure than the one-block semantics justify.
        final dragPrediction = (_isMultiSlot && isDragActive && !isSourceTarget)
            ? cellConflictUnderOps(
                model: model,
                session: session,
                target: _firstKey,
                availableOps: availableDropOpsAt(
                  model: model,
                  session: session,
                  target: _firstKey,
                  state: model.cellAt(_firstKey).value,
                ),
              )
            : (teacher: false, room: false);

        // Run-level conflict border. While a drag is active, collapse the
        // per-teacher borders of a multi-slot run into a single run-wide
        // border (mirroring the single-slot `_OccupiedCell` merge) so a
        // multi-teacher run reads as ONE bordered cell, not one red border per
        // contained Plättchen. ORs the run's settled conflicts with the drag
        // prediction; the per-teacher red name/room badges are kept.
        //
        // No extra subscriptions: the cell-level teacher conflict comes from
        // `CellState.hasConflict` (already reactive via the `cellListenables`
        // merged above), and the per-stunde room flag is read by value — only
        // consumed while `mergeRunBorder` (during a drag), and conflicts don't
        // change mid-drag, so a plain read avoids per-cell listener churn on
        // large-wall drag starts.
        final mergeRunBorder = _isMultiSlot && isDragActive;
        var runSettledTeacher = false;
        var runSettledRoom = false;
        if (mergeRunBorder) {
          for (final k in widget.cellKeys) {
            final cell = model.cellAt(k).value;
            if (cell.hasConflict) runSettledTeacher = true;
            for (final s in cell.stunden) {
              final id = s.id;
              if (id != null && model.stundeHasRoomConflict(id).value) {
                runSettledRoom = true;
              }
            }
          }
        }
        final runBorderTeacher =
            mergeRunBorder && (dragPrediction.teacher || runSettledTeacher);
        final runBorderRoom =
            mergeRunBorder && (dragPrediction.room || runSettledRoom);
        // Per-teacher borders are suppressed when either the surrounding
        // `_OccupiedCell` merges them (single-slot) or this run merges them
        // (multi-slot). Badges stay either way.
        final suppressBodies =
            widget.suppressBodyConflictBorder || mergeRunBorder;

        // Teacher row — one body per teacher in the first cell. Each
        // body carries its own per-teacher hover index (passed via
        // `teacherIndex`) so the inner MouseRegion can publish the right
        // teacher's ids for partner-pulse + lift only that body.
        final plaettchenRow = Row(
          children: [
            for (var i = 0; i < firstStunden.length; i++)
              Expanded(
                child: _buildTeacherBody(
                  s: firstStunden[i],
                  teacherIndex: i,
                  filterState: filterState,
                  isHighlighted: isHighlighted,
                  isDragActive: isDragActive,
                  // Multi-slot drop-target prediction lights the conflict
                  // border (+ kind icons) so the lightup is visible on
                  // double-height cells; the body's name/room badges stay
                  // persistent-only via `teacherNameConflict` / `raumHasConflict`
                  // so a non-conflicting occupant's name isn't falsely badged
                  // (#20).
                  extraTeacherConflict: dragPrediction.teacher,
                  extraRoomConflict: dragPrediction.room,
                  suppressBorder: suppressBodies,
                ),
              ),
          ],
        );

        // Drag feedback: anchor-aware miniature. For single-slot single-
        // teacher we still reuse `_PlaettchenDragFeedback` which handles
        // the coupling-group cards + same-cell multi-teacher row. For
        // multi-slot we emit a tall `_DragFeedback` (proxy of the first
        // teacher's stunde) — matches the prior collapsed-pair feedback.
        final firstStunde = firstStunden.first;
        final firstLehrer = model.lehrerFor(firstStunde.teacherId).value;
        final firstFach = firstStunde.fachId == null
            ? null
            : model.fachFor(firstStunde.fachId!).value;
        final firstKlasse = model.klasseFor(firstStunde.klasseId).value;
        final firstRoomId =
            firstStunde.raumId ?? firstKlasse?.klassenRaumId;
        final firstRaumName = firstRoomId != null
            ? model.raumFor(firstRoomId).value?.name
            : null;
        final firstRaumIsInherited =
            firstStunde.raumId == null && firstRoomId != null;

        Widget feedback;
        if (_isMultiSlot) {
          feedback = ValueListenableBuilder<DragSession?>(
            valueListenable: widget.ui.dragSession,
            builder: (context, dragSession, _) {
              // Coupled run → one tall card per coupled class column (positioned
              // at its column offset) so the whole couple shows in flight, like
              // the single-slot couple. Plain run → one tall single card.
              if (dragSession != null && dragSession.isCoupledRun) {
                return ValueListenableBuilder<double>(
                  valueListenable: widget.ui.wallScale,
                  builder: (_, s, _) =>
                      _buildCoupledRunFeedback(dragSession, s, isHighlighted),
                );
              }
              return ValueListenableBuilder<HoveredDropTarget?>(
                valueListenable: widget.ui.hoveredDropTarget,
                builder: (_, hovered, _) {
                  final effAnchor = hovered?.anchor ?? widget.anchor;
                  return ValueListenableBuilder<double>(
                    valueListenable: widget.ui.wallScale,
                    builder: (_, s, _) => Transform.translate(
                      offset: Offset(
                        -(_cellWidth - 8) * s / 2,
                        -(_cellHeight * widget.cellKeys.length - 8) * s / 2,
                      ),
                      child: Transform.scale(
                        scale: s,
                        alignment: Alignment.topLeft,
                        child: _DragFeedback(
                          anchor: effAnchor,
                          klasse: firstKlasse,
                          lehrer: firstLehrer,
                          fach: firstFach,
                          raumName: firstRaumName,
                          raumIsInherited: firstRaumIsInherited,
                          slotCount: widget.cellKeys.length,
                          isHighlighted: isHighlighted,
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          );
        } else {
          // Drive the feedback from the LIVE session so it always shows
          // exactly what is being dragged — the hit-tested anchor plus its
          // real partners (coupling members at their class columns /
          // multi-teacher cell-mates side-by-side / the single split member).
          // Building from the build-time `firstStunde` was wrong whenever a
          // non-first teacher was grabbed (e.g. the coupled teacher in a
          // multi-teacher cell): the marker then showed the cell's first
          // teacher / its cell-mates instead of the dragged couple.
          feedback = ValueListenableBuilder<DragSession?>(
            valueListenable: widget.ui.dragSession,
            builder: (context, dragSession, _) {
              final klasseOrder = widget.model.klasseOrder.value;
              final List<_FeedbackItem> items;
              if (dragSession == null) {
                items = [_itemFor(firstStunde, model)];
              } else {
                final anchorCol =
                    klasseOrder.indexOf(dragSession.stunde.klasseId);
                final built = <_FeedbackItem>[];
                for (final p in dragSession.partners) {
                  final col = klasseOrder.indexOf(p.klasseId);
                  final colOffset =
                      (anchorCol >= 0 && col >= 0) ? col - anchorCol : 0;
                  built.add(_itemFor(p, model, colOffset: colOffset));
                }
                items = built;
              }
              return _PlaettchenDragFeedback(
                items: items,
                ui: widget.ui,
                sourceAnchor: widget.anchor,
                isHighlighted: isHighlighted,
              );
            },
          );
        }

        // No drag-axis lock. A normal coupled drag moves the pair vertically
        // (slot change), but a "Paare öffnen" split drag moves one member
        // horizontally to another klasse at the same slot — a single fixed
        // axis can't serve both, and it can't react to the Space toggle
        // without a wall-wide rebuild. The drop-validation greying (invalid
        // targets fade to 0.35; valid ones show the drop marker) is the guide.
        const Axis? axis = null;

        // Body Stack — root widget shape stays the same across every
        // drag/hover state per the tree-shape-stability invariant. All
        // overlays are always-present (animated opacity inside).
        final stack = Stack(
          clipBehavior: Clip.none,
          children: [
            // Pointer-down arms the drag-preview session (mouse) and
            // records local dx for the teacher hit-test.
            Listener(
              onPointerDown: onPointerDownEvent,
              onPointerUp: onPointerEndedWithoutDragEvent,
              onPointerCancel: onPointerEndedWithoutDragEvent,
              // Multi-slot runs draw their own single run-wide conflict border
              // (+ kind icons) here, since they aren't wrapped by an
              // `_OccupiedCell`. Single cells leave this to the surrounding
              // `_OccupiedCell._buildContent`. `_isMultiSlot` is constant for a
              // given cell instance, so this branch never toggles frame-to-
              // frame (Draggable depth stays stable).
              // Always-present Opacity (tree-stable) — greys to 0.35 when this
              // coupled run can't accept the active drag, the "not here" signal
              // single cells already give via `foreignCoupledBlocked`.
              child: Opacity(
                opacity: dropBlocked ? 0.35 : 1.0,
                child: _isMultiSlot
                    ? _CollisionVisual(
                        borderRadius: BorderRadius.circular(6),
                        // Border = drag prediction OR settled (merge per-teacher
                        // borders into one); kind icons = drag prediction ONLY
                        // ("dropping here would conflict"), never the settled
                        // state.
                        teacherConflict: runBorderTeacher,
                        roomConflict: runBorderRoom,
                        showKindIcons: true,
                        iconTeacherConflict: dragPrediction.teacher,
                        iconRoomConflict: dragPrediction.room,
                        child: plaettchenRow,
                      )
                    : plaettchenRow,
              ),
            ),
            // Slot-number badge top-right; hidden while hovered without a
            // drag so the hover affordances at top-left have room.
            if (!_hovered || isDragActive)
              Positioned(
                right: 3,
                top: 3,
                child: _SlotBadge(slots: _slots),
              ),
            // Planner-lock badge top-left (mirrors the slot badge: hidden
            // while hovered without a drag — the delete affordance needs the
            // corner). Only rendered while the Planer sidebar is open or the
            // Fixieren tool is active; the lock itself works either way.
            if (isFixed && (!_hovered || isDragActive))
              Positioned(
                left: 3,
                top: 3,
                child: ValueListenableBuilder<bool>(
                  valueListenable: widget.ui.lockIconsVisible,
                  builder: (context, visible, _) =>
                      visible ? const _FixedBadge() : const SizedBox.shrink(),
                ),
              ),
            // Canonical hover affordances: delete top-left; star + add
            // bottom-right; uncouple bottom-left. In split mode ("Paare
            // öffnen" / Space) on a multi-teacher cell the affordances go
            // per-Plättchen (each teacher column gets its own delete + star
            // scoped to that teacher), mirroring the per-Plättchen scope that
            // split mode already gives drags and the context menu — so the
            // planner can remove/star a single Plättchen, not the whole slot.
            // The VLB makes the choice react to the Space toggle even on cells
            // whose parent doesn't rebuild on expand (last unpaired slot).
            if (_hovered && !isDragActive)
              Positioned.fill(
                child: ValueListenableBuilder<bool>(
                  valueListenable: widget.ui.expandEffective,
                  builder: (context, expand, _) {
                    final perTeacher = !_isMultiSlot &&
                        !isCoupled &&
                        firstStunden.length > 1 &&
                        expand;
                    if (perTeacher) {
                      return Row(
                        children:
                            _buildPerTeacherAffordances(context, firstStunden),
                      );
                    }
                    return Stack(
                      clipBehavior: Clip.none,
                      children: _buildAffordances(
                        context,
                        isHighlighted: isHighlighted,
                        isCoupled: isCoupled,
                        canAddTeacher: canAddTeacher,
                      ),
                    );
                  },
                ),
              ),
            // Coupling badge bottom-left (single-teacher coupled cell — single
            // slot or coupled run). Hidden while hovered so the uncouple
            // affordance has room.
            if (couplingGroupId != null && (!_hovered || isDragActive))
              Positioned(
                left: 2,
                bottom: 2,
                child: _CouplingBadge(
                  groupId: couplingGroupId,
                  model: widget.model,
                  columnAnchor: widget.anchor,
                  // Name the coupled partner class on the merged double-height
                  // run so the pairing is readable at a glance.
                  showPartnerKlasse: _isMultiSlot,
                ),
              ),
            // Coupled replace/swap stripes when a full coupled source lands on
            // this run (spans the run via Positioned.fill). The action fans out
            // across every partner destination via coupledReplace / coupledSwap.
            if (isCoupledDropOnMultiSlot && session != null)
              Positioned.fill(
                child: _CoupledDropStripes(
                  model: model,
                  cellKey: _firstKey,
                  session: session,
                  ui: widget.ui,
                ),
              ),
            // Multi-slot drop stripes (ersetzen / tauschen / als-2.) when
            // another stunde is dragged ONTO this run as a non-source
            // target. `_CollapsedDropStripes` picks the right handlers
            // based on session kind; the target IS a multi-slot block
            // here, so als-2. is enabled. The stripe builder self-gates
            // its icon strip on hover so other runs stay quiet while
            // the cursor moves around the wall.
            if (_isMultiSlot &&
                session != null &&
                (isMultiSlotSourceOccupiedTarget || isSoloDropOnMultiSlot))
              Positioned.fill(
                child: _CollapsedDropStripes(
                  model: model,
                  run: CellRun(
                    klasseId: _firstKey.klasseId,
                    day: _firstKey.day,
                    slots: _slots,
                  ),
                  session: session,
                  isCollapsedTarget: true,
                  ui: widget.ui,
                ),
              ),
            // Kind-icons for the multi-slot run are drawn by the run-wide
            // `_CollisionVisual` wrapping `plaettchenRow` above (it ORs the
            // settled conflicts with the drag prediction), so no separate
            // overlay is needed here.
          ],
        );

        final gesture = GestureDetector(
          onTapUp: (details) {
            // localPosition.dx is the cell's coordinate space too
            // because GestureDetector is the outermost wrapper.
            _pointerLocalDx = details.localPosition.dx;
            if (widget.ui.shiftEffective.value) {
              final hit = _hitTestTeacher(details.localPosition.dx);
              final id = hit?.id;
              if (id != null) _toggleSelection(id);
            } else if (widget.ui.lockMode.value) {
              // Fixieren tool: toggle the planner lock. Deliberately for
              // every pointer kind — a plain mouse click on a Plättchen is
              // otherwise unused, so the tool behaves identically for mouse
              // and touch (§⚑1).
              _toggleFixed();
            } else if (details.kind == PointerDeviceKind.touch) {
              // Touch has no hover, so the partner flash is otherwise
              // unreachable. Conflict mode swaps the touch tap from
              // open-menu to flash. Mouse is intentionally excluded — a
              // click means the cursor is already hovering, which already
              // flashes, so reacting to it would be redundant.
              if (widget.ui.conflictMode.value) {
                _flashConflictPartners(details);
              } else {
                _showTouchMenu(context, details);
              }
            }
          },
          onSecondaryTapDown: (details) {
            _pointerLocalDx = details.localPosition.dx;
            _showRightClickMenu(context, details);
          },
          child: ResponsiveDraggable<Stunde>(
            // Drag-time data: representative anchor. The session built
            // in `buildDragSession()` carries the real source + partner
            // set; this `data` is just what `DragTarget<Stunde>.accept`
            // pattern-matches on.
            data: firstStunde,
            axis: axis,
            dragAnchorStrategy: pointerDragAnchorStrategy,
            onDragStarted: onDragStartedEvent,
            onDragUpdate: onDragUpdateEvent,
            onDragEnd: onDragEndEvent,
            feedback: feedback,
            childWhenDragging: Opacity(opacity: 0.3, child: plaettchenRow),
            child: MouseRegion(
              onEnter: (_) => _setCellHovered(true),
              onExit: (_) => _setCellHovered(false),
              child: stack,
            ),
          ),
        );

        if (!_isMultiSlot) {
          // Single-slot: caller (`_OccupiedCell._buildContent`) owns the
          // surrounding RepaintBoundary, BlinkOverlay, size, padding, and
          // outer `_CollisionVisual` — we just return the gesture/Stack.
          return gesture;
        }

        // Multi-slot: we own the day-divider, size, padding, blink and
        // repaint boundary (the run isn't wrapped in `_CellView`, so
        // these come from inside the widget).
        final dividerColor = Theme.of(context).dividerColor;
        final topDividerWidth = widget.isFirstOfDay
            ? _dayDividerWidth
            : _slotDividerWidth;
        return RepaintBoundary(
          // Multi-slot runs aren't wrapped in `_CellView`, so key the run's
          // anchor (first/odd) cell here. `ValueKey(CellKey(k,d,oddSlot))`
          // thus resolves to either the single odd cell (when expanded) or
          // the collapsed run (when collapsed) — consistent for tests.
          key: ValueKey(_firstKey),
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: dividerColor,
                  width: topDividerWidth,
                ),
              ),
            ),
            child: _BlinkOverlay(
              model: model,
              matches: (k) => widget.cellKeys.contains(k),
              child: SizedBox(
                width: _cellWidth,
                // Run height: N cell heights so the column stays
                // bottom-aligned with non-collapsed columns regardless
                // of how many pairs are collapsed.
                height: widget.cellKeys.length * _cellHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: _cellHorizontalPadding,
                  ),
                  child: gesture,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// One teacher's body inside the Row. Reactive: subscribes to its lehrer,
  /// fach, klasse, effective-room and per-slot conflict notifiers. For
  /// multi-slot runs the conflict flag is OR'd across this teacher's
  /// stunden at every covered slot (so a conflict that only exists at the
  /// even slot of a 2-slot run still lights up the body).
  Widget _buildTeacherBody({
    required Stunde s,
    required int teacherIndex,
    required FilterState filterState,
    required bool isHighlighted,
    required bool isDragActive,
    bool extraTeacherConflict = false,
    bool extraRoomConflict = false,
    bool suppressBorder = false,
  }) {
    final model = widget.model;
    final stundeId = s.id;
    final teacherStunden = _stundenForTeacher(s.teacherId);

    // Per-teacher × per-slot conflict listenables. Collected as a flat
    // list and merged into one ListenableBuilder so the OR re-evaluates
    // when any covered slot flips.
    final teacherConflictListenables = <ValueListenable<bool>>[
      for (final ts in teacherStunden)
        if (ts.id != null)
          model.stundeHasTeacherConflict(ts.id!)
        else
          _nullConflict,
    ];
    final roomConflictListenables = <ValueListenable<bool>>[
      for (final ts in teacherStunden)
        if (ts.id != null)
          model.stundeHasRoomConflict(ts.id!)
        else
          _nullConflict,
    ];

    final lehrerListenable = model.lehrerFor(s.teacherId);
    final fachListenable = s.fachId == null
        ? _nullFach
        : model.fachFor(s.fachId!);
    final klasseListenable = model.klasseFor(s.klasseId);

    return ListenableBuilder(
      listenable: Listenable.merge([
        lehrerListenable,
        fachListenable,
        klasseListenable,
        ...teacherConflictListenables,
        ...roomConflictListenables,
      ]),
      builder: (context, _) {
        final lehrer = lehrerListenable.value;
        final fach = fachListenable.value;
        final klasse = klasseListenable.value;
        // Persistent (real-DB) conflict — drives the name/room badges.
        final persistentTeacher =
            teacherConflictListenables.any((l) => l.value);
        final persistentRoom = roomConflictListenables.any((l) => l.value);
        // Border lights for the persistent conflict OR a drag-time drop-target
        // prediction (multi-slot drop target). The badges stay persistent-only
        // so we don't red-badge a settled occupant that isn't the conflicting
        // party (#20) while still showing the drop-target lightup (border +
        // kind icons).
        final teacherConflict = extraTeacherConflict || persistentTeacher;
        final roomConflict = extraRoomConflict || persistentRoom;
        // Border suppression: when the cell already carries one cell-level
        // drag-conflict border, drop the per-teacher borders so the cell reads
        // as a single bordered unit (not one border per Plättchen). The red
        // name/room badges below are driven by `teacherNameConflict` /
        // `raumHasConflict` and stay, so the user still sees which teacher/room
        // collides.
        final borderTeacherConflict = suppressBorder ? false : teacherConflict;
        final borderRoomConflict = suppressBorder ? false : roomConflict;
        final effectiveRaumId = s.raumId ?? klasse?.klassenRaumId;
        final raumIsInherited =
            s.raumId == null && effectiveRaumId != null;
        final filterMatch = evaluateFilter(
          filter: filterState,
          teacherId: s.teacherId,
          effectiveRoomId: effectiveRaumId,
        );
        return ValueListenableBuilder<Raum?>(
          valueListenable: effectiveRaumId != null
              ? model.raumFor(effectiveRaumId)
              : _nullRaum,
          builder: (context, raum, _) {
            final raumName = raum?.name;
            final body = _PlaettchenBody(
              anchor: widget.anchor,
              klasse: klasse,
              lehrer: lehrer,
              fach: fach,
              teacherConflict: borderTeacherConflict,
              roomConflict: borderRoomConflict,
              teacherNameConflict: persistentTeacher,
              raumName: raumName,
              raumIsInherited: raumIsInherited,
              raumHasConflict: persistentRoom,
              // Per-teacher elevation: only the body actually under the
              // pointer lifts, so multi-teacher cells stay precise.
              isHovered:
                  _hoveredTeacherIndex == teacherIndex && !isDragActive,
              isHighlighted: isHighlighted,
              compact: _isMultiSlot,
            );
            // Per-teacher overlays: filter highlight ring, partner-pulse
            // glow, attribute badges. Selection outline lives here too
            // so each teacher in a multi-teacher cell has its own
            // selection marker.
            final isSelected = stundeId != null &&
                widget.ui.selection.value.contains(stundeId);
            final stacked = Stack(
              clipBehavior: Clip.none,
              children: [
                body,
                if (filterMatch.highlightColor != null)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: _FilterHighlightOutline(
                        color: filterMatch.highlightColor!,
                      ),
                    ),
                  ),
                if (isSelected)
                  Positioned.fill(
                    child: IgnorePointer(child: _SelectionOutline()),
                  ),
                // Unified partner-pulse: coupling partners glow in this
                // Plättchen's own colour, conflict partners in the shared
                // warning amber — so a coupling partnership reads
                // differently from a double-booking. Always in the tree
                // (active toggles appearance) so the Draggable depth stays
                // stable.
                Positioned.fill(
                  child: ListenableBuilder(
                    listenable: Listenable.merge([
                      widget.ui.hoveredStundeIds,
                      widget.ui.hoveredCouplingGroupId,
                      widget.ui.hoveredDropTarget,
                      widget.ui.dragSession,
                    ]),
                    builder: (context, _) {
                      var kind = PartnerPulseKind.none;
                      for (final c in teacherStunden) {
                        final k = partnerPulseKind(
                          candidate: c,
                          model: model,
                          staticHoverIds:
                              widget.ui.hoveredStundeIds.value,
                          hoveredCouplingGroupId:
                              widget.ui.hoveredCouplingGroupId.value,
                          dragSession: widget.ui.dragSession.value,
                          dragHovered:
                              widget.ui.hoveredDropTarget.value,
                        );
                        // Coupling wins over conflict (a slot is never
                        // both); stop early once found.
                        if (k == PartnerPulseKind.coupling) {
                          kind = k;
                          break;
                        }
                        if (k == PartnerPulseKind.conflict) kind = k;
                      }
                      final pulseColor =
                          kind == PartnerPulseKind.coupling
                              ? plaettchenBackgroundColor(
                                  anchor: widget.anchor,
                                  lehrer: lehrer,
                                  klasse: klasse,
                                  context: context,
                                )
                              : kPartnerPulseColor;
                      return _PartnerPulseGlow(
                        color: pulseColor,
                        active: kind != PartnerPulseKind.none,
                        borderRadius: BorderRadius.circular(6),
                      );
                    },
                  ),
                ),
                if (s.attributeIds.isNotEmpty)
                  Positioned(
                    left: 3,
                    bottom: 3,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: widget.ui.attributesVisible,
                      builder: (context, show, _) {
                        if (!show) return const SizedBox.shrink();
                        return IgnorePointer(
                          child: _AttributeBadgeStack(
                            attributeIds: s.attributeIds,
                            model: widget.model,
                            compact: _isMultiSlot,
                          ),
                        );
                      },
                    ),
                  ),
              ],
            );
            // Per-teacher MouseRegion: publishes hoveredStundeIds +
            // hoveredCouplingGroupId scoped to *this* teacher's stunden,
            // and toggles _hoveredTeacherIndex so only this body lifts.
            // Always in the tree (event-only); no impact on Draggable
            // depth above.
            return MouseRegion(
              // Stable per-teacher key so widget tests can target an
              // individual teacher's body inside a multi-teacher cell
              // (`find.byKey(ValueKey('plaettchen:<stundeId>'))`).
              key: stundeId != null
                  ? ValueKey('plaettchen:$stundeId')
                  : null,
              onEnter: (_) => _setTeacherHovered(
                index: teacherIndex,
                stunde: s,
                h: true,
              ),
              onExit: (_) => _setTeacherHovered(
                index: teacherIndex,
                stunde: s,
                h: false,
              ),
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 140),
                opacity: filterMatch.dimmed ? 0.32 : 1.0,
                child: stacked,
              ),
            );
          },
        );
      },
    );
  }

  /// Canonical affordance layout (shared by single + multi-slot):
  ///   top-left:     delete (close icon)
  ///   top-right:    (slot badge; rendered separately above when not hovered)
  ///   bottom-right: star + addTeacher (star at right=22 when add present)
  ///   bottom-left:  uncouple (when coupled)
  /// Attribute badges sit at bottom-left of *each teacher body* (rendered in
  /// `_buildTeacherBody`), which is fine because they only show one corner
  /// per teacher column.
  List<Widget> _buildAffordances(
    BuildContext context, {
    required bool isHighlighted,
    required bool isCoupled,
    required bool canAddTeacher,
  }) {
    final hasAddTeacher = canAddTeacher;
    return [
      // top-left: delete-all
      Positioned(
        left: 2,
        top: 2,
        child: _HoverIconButton(
          icon: Icons.close,
          tooltip: _isMultiSlot
              ? 'Beide Stunden löschen'
              : (_firstCellStunden().length > 1 ? 'Alle löschen' : 'Löschen'),
          onPressed: () async {
            final partners = _allPartners();
            _wallLog.info(
              'PlaettchenCell.delete: ${partners.length} ids='
              '[${partners.map((s) => shortId(s.id)).join(',')}]',
            );
            // Coupling-aware: deleting a coupled member removes its
            // cross-class partner(s) too, so no orphaned 1-member group.
            await widget.model.deleteStundenWithCouplingGroups(partners);
          },
        ),
      ),
      // bottom-right: star (highlight)
      Positioned(
        right: hasAddTeacher ? 22 : 2,
        bottom: 2,
        child: _HoverIconButton(
          icon: isHighlighted ? Icons.star : Icons.star_border,
          tooltip: isHighlighted ? 'Hervorhebung aufheben' : 'Hervorheben',
          onPressed: () async {
            await widget.model.setStundenHighlighted(
              _allPartners(),
              !isHighlighted,
            );
          },
        ),
      ),
      // bottom-right (further out): addTeacher
      if (hasAddTeacher)
        Positioned(
          right: 2,
          bottom: 2,
          child: _HoverIconButton(
            icon: Icons.add,
            tooltip: 'Zweite Lehrkraft',
            onPressed: () => _addSecondTeacher(context),
          ),
        ),
      // bottom-left: uncouple
      if (isCoupled)
        Positioned(
          left: 2,
          bottom: 2,
          child: _HoverIconButton(
            icon: Icons.link_off,
            tooltip: 'Entkoppeln',
            onPressed: _uncoupleCoveredSlots,
          ),
        ),
    ];
  }

  /// Per-Plättchen hover affordances for a multi-teacher cell in split mode.
  /// Returns one `Expanded` slice per teacher so the buttons line up 1:1 with
  /// `plaettchenRow` (no pixel math); only the hovered teacher's column shows
  /// its delete + star, each scoped to that teacher's stunden alone. Delete is
  /// coupling-aware for symmetry with the cell-level affordance, though a
  /// multi-teacher cell can't itself be coupled.
  List<Widget> _buildPerTeacherAffordances(
    BuildContext context,
    List<Stunde> firstStunden,
  ) {
    return [
      for (var i = 0; i < firstStunden.length; i++)
        Expanded(
          child: _hoveredTeacherIndex == i
              ? Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: 2,
                      top: 2,
                      child: _HoverIconButton(
                        icon: Icons.close,
                        tooltip: 'Löschen',
                        onPressed: () async {
                          final targets =
                              _stundenForTeacher(firstStunden[i].teacherId);
                          _wallLog.info(
                            'PlaettchenCell.deletePlaettchen: '
                            '${targets.length} ids='
                            '[${targets.map((s) => shortId(s.id)).join(',')}]',
                          );
                          await widget.model
                              .deleteStundenWithCouplingGroups(targets);
                        },
                      ),
                    ),
                    Positioned(
                      right: 2,
                      bottom: 2,
                      child: _HoverIconButton(
                        icon: firstStunden[i].highlighted
                            ? Icons.star
                            : Icons.star_border,
                        tooltip: firstStunden[i].highlighted
                            ? 'Hervorhebung aufheben'
                            : 'Hervorheben',
                        onPressed: () async {
                          await widget.model.setStundenHighlighted(
                            _stundenForTeacher(firstStunden[i].teacherId),
                            !firstStunden[i].highlighted,
                          );
                        },
                      ),
                    ),
                  ],
                )
              : const SizedBox.shrink(),
        ),
    ];
  }

  /// "Zweite Lehrkraft" pick. Adds the chosen teacher at every covered
  /// slot — for a single cell, just this slot; for a (future) multi-slot
  /// addTeacher path, every slot in the run. Today the affordance is
  /// only enabled on solo singles, so the loop body fires once.
  Future<void> _addSecondTeacher(BuildContext context) async {
    final first = _firstCellStunden().firstOrNull;
    if (first == null) return;
    final pick = await showTeacherPicker(
      context: context,
      model: widget.model,
      day: first.day,
      slot: first.slot,
    );
    if (pick == null) return;
    _wallLog.info(
      'PlaettchenCell.addSecondTeacher: at ${shortId(first.klasseId)} '
      'd=${first.day} s=${first.slot} teacher=${shortId(pick.lehrerId)}',
    );
    for (final k in widget.cellKeys) {
      await widget.model.assign(
        klasseId: k.klasseId,
        day: k.day,
        slot: k.slot,
        teacherId: pick.lehrerId,
        fachId: pick.fachId,
      );
    }
  }

  /// Context-menu "Gekoppelten Partner…": pick a partner Klasse (distinct from
  /// this one), then a teacher + fach; create a Stunde there at the same
  /// `(day, slot)` and couple it with this Stunde — **per covered slot**, so a
  /// single cell becomes a couple and a double-height run becomes a *coupled
  /// run* (one group per slot, symmetric to the same partner class). One undo
  /// entry. Offered on a klasse-anchored, single-teacher, non-coupled cell;
  /// `couple()` enforces the same-slot / distinct-klasse / ⟂-multi-teacher
  /// invariants.
  Future<void> _addCoupledPartner(BuildContext context) async {
    final cells = widget.cellKeys;
    final first = _firstCellStunden().firstOrNull;
    if (first == null) return;
    final klasse = await _pickPartnerKlasse(context, exclude: first.klasseId);
    if (klasse == null || !context.mounted) return;
    // Every covered slot in the partner klasse must be empty (couple ⟂
    // multi-teacher). For a single cell that's one slot; for a run, both.
    for (final k in cells) {
      if (widget.model
          .cellAt(CellKey(klasse.id!, k.day, k.slot))
          .value
          .stunden
          .isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text('${klasse.name} hat in diesem Slot bereits Unterricht.')));
        return;
      }
    }
    final pick = await showTeacherPicker(
      context: context,
      model: widget.model,
      day: first.day,
      slot: first.slot,
    );
    if (pick == null) return;
    // The coupled partner must be a *different* teacher — coupling the same
    // teacher across classes double-books them (and `couple()` would throw).
    if (pick.lehrerId == first.teacherId) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
          'Die gekoppelte Klasse muss eine andere Lehrkraft haben — dieselbe '
          'Lehrkraft kann nicht zur selben Zeit zwei Klassen unterrichten.',
        ),
      ));
      return;
    }
    _wallLog.info(
      'PlaettchenCell.addCoupledPartner: ${cells.length} slot(s) + '
      '${shortId(klasse.id)} teacher=${shortId(pick.lehrerId)}',
    );
    await widget.model.recordUndoable('Gekoppelten Partner hinzufügen', () async {
      for (final k in cells) {
        // Re-read live state per slot at commit time; skip a slot that is no
        // longer a couplable solo or whose partner cell filled up.
        final live = widget.model.cellAt(k).value.stunden.firstOrNull;
        if (live == null || live.id == null || live.couplingGroupId != null) {
          continue;
        }
        if (widget.model
            .cellAt(CellKey(klasse.id!, k.day, k.slot))
            .value
            .stunden
            .isNotEmpty) {
          continue;
        }
        final partner = await widget.model.assign(
          klasseId: klasse.id!,
          day: k.day,
          slot: k.slot,
          teacherId: pick.lehrerId,
          fachId: pick.fachId,
        );
        await widget.model.couple([live, partner]);
      }
    });
  }

  /// SimpleDialog to pick a partner Klasse (all known klassen except
  /// [exclude]).
  Future<Klasse?> _pickPartnerKlasse(BuildContext context,
      {required String exclude}) {
    final klassen = [
      for (final k in widget.model.allKlassen)
        if (k.id != exclude) k,
    ]..sort((a, b) => a.name.compareTo(b.name));
    return showDialog<Klasse>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Partner-Klasse'),
        children: [
          for (final k in klassen)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, k),
              child: Text(k.name),
            ),
        ],
      ),
    );
  }

  /// Conflict-mode tap: publish the hit-tested teacher's stunde ids (across
  /// every covered slot) on [hoveredStundeIds] — exactly what mouse hover
  /// publishes — so this Plättchen and its cross-class conflict partners
  /// pulse-flash via the shared `partnerPulseKind` path. The tapped
  /// Plättchen flashes only when it actually carries a conflict flag, so
  /// tapping a clean Plättchen shows nothing, matching hover. The flash
  /// persists until the next pointer-down on the wall clears it (handled in
  /// `_WallBody`'s Listener).
  void _flashConflictPartners(TapUpDetails details) {
    final hit = _hitTestTeacher(details.localPosition.dx);
    if (hit == null) return;
    final ids = <String>[
      for (final ts in _stundenForTeacher(hit.teacherId))
        if (ts.id != null) ts.id!,
    ];
    widget.ui.hoveredStundeIds.value = ids.isEmpty ? null : ids;
  }

  /// Touch-tap context menu. Delegates to the unified `_showPlaettchen-
  /// ContextMenu` with partners + attributeTargets scoped to the hit-
  /// tested teacher in group / multi-slot scope, or the single Plättchen
  /// otherwise.
  Future<void> _showTouchMenu(
    BuildContext context,
    TapUpDetails details,
  ) async {
    final hit = _hitTestTeacher(details.localPosition.dx);
    if (hit == null) return;
    final lehrer = widget.model.lehrerById(hit.teacherId);
    final partners =
        _isGroupScope() ? _allPartners() : <Stunde>[hit];
    // Per-Plättchen scope for Fach / Raum / Attribute — always the hit-tested
    // teacher's stunden across every covered slot, not every partner (the
    // delete/highlight affordances stay group-wide via `partners`).
    final attributeTargets = _stundenForTeacher(hit.teacherId);
    final canAddTeacher = _canAddTeacher;
    await _showPlaettchenContextMenu(
      context: context,
      model: widget.model,
      ui: widget.ui,
      columnAnchor: widget.anchor,
      position: details.globalPosition,
      partners: partners,
      lehrer: lehrer,
      deleteLabel: partners.length > 1
          ? (_isMultiSlot
              ? 'Beide Stunden löschen'
              : 'Alle löschen')
          : 'Löschen',
      onDelete: () async {
        _wallLog.info(
          'PlaettchenCell.touchDelete: ${partners.length} ids='
          '[${partners.map((s) => shortId(s.id)).join(',')}]',
        );
        await widget.model.deleteStundenWithCouplingGroups(partners);
      },
      onAddTeacher:
          canAddTeacher ? () => _addSecondTeacher(context) : null,
      onAddCoupledPartner: (canAddTeacher && widget.anchor is KlasseAnchor)
          ? () => _addCoupledPartner(context)
          : null,
      // Touch has no hover affordance, so the menu is the only uncouple path —
      // offer it for any coupled cell, single slot *or* coupled run (a run
      // dissolves every covered slot's group via [_uncoupleCoveredSlots]).
      onUncouple: hit.couplingGroupId != null ? _uncoupleCoveredSlots : null,
      plaettchenStunden: attributeTargets,
    );
  }

  /// Right-click context menu. Group scope → delete-all (every partner);
  /// non-group (solo cell, or one Plättchen of a multi-teacher cell in split
  /// mode) → per-Plättchen delete scoped to the hit teacher. Matches the touch
  /// menu and hover affordances, which both already offer a per-Plättchen
  /// delete — easier to undo a mis-delete than to discover the touch menu is
  /// the only delete path.
  Future<void> _showRightClickMenu(
    BuildContext context,
    TapDownDetails details,
  ) async {
    final hit = _hitTestTeacher(details.localPosition.dx);
    if (hit == null) return;
    final lehrer = widget.model.lehrerById(hit.teacherId);
    if (_isGroupScope()) {
      final partners = _allPartners();
      await _showPlaettchenContextMenu(
        context: context,
        model: widget.model,
        ui: widget.ui,
        columnAnchor: widget.anchor,
        position: details.globalPosition,
        partners: partners,
        lehrer: lehrer,
        deleteLabel: _isMultiSlot
            ? 'Beide Stunden löschen'
            : 'Alle löschen',
        onDelete: () async {
          _wallLog.info(
            'PlaettchenCell.rmbDelete: ${partners.length} ids='
            '[${partners.map((s) => shortId(s.id)).join(',')}]',
          );
          await widget.model.deleteStundenWithCouplingGroups(partners);
        },
        // A coupled run is group-scope but still coupled — surface uncouple
        // here too so the right-click menu matches the hover affordance.
        onUncouple: (_isMultiSlot && hit.couplingGroupId != null)
            ? _uncoupleCoveredSlots
            : null,
        // A non-coupled single-teacher double-height run is group-scope but can
        // still gain a second teacher (both slots) or be coupled to a partner
        // class (both slots → a coupled run). Multi-teacher / coupled runs are
        // excluded by `_canAddTeacher`.
        onAddTeacher:
            _canAddTeacher ? () => _addSecondTeacher(context) : null,
        onAddCoupledPartner: (_canAddTeacher && widget.anchor is KlasseAnchor)
            ? () => _addCoupledPartner(context)
            : null,
        plaettchenStunden: _stundenForTeacher(hit.teacherId),
      );
      return;
    }
    final isSoloSingle = _canAddTeacher;
    // Per-Plättchen delete: scoped to the hit teacher's stunden only. This is
    // the non-group path — a true solo cell, or a single Plättchen of a
    // multi-teacher cell in split mode (Space). Without it, split-mode
    // right-click had no way to remove one Plättchen (only the whole-slot
    // group delete or the touch menu). Coupling-aware via
    // `deleteStundenWithCouplingGroups`.
    final deleteTargets = _stundenForTeacher(hit.teacherId);
    await _showPlaettchenContextMenu(
      context: context,
      model: widget.model,
      ui: widget.ui,
      columnAnchor: widget.anchor,
      position: details.globalPosition,
      partners: [hit],
      lehrer: lehrer,
      deleteLabel: 'Löschen',
      onDelete: () async {
        _wallLog.info(
          'PlaettchenCell.rmbDeletePlaettchen: ${deleteTargets.length} ids='
          '[${deleteTargets.map((s) => shortId(s.id)).join(',')}]',
        );
        await widget.model.deleteStundenWithCouplingGroups(deleteTargets);
      },
      onAddTeacher:
          isSoloSingle ? () => _addSecondTeacher(context) : null,
      onAddCoupledPartner: (isSoloSingle && widget.anchor is KlasseAnchor)
          ? () => _addCoupledPartner(context)
          : null,
      plaettchenStunden: [hit],
    );
  }
}
