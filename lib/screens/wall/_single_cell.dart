part of 'wall_screen.dart';

class _EmptyCell extends StatelessWidget {
  const _EmptyCell({
    required this.model,
    required this.cellKey,
    required this.ui,
  });

  final TimetableDataModel model;
  final CellKey cellKey;
  final _WallUiState ui;

  Future<void> _onTap(BuildContext context) async {
    final anchor = cellKey.anchor;
    if (anchor is KlasseAnchor) {
      final pick = await showTeacherPicker(
        context: context,
        model: model,
        day: cellKey.day,
        slot: cellKey.slot,
      );
      if (pick == null) return;
      _wallLog.info(
        'EmptyCell.assign: ${shortId(cellKey.klasseId)} '
        'd=${cellKey.day} s=${cellKey.slot} teacher=${shortId(pick.lehrerId)} '
        'fach=${shortId(pick.fachId)}',
      );
      await model.assign(
        klasseId: cellKey.klasseId,
        day: cellKey.day,
        slot: cellKey.slot,
        teacherId: pick.lehrerId,
        fachId: pick.fachId,
      );
      return;
    }
    if (anchor is LehrerAnchor) {
      final klasseId = await _pickKlasseDialog(context, model);
      if (klasseId == null || !context.mounted) return;
      final fach = await _pickFachDialog(context, model, teacherId: anchor.id);
      // Dismissing the Fach dialog aborts the whole create sequence.
      if (fach.dismissed) return;
      await model.assign(
        klasseId: klasseId,
        day: cellKey.day,
        slot: cellKey.slot,
        teacherId: anchor.id,
        fachId: fach.fachId,
      );
      return;
    }
    if (anchor is RaumAnchor) {
      final klasseId = await _pickKlasseDialog(context, model);
      if (klasseId == null || !context.mounted) return;
      final teacherId = await _pickLehrerDialog(context, model);
      if (teacherId == null || !context.mounted) return;
      final fach = await _pickFachDialog(context, model, teacherId: teacherId);
      if (fach.dismissed || !context.mounted) return;
      // Create + pin-room is one gesture → one undo step.
      await model.recordUndoable('Stunde anlegen', () async {
        final stunde = await model.assign(
          klasseId: klasseId,
          day: cellKey.day,
          slot: cellKey.slot,
          teacherId: teacherId,
          fachId: fach.fachId,
        );
        // Pin the room explicitly — the empty raum-cell tap means "create a
        // stunde here", so the stunde takes this room regardless of the
        // klasse's Klassenraum.
        await model.changeRaum(stunde, anchor.id);
      });
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DragSession?>(
      valueListenable: ui.dragSession,
      builder: (context, rawSession, _) {
        // Sidebar drags ("create a new Stunde for this teacher") only land
        // on klasse cells. On Lehrer / Raum cells we treat the session as
        // absent so the cell stays quiet (no conflict markers, no accept).
        final session = (rawSession != null &&
                rawSession.isFromSidebar &&
                cellKey.anchor is! KlasseAnchor)
            ? null
            : rawSession;
        // Empty cell → only DropOp.move is in play, so the predictor's
        // move-axis result is the right cell-level read. For collapsed
        // sources, restrict to *this* cell's slot — the upper half shows
        // the odd partner's conflict, the lower half (when this is the
        // even target) shows the even partner's, mirroring the per-slot
        // rendering used by `_OccupiedCellDropFlags.compute`.
        final emptyPrediction = session != null
            ? predictDropConflict(
                model: model,
                session: session,
                target: cellKey,
                op: DropOp.move,
                restrictArrivalsToSlot:
                    session.isMultiSlotSource ? cellKey.slot : null,
              )
            : (teacher: false, room: false);
        final teacherConflict = emptyPrediction.teacher;
        final roomConflict = emptyPrediction.room;
        final conflict = teacherConflict || roomConflict;
        // Full coupled drag → classify (move / replaceSwap / invalid). A
        // replaceSwap mode means this empty cell is the dragged member's
        // destination while *another* partner's destination is occupied — it
        // renders the coupled replace/swap stripes (see below). Split coupled
        // keeps its own same-slot validator.
        final coupledMode = (session != null &&
                session.isCoupled &&
                !session.splitCoupled)
            ? coupledDropModeAt(
                model,
                session,
                cellKey,
                numDays: ui.numDays,
                numSlots: ui.numSlots,
              )
            : null;
        final coupledInvalid = session != null &&
            session.isCoupled &&
            (session.splitCoupled
                ? !splitCoupledTargetValid(model, session, cellKey)
                : coupledMode == CoupledDropMode.invalid);
        final groupInvalid = session != null &&
            session.isGroup &&
            !groupTargetValid(model, session, cellKey);
        // A collapsed-pair drag only anchors on odd-slot cells where slot+1
        // fits within the wall. Even-slot cells and trailing odd cells (when
        // numSlots is odd) are invalid anchors.
        final collapsedPairInvalid = session != null &&
            session.isMultiSlotSource &&
            !collapsedPairTargetValid(
              session,
              cellKey,
              numSlots: ui.numSlots,
            );
        final accepts = session != null &&
            !isSourceCell(session, cellKey) &&
            !coupledInvalid &&
            !groupInvalid &&
            !collapsedPairInvalid;

                // Even-slot empty cells are not collapsed-pair anchors themselves
                // (the anchor must be odd), but a drag whose drop zone spans
                // 2 cells should still feel "drop-able" when the user's pointer
                // is in the lower half. Delegate the drop upward to the odd
                // cell at slot-1: if that cell is also a valid collapsed-pair
                // target whose drop is just a plain move (i.e. it's empty so
                // no replace/swap stripes are involved), accept the drop here
                // and route to oddKey via [acceptDrop]. The hover marker is
                // rendered with `Alignment.bottomCenter` so it grows UP into
                // the odd slot's visual area, mirroring the odd cell's own
                // marker that grows down.
                //
                // Odd-above occupied: render the odd cell's stripes mirror
                // here (OverflowBox bottomCenter) so the lower half is
                // hit-testable. The odd cell's _CollapsedDropStripes is the
                // canonical instance; this mirror shares its layout (icon
                // strip lands at the same screen position, drops route
                // to the same handler via the shared `run`).
                if (session != null &&
                    session.isMultiSlotSource &&
                    cellKey.slot.isEven) {
                  final oddKey = CellKey(
                    cellKey.klasseId,
                    cellKey.day,
                    cellKey.slot - 1,
                  );
                  final oddInRange = cellKey.slot >= 2;
                  final oddState = oddInRange
                      ? model.cellAt(oddKey).value
                      : null;
                  final oddIsEmpty =
                      oddInRange && oddState!.stunden.isEmpty;
                  final oddTargetValid = collapsedPairTargetValid(
                    session,
                    oddKey,
                    numSlots: ui.numSlots,
                  );
                  final oddIsSource = isSourceCell(session, oddKey);
                  // Per-slot prediction for *this* even half — the drop
                  // commits at the odd cell above, so the predictor's
                  // target is oddKey, restricted to this cell's slot so
                  // only the even partner's conflict shows here. The odd
                  // half renders the odd partner's conflict via its own
                  // builder (emptyPrediction or `_OccupiedCellDropFlags`).
                  final mirrorPrediction = oddInRange
                      ? predictDropConflict(
                          model: model,
                          session: session,
                          target: oddKey,
                          op: DropOp.move,
                          restrictArrivalsToSlot: cellKey.slot,
                        )
                      : (teacher: false, room: false);
                  // Odd-above is occupied and a valid target → render the
                  // mirror stripes spanning up into the odd cell area.
                  // This makes drops in the lower half route to the same
                  // _CollapsedPairDropHandler the odd cell's stripes use.
                  if (oddInRange &&
                      !oddIsEmpty &&
                      oddTargetValid &&
                      !oddIsSource) {
                    final n = session.sourceSlotCount;
                    // OverflowBox WRAPS _CollisionVisual so the collision
                    // border + kind-icons paint at the full N×cellHeight
                    // span of the drop zone. With OverflowBox inside
                    // _CollisionVisual the border would stay at 1× and
                    // produce a horizontal red line at the slot boundary
                    // (the EVEN cell's rounded top corners cutting through
                    // the ODD cell's extended 2× border).
                    return OverflowBox(
                      alignment: Alignment.bottomCenter,
                      minHeight: collapsedRunOverlayHeight(n),
                      maxHeight: collapsedRunOverlayHeight(n),
                      child: _CollisionVisual(
                        borderRadius: BorderRadius.circular(6),
                        teacherConflict: mirrorPrediction.teacher,
                        roomConflict: mirrorPrediction.room,
                        showKindIcons: true,
                        child: _CollapsedDropStripes(
                          model: model,
                          run: CellRun(
                            klasseId: oddKey.klasseId,
                            day: oddKey.day,
                            slots: [
                              for (var i = 0; i < n; i++) oddKey.slot + i,
                            ],
                          ),
                          session: session,
                          isCollapsedTarget: false,
                          ui: ui,
                        ),
                      ),
                    );
                  }
                  final canDelegate =
                      oddIsEmpty && oddTargetValid && !oddIsSource;
                  if (!canDelegate) return const SizedBox.expand();
                  // Both-empty case: build _CollisionVisual unconditionally
                  // so the conflict border is visible *before* the user
                  // hovers. OverflowBox WRAPS _CollisionVisual (matching
                  // the odd-cell symmetry) so the collision border + kind
                  // icons + hover marker all paint at the full N×cellHeight
                  // span — no horizontal red line at the slot boundary.
                  final n = session.sourceSlotCount;
                  return OverflowBox(
                    alignment: Alignment.bottomCenter,
                    minHeight: collapsedRunOverlayHeight(n),
                    maxHeight: collapsedRunOverlayHeight(n),
                    child: _CollisionVisual(
                      borderRadius: BorderRadius.circular(6),
                      teacherConflict: mirrorPrediction.teacher,
                      roomConflict: mirrorPrediction.room,
                      showKindIcons: true,
                      child: DragTarget<Stunde>(
                        onWillAcceptWithDetails: (d) =>
                            d.data.id == session.dragDataId,
                        onAcceptWithDetails: (d) =>
                            acceptDrop(model, oddKey, session),
                        onMove: (_) => publishHoveredDropTarget(
                          notifier: ui.hoveredDropTarget,
                          model: model,
                          cellKey: oddKey,
                          session: session,
                        ),
                        onLeave: (_) => clearHoveredDropTargetIfMatches(
                          notifier: ui.hoveredDropTarget,
                          cellKey: oddKey,
                        ),
                        builder: (context, candidate, _) {
                          final hovering = candidate.isNotEmpty;
                          if (!hovering) return const SizedBox.expand();
                          // Marker already lives inside the 2× OverflowBox
                          // above — no inner OverflowBox needed.
                          return Material(
                            color: Theme.of(
                              context,
                            ).colorScheme.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color:
                                      Theme.of(context).colorScheme.primary,
                                  width: 1.5,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  );
                }

                // Odd-empty + even-occupied (case 2): render the partial-target
                // replace + tauschen stripes anchored at this odd cell, overflowing
                // visually into the even slot below. The stripes own their drop
                // targets, replacing the regular empty-cell DragTarget.
                // `emptyPrediction` already targets this odd cell with
                // `restrictArrivalsToSlot: cellKey.slot` for collapsed
                // sources, so the per-slot conflict for the odd partner
                // is the right read here.
                if (session != null &&
                    !collapsedPairInvalid &&
                    session.isMultiSlotSource &&
                    !isSourceCell(session, cellKey) &&
                    collapsedTargetHasNonPartnerContent(
                      model,
                      session,
                      cellKey,
                    )) {
                  final n = session.sourceSlotCount;
                  // OverflowBox WRAPS _CollisionVisual (symmetric to the
                  // even-cell path) so the collision border + kind icons
                  // paint at the full N×cellHeight span — no horizontal
                  // red line at the slot boundary.
                  return OverflowBox(
                    alignment: Alignment.topCenter,
                    minHeight: collapsedRunOverlayHeight(n),
                    maxHeight: collapsedRunOverlayHeight(n),
                    child: _CollisionVisual(
                      borderRadius: BorderRadius.circular(6),
                      teacherConflict: teacherConflict,
                      roomConflict: roomConflict,
                      showKindIcons: true,
                      child: _CollapsedDropStripes(
                        model: model,
                        run: CellRun(
                          klasseId: cellKey.klasseId,
                          day: cellKey.day,
                          slots: [
                            for (var i = 0; i < n; i++) cellKey.slot + i,
                          ],
                        ),
                        session: session,
                        isCollapsedTarget: false,
                        ui: ui,
                      ),
                    ),
                  );
                }

                // Full coupled drag whose dragged member lands on THIS empty
                // cell but a partner's destination is occupied → render the
                // coupled replace/swap stripes here (the stripes own the
                // drop; the plain move DragTarget below is for the all-empty
                // move case). isSourceCell is excluded (no-op self-drop).
                if (session != null &&
                    coupledMode == CoupledDropMode.replaceSwap &&
                    !isSourceCell(session, cellKey)) {
                  return _CoupledDropStripes(
                    model: model,
                    cellKey: cellKey,
                    session: session,
                    ui: ui,
                  );
                }

                final dragTarget = DragTarget<Stunde>(
                  onWillAcceptWithDetails: (d) =>
                      accepts && d.data.id == session.dragDataId,
                  onAcceptWithDetails: (d) =>
                      acceptDrop(model, cellKey, session!),
                  onMove: (d) {
                    if (session == null || d.data.id != session.dragDataId) {
                      return;
                    }
                    publishHoveredDropTarget(
                      notifier: ui.hoveredDropTarget,
                      model: model,
                      cellKey: cellKey,
                      session: session,
                    );
                  },
                  onLeave: (_) {
                    clearHoveredDropTargetIfMatches(
                      notifier: ui.hoveredDropTarget,
                      cellKey: cellKey,
                    );
                  },
                  builder: (context, candidate, _) {
                    final hovering = candidate.isNotEmpty;
                    // The conflict border is rendered by [_CollisionVisual] on
                    // top; the inner DecoratedBox keeps its hover/divider
                    // border but goes transparent during a conflict so the
                    // two layers don't compete for the same edge.
                    Widget body = Material(
                      color: hovering
                          ? Theme.of(
                              context,
                            ).colorScheme.primary.withValues(alpha: 0.12)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => _onTap(context),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: conflict
                                  ? Colors.transparent
                                  : hovering
                                  ? Theme.of(context).colorScheme.primary
                                  : Theme.of(
                                      context,
                                    ).dividerColor.withValues(alpha: 0.4),
                              width: hovering ? 1.5 : 0.5,
                            ),
                          ),
                        ),
                      ),
                    );
                    body = _CollisionVisual(
                      borderRadius: BorderRadius.circular(6),
                      teacherConflict: teacherConflict,
                      roomConflict: roomConflict,
                      showKindIcons: true,
                      child: body,
                    );
                    if (coupledInvalid ||
                        groupInvalid ||
                        collapsedPairInvalid) {
                      body = Opacity(opacity: 0.35, child: body);
                    }
                    // Valid collapsed-pair target: extend the indicator to span both
                    // slots (2 Ã— _cellHeight). OverflowBox bypasses the parent SizedBox
                    // constraint so the visual bleeds into the even slot below.
                    // The DragTarget hit area stays at _cellHeight (odd slot only),
                    // which is correct â€” dropping anywhere on the indicator accepts
                    // at the odd slot.
                    if (!collapsedPairInvalid &&
                        session != null &&
                        session.isMultiSlotSource) {
                      final n = session.sourceSlotCount;
                      body = OverflowBox(
                        alignment: Alignment.topCenter,
                        minHeight: collapsedRunOverlayHeight(n),
                        maxHeight: collapsedRunOverlayHeight(n),
                        child: body,
                      );
                    }
                    return body;
                  },
                );
                // Ghost markers: during a full coupled drag, paint a drop
                // marker at every *partner's* destination cell (driven by the
                // hovered target) so the user sees the whole couple land, not
                // just the cell under the cursor. Rendered as a Stack sibling
                // so it sits at full opacity over the (greyed, other-klasse)
                // empty body. Only built for coupled sessions, so non-coupled
                // drags pay no hovered-target listener cost.
                if (session != null &&
                    session.isCoupled &&
                    !session.splitCoupled) {
                  // StackFit.expand: pass tight constraints to [dragTarget].
                  // Its body bottoms out at a child-less DecoratedBox, which
                  // collapses to zero under the loose constraints a default
                  // Stack would hand it — that would kill the drop hit area
                  // and hide the cell during every coupled drag.
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      dragTarget,
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ValueListenableBuilder<HoveredDropTarget?>(
                            valueListenable: ui.hoveredDropTarget,
                            builder: (context, hovered, _) {
                              if (!isCoupledPartnerGhostTarget(
                                model: model,
                                session: session,
                                hovered: hovered,
                                cellKey: cellKey,
                                numDays: ui.numDays,
                                numSlots: ui.numSlots,
                              )) {
                                return const SizedBox.shrink();
                              }
                              final primary =
                                  Theme.of(context).colorScheme.primary;
                              return DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(6),
                                  color: primary.withValues(alpha: 0.12),
                                  border: Border.all(
                                    color: primary,
                                    width: 1.5,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  );
                }
                return dragTarget;
      },
    );
  }
}

class _OccupiedCell extends StatelessWidget {
  const _OccupiedCell({
    required this.model,
    required this.cellKey,
    required this.state,
    required this.ui,
  });

  final TimetableDataModel model;
  final CellKey cellKey;
  final CellState state;
  final _WallUiState ui;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DragSession?>(
      valueListenable: ui.dragSession,
      builder: (context, rawSession, _) {
        // Sidebar drags only land on klasse cells. On Lehrer / Raum cells
        // we treat the session as absent so the cell stays quiet — no
        // conflict outline, no drop stripes, no accept.
        final session = (rawSession != null &&
                rawSession.isFromSidebar &&
                cellKey.anchor is! KlasseAnchor)
            ? null
            : rawSession;
        // Sidebar drags onto an occupied klasse cell with this teacher
        // already present would violate the unique-teacher-per-cell
        // invariant. Drop everything visually: no conflict markers, no
        // stripes (the drop would be rejected anyway, the cell shouldn't
        // light up promising an action it can't deliver).
        final sidebarDuplicate = session != null &&
            session.isFromSidebar &&
            state.stunden.any((s) => s.teacherId == session.stunde.teacherId);
        final effectiveSession = sidebarDuplicate ? null : session;
        final flags = _OccupiedCellDropFlags.compute(
          model: model,
          cellKey: cellKey,
          state: state,
          session: effectiveSession,
          ui: ui,
        );
        final indicator = _OccupiedCellDropIndicator(
          model: model,
          cellKey: cellKey,
          state: state,
          session: effectiveSession,
          flags: flags,
          content: _buildContent(flags, dragActive: effectiveSession != null),
          ui: ui,
        );
        // P6-106 (consistency fix): solo + collapsed-pair drops on
        // occupied **non-klasse** cells used to fall through silently —
        // the conflict outline would render but no DragTarget<Stunde>
        // accepted the drop, so the source snapped back. Wrap the cell
        // in a DragTarget<Stunde> that routes accepts through
        // [acceptDrop] (uniform rule). Klasse-anchored occupied cells
        // keep their bespoke stripe overlays; this only activates on
        // non-klasse anchors. Sidebar drags are gated out here — they
        // were already filtered above by [session] for non-klasse cells,
        // so [effectiveSession] is null on those, and the ternary skips.
        final stundeTarget =
            (cellKey.anchor is! KlasseAnchor) &&
                effectiveSession != null &&
                !effectiveSession.isCoupled &&
                !effectiveSession.isGroup &&
                !flags.collapsedPairInvalid &&
                !isSourceCell(effectiveSession, cellKey)
            ? effectiveSession
            : null;
        // Klasse cells: stripes inside [indicator] own every drop path —
        // no outer wrap needed. Return [indicator] bare and we're done.
        if (cellKey.anchor is KlasseAnchor) return indicator;
        // Non-klasse cells: **always** wrap [indicator] in a
        // DragTarget<Stunde>, with [onWillAccept] gated on [stundeTarget].
        // The wrap was previously toggled per-drag, which flipped the
        // root widget type on every solo wall drag-start (none →
        // DragTarget<Stunde>(indicator)) — that unmounts the entire
        // Plättchen subtree underneath, dominating the drag-start frame
        // on Lehrer / Räume presets with N cells. With always-wrap, the
        // root stays DragTarget<Stunde> across every drag state, the
        // indicator element keeps its identity, and Plättchen stays
        // mounted across drag transitions. Same family as the
        // [_OccupiedCellDropIndicator] always-on Stack pattern.
        return DragTarget<Stunde>(
          onWillAcceptWithDetails: (d) =>
              stundeTarget != null && d.data.id == stundeTarget.dragDataId,
          onAcceptWithDetails: (_) {
            if (stundeTarget == null) return;
            // Fire-and-forget — matches the existing call-site pattern
            // (`onAcceptWithDetails: (_) => acceptDrop(...)` returning a
            // Future to a void-typed closure). The DragTarget callback
            // is void by signature; the model handles its own error
            // surfacing through AppEvents.
            acceptDrop(model, cellKey, stundeTarget);
          },
          onMove: (_) {
            if (stundeTarget == null) return;
            publishHoveredDropTarget(
              notifier: ui.hoveredDropTarget,
              model: model,
              cellKey: cellKey,
              session: stundeTarget,
            );
          },
          onLeave: (_) {
            if (stundeTarget == null) return;
            clearHoveredDropTargetIfMatches(
              notifier: ui.hoveredDropTarget,
              cellKey: cellKey,
            );
          },
          builder: (context, candidate, _) => indicator,
        );
      },
    );
  }

  /// Unified Plättchen cell + conflict/invalid wrappers. Pure render — no
  /// drop-overlay logic; that lives in [_OccupiedCellDropIndicator]. The
  /// cell instantiates `_PlaettchenCell` with a single-key list so the same
  /// widget covers solo, multi-teacher single, and (via `_SlotGroup`) the
  /// collapsed-run case.
  Widget _buildContent(_OccupiedCellDropFlags flags, {required bool dragActive}) {
    // While a drag is active, merge the per-teacher conflict borders of a
    // multi-teacher cell into a single cell-level border so the cell reads as
    // ONE bordered drop target, not one red border per contained Plättchen.
    // The per-teacher red name/room badges stay (they still say *which*
    // teacher/room collides). Off the drag path the per-teacher borders are
    // kept as-is (documented per-teacher precision in the settled state).
    // Scoped to the non-multi-slot path; in `multiSlotMode` the border lives
    // in the indicator's N× overlay and the inner 1× layer here is already off.
    //
    // The *settled* conflict is read here with no extra subscription:
    // `state.hasConflict` is the cell-level teacher conflict (already reactive
    // via the cell notifier this cell rebuilds on), and the per-stunde room
    // flag is read by value. Both are only consumed while `mergeBorders` (i.e.
    // during a drag), and conflicts don't change mid-drag — the cell already
    // rebuilds at drag start when `ui.dragSession` flips — so a plain read is
    // correct and avoids the per-cell listener churn a `ListenableBuilder`
    // would add on every large-wall drag start.
    final mergeBorders = dragActive && !flags.multiSlotMode;
    final settledTeacher = mergeBorders && state.hasConflict;
    final settledRoom = mergeBorders &&
        state.stunden.any(
          (s) => s.id != null && model.stundeHasRoomConflict(s.id!).value,
        );

    Widget content = _PlaettchenCell(
      model: model,
      anchor: cellKey.anchor,
      cellKeys: [cellKey],
      // Single cells get their day-divider from the outer `_CellView`,
      // not from `_PlaettchenCell`; pass false so the cell doesn't
      // double-draw it.
      isFirstOfDay: false,
      ui: ui,
      suppressBodyConflictBorder: mergeBorders,
    );

    // Always render both wrappers (toggle their visual values instead of
    // conditionally inserting them). Inserting/removing tree nodes changes
    // the tree depth of the Draggable inside `_PlaettchenCell`, which
    // deactivates `_DraggableState` mid pointer-down and prevents the drag
    // from engaging.
    //
    // During a multi-slot drag the collision border is rendered by the
    // indicator at N×cellHeight via OverflowBox (so the visual matches
    // the mirrored drop-stripe overlay). Here we keep the wrapper in the
    // tree but toggle its border/icons off via the conflict flags so the
    // inner 1× layer and the outer N× overlay don't paint the same red
    // rectangle twice at different sizes.
    //
    // Border = drop-prediction OR settled (so the merged border covers the
    // existing per-teacher borders); kind icons = drop-prediction ONLY (they
    // mean "dropping here would conflict", not "this cell already conflicts").
    final suppressInnerCollision = flags.multiSlotMode;
    content = _CollisionVisual(
      borderRadius: BorderRadius.circular(6),
      teacherConflict:
          !suppressInnerCollision && (flags.teacherConflict || settledTeacher),
      roomConflict:
          !suppressInnerCollision && (flags.roomConflict || settledRoom),
      showKindIcons: !suppressInnerCollision,
      iconTeacherConflict: flags.teacherConflict,
      iconRoomConflict: flags.roomConflict,
      child: content,
    );

    // Only coupled-drop invalid greys the cell — coupled targets really
    // can't accept the drop, so the fade signals "not here". Collapsed-
    // source even-slot cells used to fade too, but with the mirror
    // stripes rendering on top the lower half is now part of the
    // (valid) combined drop zone, so the fade was lying to the user and
    // we suppress it. Cells that *are* genuinely invalid in the
    // collapsed case (slot+1 out of range, source cell) don't render
    // mirror stripes either; the user learns from the lack of stripes
    // that the drop isn't taking, no fade needed.
    //
    // [foreignCoupledBlocked] greys for the same reason: the target holds a
    // coupled Stunde, replace/swap are withheld to protect the pair, and no
    // "als 2." fallback applies — so there is genuinely no drop to make here.
    content = Opacity(
      opacity: (flags.coupledInvalid || flags.foreignCoupledBlocked)
          ? 0.35
          : 1.0,
      child: content,
    );

    return content;
  }
}

/// Boolean drop-state for an occupied cell, computed once per build pass
/// from the active [DragSession]. Centralizing these flags keeps the
/// "what do we render?" decision separate from the "how do we render it?"
/// branches in [_OccupiedCellDropIndicator] and `_OccupiedCell._buildContent`.
class _OccupiedCellDropFlags {
  const _OccupiedCellDropFlags({
    required this.teacherConflict,
    required this.roomConflict,
    required this.coupledInvalid,
    required this.collapsedPairInvalid,
    required this.showCollapsedSourceStripes,
    required this.showCollapsedMirrorStripes,
    required this.showStripes,
    required this.showCoupledDrop,
    required this.showCoupledStripes,
    required this.multiSlotMode,
    required this.foreignCoupledBlocked,
  });

  factory _OccupiedCellDropFlags.compute({
    required TimetableDataModel model,
    required CellKey cellKey,
    required CellState state,
    required DragSession? session,
    required _WallUiState ui,
  }) {
    // P6-106: occupied-cell stripes (replace / tauschen / als-N+1) stay
    // klasse-only — §Drag specifies tauschen / als-2 only make sense
    // for same-kind klasse-cell drops. For Lehrer / Raum cells we
    // still compute the conflict outlines via the uniform rule (P6-102)
    // so the user gets the same red / orange feedback when a drop
    // *would* collide; the drop itself routes through the empty-cell
    // path's accept (which the surrounding DragTarget handles).
    if (cellKey.anchor is! KlasseAnchor) {
      final isSource = session != null && isSourceCell(session, cellKey);
      // Cell-level conservative read: AND across the available ops at this
      // target (replace + optionally swap for non-klasse occupied). If any
      // stripe is conflict-free on an axis, the cell stays quiet on that
      // axis — the user can pick the clean stripe.
      final cellPrediction = session != null
          ? cellConflictUnderOps(
              model: model,
              session: session,
              target: cellKey,
              availableOps: availableDropOpsAt(
                model: model,
                session: session,
                target: cellKey,
                state: state,
              ),
            )
          : (teacher: false, room: false);
      final teacherConflict = cellPrediction.teacher;
      final roomConflict = cellPrediction.room;
      final coupledInvalid =
          session != null &&
          session.isCoupled; // coupled on non-klasse deferred
      final collapsedPairInvalid =
          session != null &&
          session.isMultiSlotSource &&
          !collapsedPairTargetValid(session, cellKey, numSlots: ui.numSlots);
      // Solo drops on a non-klasse occupied cell get the same affordance as
      // klasse cells (replace + swap). "Als +/2." is intentionally omitted
      // by the affordance builder — a Lehrer / Raum slot can only host one
      // stunde without becoming a conflict, so an "add as additional"
      // action has no clean semantic.
      // Group sessions stay rejected (would collapse N partners onto one
      // teacher / room slot — unique-teacher-per-cell invariant). Coupled
      // and collapsed-pair stripes are still deferred for non-klasse.
      // A coupled non-partner Stunde here blocks replace/swap. On Lehrer/Raum
      // cells there is no "als 2.", so we simply hide the stripes; the outer
      // DragTarget's plain move then co-locates the source without displacing
      // the coupled Stunde (harmless to the pair), so no greying is needed.
      final showStripes = session != null &&
          !isSource &&
          !session.isCoupled &&
          !session.isGroup &&
          !session.isMultiSlotSource &&
          !targetHasForeignCoupledStunde(model, session, cellKey);
      return _OccupiedCellDropFlags(
        teacherConflict: teacherConflict,
        roomConflict: roomConflict,
        coupledInvalid: coupledInvalid,
        collapsedPairInvalid: collapsedPairInvalid,
        showCollapsedSourceStripes: false,
        showCollapsedMirrorStripes: false,
        showStripes: showStripes,
        showCoupledDrop: false,
        showCoupledStripes: false,
        // Non-klasse occupied cells don't render the multi-slot mirror
        // overlays — drops fall back to the empty-cell path — so the
        // multi-slot border-extension doesn't apply.
        multiSlotMode: false,
        foreignCoupledBlocked: false,
      );
    }
    final isSource = session != null && isSourceCell(session, cellKey);
    // Conflict for collapsed-source drags onto an even-slot occupied cell:
    // the cell isn't a valid target itself, but the shifted even partner
    // would land here when the user drops on the odd slot above. OR-in
    // that hypothetical conflict so the visual outline spans the full
    // 2Ã— drop area (odd cell + even cell underneath). Teacher and room
    // conflicts are tracked separately so the dual-colour border can pick
    // the right combination.
    // Conflict prediction:
    // * Non-collapsed sources: aggregate prediction at this cell.
    // * Collapsed sources: per-slot prediction. Both halves of the
    //   2-cell drop zone commit at the odd anchor, but each cell
    //   should show the conflict *for its own slot* (the odd partner
    //   lands at the odd slot, the even partner at the even slot). So
    //   we predict at the *odd* anchor key (where the drop logically
    //   takes effect) but restrict the reported arrivals to this
    //   cell's slot. The upper half thus surfaces only the odd
    //   partner's collision, the lower half only the even partner's.
    final ({bool teacher, bool room}) prediction;
    if (session == null) {
      prediction = (teacher: false, room: false);
    } else {
      final CellKey predictionKey;
      final CellState predictionState;
      if (session.isMultiSlotSource &&
          cellKey.slot.isEven &&
          cellKey.slot > 1) {
        predictionKey = CellKey(
          cellKey.klasseId,
          cellKey.day,
          cellKey.slot - 1,
        );
        predictionState = model.cellAt(predictionKey).value;
      } else {
        predictionKey = cellKey;
        predictionState = state;
      }
      prediction = cellConflictUnderOps(
        model: model,
        session: session,
        target: predictionKey,
        availableOps: availableDropOpsAt(
          model: model,
          session: session,
          target: predictionKey,
          state: predictionState,
          // Live split-mode read — a Space toggle rebuilds the grid body,
          // so the value is current on every build. Turns the foreign-
          // coupled block into member-scoped replace/swap ops.
          splitModeActive: ui.expandEffective.value,
        ),
        restrictArrivalsToSlot:
            session.isMultiSlotSource ? cellKey.slot : null,
      );
    }
    final teacherConflict = prediction.teacher;
    final roomConflict = prediction.room;
    // Full coupled drag → classify the drop at this cell (move / replaceSwap /
    // invalid). Split coupled keeps its own same-slot validator.
    final coupledMode = (session != null &&
            session.isCoupled &&
            !session.splitCoupled)
        ? coupledDropModeAt(
            model,
            session,
            cellKey,
            numDays: ui.numDays,
            numSlots: ui.numSlots,
          )
        : null;
    final coupledInvalid =
        session != null &&
        session.isCoupled &&
        (session.splitCoupled
            ? !splitCoupledTargetValid(model, session, cellKey)
            : coupledMode == CoupledDropMode.invalid);
    // Multi-slot source → odd-slot anchor (this cell): replace + tauschen
    // stripes spanning N× cell height via OverflowBox. The target here is
    // never a collapsed run (those render as a multi-slot `_PlaettchenCell`),
    // so als-2. is intentionally absent. Even-slot occupied cells stay
    // greyed (no valid anchor).
    final showCollapsedSourceStripes =
        session != null &&
        !isSource &&
        session.isMultiSlotSource &&
        collapsedPairTargetValid(session, cellKey, numSlots: ui.numSlots);
    // Mirror stripes on the even-slot half so the lower half of the
    // combined drop zone is hit-testable too. The odd cell above renders
    // the canonical stripes via OverflowBox(topCenter); this even cell
    // renders the same stripes via OverflowBox(bottomCenter), pointing
    // at the *odd* cell's run. Both _DropAffordance instances paint
    // their icon strip at `oddCellY - 28`, so the user sees one
    // continuous badge row regardless of which half they're in, and
    // drops in either half route to the same `_CollapsedPairDropHandler`.
    //
    // Fires whenever the odd cell above renders stripes — that's
    // exactly the "either slot has non-partner content" condition the
    // odd renderer uses (`showCollapsedSourceStripes` for occupied-odd,
    // [`collapsedTargetHasNonPartnerContent`] case-2 for empty-odd
    // with content elsewhere in the run). Both-empty stays out: the
    // odd cell renders the normal empty-cell drop marker (already 2×
    // via OverflowBox) and the even cell delegates upward via
    // `_EmptyCell` instead of routing through here.
    final showCollapsedMirrorStripes =
        session != null &&
        !isSource &&
        session.isMultiSlotSource &&
        cellKey.slot.isEven &&
        cellKey.slot > 1 &&
        collapsedTargetHasNonPartnerContent(
          model,
          session,
          CellKey(cellKey.klasseId, cellKey.day, cellKey.slot - 1),
        );
    final collapsedPairInvalid =
        session != null &&
        session.isMultiSlotSource &&
        !isSource &&
        !showCollapsedSourceStripes;
    // Stripes (replace/swap/als-N+1) handle solo and group sources. Coupled
    // drags shift partners across cells, so they keep the simple drop-target
    // overlay; collapsed-pair drags have their own 2Ã— stripe overlay above.
    final showStripes =
        session != null &&
        !isSource &&
        !session.isCoupled &&
        !session.isMultiSlotSource;
    // Move-marker overlay only when every destination is empty (mode == move);
    // occupied destinations switch to the replace/swap stripes below.
    final showCoupledDrop =
        session != null &&
        !isSource &&
        session.isCoupled &&
        (session.splitCoupled
            ? !coupledInvalid
            : coupledMode == CoupledDropMode.move);
    // ≥1 destination occupied (and no foreign couple escapes) → offer
    // replace + swap on this hovered cell; the action fans out to every
    // partner's destination ([coupledReplace] / [coupledSwap]).
    final showCoupledStripes =
        !isSource && coupledMode == CoupledDropMode.replaceSwap;
    // Solo/group stripe source onto a target holding a coupled non-partner
    // Stunde: every op is withheld (replace/swap would break the pair; "als 2."
    // would make the coupled slot multi-teacher — forbidden). No op remains,
    // so grey the cell: the user sees "not here" instead of a silent snap-back.
    // Exception: split mode ("Paare öffnen") + eligible solo drag → the cell
    // offers member-scoped replace/swap on the coupled partner instead
    // ([splitCoupledMemberOpTarget]), so it must not grey then.
    final foreignCoupledBlocked =
        showStripes &&
        targetHasForeignCoupledStunde(model, session, cellKey) &&
        splitCoupledMemberOpTarget(
              model,
              session,
              cellKey,
              splitModeActive: ui.expandEffective.value,
            ) ==
            null;

    return _OccupiedCellDropFlags(
      teacherConflict: teacherConflict,
      roomConflict: roomConflict,
      coupledInvalid: coupledInvalid,
      collapsedPairInvalid: collapsedPairInvalid,
      showCollapsedSourceStripes: showCollapsedSourceStripes,
      showCollapsedMirrorStripes: showCollapsedMirrorStripes,
      showStripes: showStripes,
      showCoupledDrop: showCoupledDrop,
      showCoupledStripes: showCoupledStripes,
      // Multi-slot source → render the collision border at N×cellHeight
      // via the indicator's overlay (matching the empty-cell paths) so
      // the visual drop zone has one continuous outline instead of two
      // 1× boxes with a red line at the slot boundary.
      multiSlotMode: session != null && session.isMultiSlotSource,
      foreignCoupledBlocked: foreignCoupledBlocked,
    );
  }

  final bool teacherConflict;
  final bool roomConflict;
  final bool coupledInvalid;
  final bool collapsedPairInvalid;
  final bool showCollapsedSourceStripes;
  final bool showCollapsedMirrorStripes;
  final bool showStripes;
  final bool showCoupledDrop;

  /// True for a full coupled drag whose destinations include at least one
  /// occupied slot (and no foreign couple escapes) — render replace + swap
  /// stripes via [_CoupledDropStripes] on the hovered cell; the action fans
  /// out to every partner's destination.
  final bool showCoupledStripes;

  /// True when the active drag source is multi-slot. Tells the indicator
  /// to render the collision border + kind icons at the N×cellHeight span
  /// of the drop zone (matching the OverflowBox-mirrored drop stripes),
  /// and tells `_OccupiedCell._buildContent` to suppress its own 1× layer
  /// so the two don't fight over the same edge.
  final bool multiSlotMode;

  /// True when the target holds a coupled non-partner Stunde and no safe drop
  /// op remains (replace/swap are withheld to protect the pair, and "als 2."
  /// isn't available — e.g. the source teacher already occupies the cell).
  /// Greys the cell like [coupledInvalid] so the user sees "not here" instead
  /// of a silent snap-back. Klasse-cells only; on Lehrer/Raum cells the plain
  /// move via the outer DragTarget is harmless (it co-locates without
  /// displacing the coupled Stunde), so nothing is blocked there.
  final bool foreignCoupledBlocked;

  bool get isInvalid => coupledInvalid || collapsedPairInvalid;
}

/// Picks the appropriate drop overlay (collapsed-source stripes / stripes /
/// drag target) for an occupied cell, or returns the bare [content] when
/// no overlay applies. Decoupled from `_OccupiedCell` so the conditional
/// rendering tree is readable in isolation; flags are precomputed via
/// [_OccupiedCellDropFlags] so this widget is pure.
class _OccupiedCellDropIndicator extends StatelessWidget {
  const _OccupiedCellDropIndicator({
    required this.model,
    required this.cellKey,
    required this.state,
    required this.session,
    required this.flags,
    required this.content,
    required this.ui,
  });

  final TimetableDataModel model;
  final CellKey cellKey;
  final CellState state;
  final DragSession? session;
  final _OccupiedCellDropFlags flags;
  final Widget content;
  final _WallUiState ui;

  @override
  Widget build(BuildContext context) {
    // Stable-Stack pattern: always return a Stack with `content` as the
    // first child, regardless of drag state. Overlays are added as
    // *later* children via collection-if. Flutter's children-list
    // reconciliation matches by index, so `content`'s element stays put
    // when an overlay is added or removed — no unmount/remount of the
    // Plättchen Row + its many nested ValueListenableBuilders.
    //
    // Why this matters: returning `content` directly without a drag,
    // then returning `Stack(children: [content, overlay])` on drag
    // start, makes Flutter see "child type changed from Plättchen-Row
    // to Stack" and unmount everything below. Multiplied across 340+
    // occupied cells, that drove `FINALIZE TREE` to ~2.3s. The Stack-
    // always shape keeps content stably mounted.
    //
    // `clipBehavior: Clip.none` is required by the stripe affordances'
    // icon strip which floats with negative-top above the cell.
    return Stack(
      clipBehavior: Clip.none,
      children: [
        content,
        // Multi-slot collision overlay: covers the full N×cellHeight
        // drop zone with the collision border + kind icons. Sized via
        // OverflowBox so it extends down (anchor case) or up (mirror
        // case) into the adjacent cell's render area. The inner 1×
        // `_CollisionVisual` in `_buildContent` is gated off when
        // `multiSlotMode` is set so both don't paint at once.
        if (flags.multiSlotMode &&
            (flags.showCollapsedSourceStripes ||
                flags.showCollapsedMirrorStripes))
          _buildMultiSlotCollisionOverlay(session!),
        if (flags.showCollapsedSourceStripes)
          _buildCollapsedAnchorStripes(session!)
        else if (flags.showCollapsedMirrorStripes)
          _buildCollapsedMirrorStripes(session!)
        else if (flags.showStripes)
          Positioned.fill(
            child: _DropStripes(
              model: model,
              cellKey: cellKey,
              session: session!,
              state: state,
              ui: ui,
            ),
          )
        else if (flags.showCoupledStripes)
          Positioned.fill(
            child: _CoupledDropStripes(
              model: model,
              cellKey: cellKey,
              session: session!,
              ui: ui,
            ),
          )
        else if (flags.showCoupledDrop)
          Positioned.fill(
            child: DragTarget<Stunde>(
              onWillAcceptWithDetails: (d) => d.data.id == session!.dragDataId,
              onAcceptWithDetails: (_) =>
                  acceptDrop(model, cellKey, session!),
              onMove: (_) => publishHoveredDropTarget(
                notifier: ui.hoveredDropTarget,
                model: model,
                cellKey: cellKey,
                session: session,
              ),
              onLeave: (_) => clearHoveredDropTargetIfMatches(
                notifier: ui.hoveredDropTarget,
                cellKey: cellKey,
              ),
              builder: (context, candidate, _) {
                if (candidate.isEmpty) return const SizedBox.expand();
                return DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    color: Theme.of(
                      context,
                    ).colorScheme.primary.withValues(alpha: 0.18),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.primary,
                      width: 1.5,
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  /// Collision border + kind icons overlay spanning the multi-slot drop
  /// zone (N×cellHeight). Anchor cells (`showCollapsedSourceStripes`)
  /// extend downward; mirror cells (`showCollapsedMirrorStripes`) extend
  /// upward — both render the same widget at the same absolute coords,
  /// so when both cells of a multi-slot zone are occupied and BOTH
  /// predict conflicts, the two overlays overlap exactly and the user
  /// sees one continuous border without a horizontal red line at the
  /// slot boundary.
  Widget _buildMultiSlotCollisionOverlay(DragSession s) {
    final n = s.sourceSlotCount;
    final alignment = flags.showCollapsedSourceStripes
        ? Alignment.topCenter
        : Alignment.bottomCenter;
    return Positioned.fill(
      child: IgnorePointer(
        child: OverflowBox(
          alignment: alignment,
          minHeight: collapsedRunOverlayHeight(n),
          maxHeight: collapsedRunOverlayHeight(n),
          child: _CollisionVisual(
            borderRadius: BorderRadius.circular(6),
            teacherConflict: flags.teacherConflict,
            roomConflict: flags.roomConflict,
            showKindIcons: true,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
  }

  /// Anchor cell of a multi-slot drop zone. Stripes overflow downwards
  /// into the cells below so the visual drop area matches the
  /// N×_cellHeight footprint of the source. Hit area is this cell; the
  /// cells below render their mirrors via `showCollapsedMirrorStripes`,
  /// so the lower halves stay hit-testable — every instance paints its
  /// icon strip at the same screen position (anchorY - 28). N comes
  /// from `session.sourceSlotCount`; today only 2-slot runs exist, but
  /// the data path is N-aware so when `runAt` opens up to longer runs
  /// the overlay sizes follow without further code changes.
  Widget _buildCollapsedAnchorStripes(DragSession s) {
    final n = s.sourceSlotCount;
    return Positioned.fill(
      child: OverflowBox(
        alignment: Alignment.topCenter,
        minHeight: collapsedRunOverlayHeight(n),
        maxHeight: collapsedRunOverlayHeight(n),
        child: _CollapsedDropStripes(
          model: model,
          run: CellRun(
            klasseId: cellKey.klasseId,
            day: cellKey.day,
            slots: [for (var i = 0; i < n; i++) cellKey.slot + i],
          ),
          session: s,
          isCollapsedTarget: false,
          ui: ui,
        ),
      ),
    );
  }

  /// Non-anchor half (today: even slot of a 2-slot run; future: any
  /// non-first slot of an N-slot run). The anchor cell above renders
  /// the canonical stripes; this cell renders the same stripes via
  /// `OverflowBox(bottomCenter)`, pointing back at the anchor's run.
  /// Drops in any half route to the same handler. Today's 2-slot runs
  /// always anchor at `cellKey.slot - 1`; for longer runs the
  /// per-mirror anchor offset would need detection but no such runs
  /// exist yet.
  Widget _buildCollapsedMirrorStripes(DragSession s) {
    final n = s.sourceSlotCount;
    return Positioned.fill(
      child: OverflowBox(
        alignment: Alignment.bottomCenter,
        minHeight: collapsedRunOverlayHeight(n),
        maxHeight: collapsedRunOverlayHeight(n),
        child: _CollapsedDropStripes(
          model: model,
          run: CellRun(
            klasseId: cellKey.klasseId,
            day: cellKey.day,
            slots: [
              for (var i = 0; i < n; i++)
                cellKey.slot - (n - 1) + i,
            ],
          ),
          session: s,
          isCollapsedTarget: false,
          ui: ui,
        ),
      ),
    );
  }
}
