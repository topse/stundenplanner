part of 'wall_screen.dart';

/// Three-zone drop overlay shown over an occupied cell during a drag.
///
/// The drop targets themselves are *invisible* (full cell-height zones
/// partitioned horizontally); a row of small icon badges at the cell's top
/// edge surfaces what's available and which zone the pointer is currently
/// over. The user keeps the one-motion drop gesture — release on a zone =
/// commit — but the affordance no longer occludes the plättchen body.
///
/// Layout order (left → right): **swap**, **replace**, **add**. Swap and add
/// are conditional; replace is always present. When a conditional kind is
/// missing, the remaining icons pack in their semantic order (e.g. only
/// `[replace, add]` when swap is unavailable).
///
/// Handles solo and multi-teacher-group sources uniformly: every action
/// iterates [DragSession.partners] (one entry for solo, N for groups).
/// Op handlers re-read live target state at op time; the captured [state]
/// prop is render-time-only (gates the swap zone visibility).
class _DropStripes extends StatelessWidget {
  const _DropStripes({
    required this.model,
    required this.cellKey,
    required this.session,
    required this.state,
    required this.ui,
  });

  final TimetableDataModel model;
  final CellKey cellKey;
  final DragSession session;

  /// Render-time only. Op handlers re-read live state via `model.cellAt`.
  final CellState state;

  /// Owner of [_WallUiState.hoveredDropTarget] — drives partner-flash on
  /// settled Plättchen when the user hovers an occupied-cell stripe. Same
  /// publish path as the empty-cell `DragTarget` so the visual language is
  /// consistent across drop kinds.
  final _WallUiState ui;

  /// Swap is only meaningful when source and target share the same anchor
  /// kind. Cross-kind swap (e.g. dragging from a Klasse column onto a
  /// Lehrer column) ends up doing surprising things under the uniform
  /// rule — only the target-kind field changes on each stunde, so the
  /// two cards don't actually trade column positions cleanly. Hidden in
  /// copy-mode (a swap-copy has no clean semantic) and when the target
  /// cell is empty (nothing to swap with).
  bool get _canSwap =>
      // Sidebar drags have no source cell to swap with — only replace +
      // als-N+1 stripes apply to a "create new Stunde" gesture.
      !session.isFromSidebar &&
      !session.copyMode &&
      state.stunden.isNotEmpty &&
      session.sourceAnchor.runtimeType == cellKey.anchor.runtimeType;

  /// "Als (N+1)." is a Klasse-cell concept: a klasse-day-slot can host
  /// multiple teachers as side-by-side stunden. A Lehrer or Raum cell
  /// can not — a single teacher can only teach one klasse at a time, and
  /// a single room can only host one klasse at a time, so an "add as
  /// additional" action there would always produce a conflict. The
  /// validator additionally hides this stripe when any source-partner
  /// teacher already occupies the target (would violate the
  /// unique-teacher-per-cell invariant). Read from live state at build
  /// time; the validator scans non-partner dst stunden so a same-source
  /// pre-occupied cell does not erroneously gate the action.
  bool get _canPair =>
      cellKey.anchor is KlasseAnchor &&
      !_foreignCoupled &&
      groupCanAddAsExtras(model, session, cellKey);

  /// A coupled non-partner Stunde at the target blocks **every** op: replace
  /// would orphan its partner, swap would desync it, and "als 2." would make
  /// the slot multi-teacher on a coupled slot (forbidden — coupling and
  /// multi-teacher slots are mutually exclusive).
  bool get _foreignCoupled =>
      targetHasForeignCoupledStunde(model, session, cellKey);

  @override
  Widget build(BuildContext context) {
    // Match the source Draggable's `data` (cell's first stunde), not the
    // hit-tested anchor — see [DragSession.dragDataId].
    final expectedId = session.dragDataId!;
    // Split-mode ("Paare öffnen") member ops on a coupled partner cell:
    // tauschen / ersetzen operate on the ONE coupled member — the incoming
    // stunde adopts the coupling group, so the partnership survives with the
    // new teacher/fach/raum, and a swapped-out partner leaves the group.
    // "als 2." stays withheld (coupling ⟂ multi-teacher). Null when split
    // mode is off, the session is ineligible, or the op would create a
    // same-teacher couple — then the foreign-coupled block below keeps every
    // op hidden as before.
    final memberTarget = _foreignCoupled
        ? splitCoupledMemberOpTarget(
            model,
            session,
            cellKey,
            splitModeActive: ui.expandEffective.value,
          )
        : null;
    if (memberTarget != null) {
      return _buildMemberStripes(memberTarget, expectedId);
    }
    final foreignCoupled = _foreignCoupled;
    final pairLabel = session.partners.length > 1
        ? (session.copyMode ? 'als + (Kopie)' : 'als +')
        : (session.copyMode ? 'als 2. (Kopie)' : 'als 2.');
    final replaceLabel = session.copyMode ? 'ersetzen (Kopie)' : 'ersetzen';
    // Pre-compute per-op conflict so the icon strip can tint each stripe
    // independently and the per-stripe partner-flash matches what would
    // actually happen on commit.
    final swapConflict = predictDropConflict(
      model: model,
      session: session,
      target: cellKey,
      op: DropOp.swap,
    );
    final replaceConflict = predictDropConflict(
      model: model,
      session: session,
      target: cellKey,
      op: DropOp.replace,
    );
    final pairConflict = predictDropConflict(
      model: model,
      session: session,
      target: cellKey,
      op: DropOp.pair,
    );
    final actions = <_DropActionSpec>[
      if (_canSwap && !foreignCoupled)
        _DropActionSpec(
          label: 'tauschen',
          icon: Icons.sync_alt,
          color: Colors.blue,
          op: DropOp.swap,
          conflict: swapConflict,
          onAccept: _swap,
        ),
      if (!foreignCoupled)
        _DropActionSpec(
          label: replaceLabel,
          icon: Icons.swap_horizontal_circle_outlined,
          color: Colors.orange,
          op: DropOp.replace,
          conflict: replaceConflict,
          onAccept: _replace,
        ),
      if (_canPair)
        _DropActionSpec(
          label: pairLabel,
          icon: Icons.add_circle_outline,
          color: Colors.green,
          op: DropOp.pair,
          conflict: pairConflict,
          onAccept: _pair,
        ),
    ];
    // Split-mode member zoom for multi-teacher cells: hovering the cell for
    // [kMemberZoomDwell] "zooms the members out of the wall" so each can be
    // replaced/swapped individually — per-member drop zones inside the cell
    // itself would be too small. Published on [_WallUiState.memberZoom]; the
    // overlay host renders it above the wall. While the overlay is open, the
    // whole-cell zones here disable themselves per event (no rebuild, no
    // per-cell subscription — large walls are normal).
    final memberZoomEligible = cellKey.anchor is KlasseAnchor &&
        state.stunden.length > 1 &&
        ui.expandEffective.value &&
        sessionEligibleForMemberOps(session);
    return _DropAffordance(
      expectedStundeId: expectedId,
      placeStripBelow: cellKey.slot == 1,
      zonesDisabled: () => ui.memberZoom.value?.cellKey == cellKey,
      dwellDelay: memberZoomEligible ? kMemberZoomDwell : null,
      onDwell: memberZoomEligible
          ? (rect) => ui.memberZoom.value = _MemberZoomRequest(
                cellKey: cellKey,
                members: model.cellAt(cellKey).value.stunden,
                cellRect: rect,
                session: session,
              )
          : null,
      onHoverIndexChanged: (i) {
        if (i == null) {
          clearHoveredDropTargetIfMatches(
            notifier: ui.hoveredDropTarget,
            cellKey: cellKey,
          );
        } else {
          publishHoveredDropTarget(
            notifier: ui.hoveredDropTarget,
            model: model,
            cellKey: cellKey,
            session: session,
            op: actions[i].op,
          );
        }
      },
      actions: actions,
    );
  }

  /// Stripes for split-mode member ops on a **coupled partner** cell. Same
  /// visual language as the normal stripes (tauschen blue / ersetzen orange),
  /// but the accept paths are member-scoped ([splitMemberSwap] /
  /// [splitMemberReplace]) and the conflict preview simulates only this
  /// member's removal / relocation (`memberScopeId`).
  Widget _buildMemberStripes(Stunde member, String expectedId) {
    final replaceLabel = session.copyMode ? 'ersetzen (Kopie)' : 'ersetzen';
    final swapConflict = predictDropConflict(
      model: model,
      session: session,
      target: cellKey,
      op: DropOp.swap,
      memberScopeId: member.id,
    );
    final replaceConflict = predictDropConflict(
      model: model,
      session: session,
      target: cellKey,
      op: DropOp.replace,
      memberScopeId: member.id,
    );
    final actions = <_DropActionSpec>[
      if (_canSwap)
        _DropActionSpec(
          label: 'tauschen',
          icon: Icons.sync_alt,
          color: Colors.blue,
          op: DropOp.swap,
          conflict: swapConflict,
          onAccept: () => splitMemberSwap(model, session, cellKey, member.id!),
        ),
      _DropActionSpec(
        label: replaceLabel,
        icon: Icons.swap_horizontal_circle_outlined,
        color: Colors.orange,
        op: DropOp.replace,
        conflict: replaceConflict,
        onAccept: () =>
            splitMemberReplace(model, session, cellKey, member.id!),
      ),
    ];
    return _DropAffordance(
      expectedStundeId: expectedId,
      placeStripBelow: cellKey.slot == 1,
      onHoverIndexChanged: (i) {
        if (i == null) {
          clearHoveredDropTargetIfMatches(
            notifier: ui.hoveredDropTarget,
            cellKey: cellKey,
          );
        } else {
          publishHoveredDropTarget(
            notifier: ui.hoveredDropTarget,
            model: model,
            cellKey: cellKey,
            session: session,
            op: actions[i].op,
            memberScopeId: member.id,
          );
        }
      },
      actions: actions,
    );
  }

  Future<void> _replace() async {
    final live = model.cellAt(cellKey).value;
    if (session.isFromSidebar) {
      if (session.preplanPaired) {
        // Paired members land in their own klassen (not this cell) — route to
        // the create-and-couple path, which guards empty member cells.
        await acceptPreplanPaired(model, cellKey, session.sidebarCreateMembers);
        return;
      }
      // Sidebar replace: clear every existing stunde in the cell, then
      // create a fresh stunde for the dragged teacher. No partners to
      // preserve — the phantom isn't in the model.
      _wallLog.info(
        'stripe.replace (sidebar): teacher=${shortId(session.stunde.teacherId)} '
        '→ ${cellKey.anchor} d=${cellKey.day} s=${cellKey.slot} '
        'deleting=${live.stunden.length}',
      );
      await model.withSuppressedSanityChecks(() async {
        for (final s in [...live.stunden]) {
          await model.deleteStunde(s);
        }
        // One member (single/Lehrer) or N (combined) — the cell was cleared,
        // so every member-teacher is distinct and valid.
        for (final m in session.sidebarCreateMembers) {
          await model.assign(
            klasseId: cellKey.klasseId,
            day: cellKey.day,
            slot: cellKey.slot,
            teacherId: m.teacherId,
            fachId: m.fachId,
            raumId: m.raumId,
            attributeIds: m.attributeIds,
          );
        }
      });
      return;
    }
    final partnerIds = {for (final p in session.partners) p.id};
    _wallLog.info(
      'stripe.replace: src=${shortId(session.stunde.id)} '
      'group=${session.isGroup} partners=${session.partners.length} '
      '→ ${cellKey.anchor} d=${cellKey.day} s=${cellKey.slot} '
      'copy=${session.copyMode} deleting=${live.stunden.length}',
    );
    await model.withSuppressedSanityChecks(() async {
      for (final s in [...live.stunden]) {
        if (partnerIds.contains(s.id)) continue;
        await model.deleteStunde(s);
      }
      for (final p in session.partners) {
        final latest = model.stundeById(p.id!);
        if (latest == null) continue;
        if (session.copyMode) {
          await model.copyStundeToCell(latest, cellKey);
        } else {
          await model.moveStundeToCell(latest, cellKey);
        }
      }
    });
  }

  /// Anchor-aware swap. `srcKey` is built from the session's source anchor
  /// (klasse / lehrer / raum kind of the cell the drag started from) and
  /// the source stunde's day/slot. Phase 1: target stunden move to srcKey
  /// under the uniform rule (their source-kind field is overwritten, all
  /// other fields stay). Phase 2: source partners move to cellKey, same
  /// rule. The two phases stay sequential — running them in parallel
  /// would briefly place src and dst docs at the same cell, which the
  /// unique-teacher-per-cell invariant rejects; within each phase the
  /// per-stunde writes are independent docs and run concurrently.
  Future<void> _swap() async {
    return model.withSuppressedSanityChecks(() async {
      final src = session.stunde;
      final srcKey = CellKey.of(session.sourceAnchor, src.day, src.slot);
      final live = [...model.cellAt(cellKey).value.stunden];
      _wallLog.info(
        'stripe.swap: src=${shortId(src.id)} '
        'srcAnchor=${session.sourceAnchor} '
        'partners=${session.partners.length} ↔ '
        'dst ${cellKey.anchor} d=${cellKey.day} s=${cellKey.slot} '
        'dstStunden=${live.length}',
      );
      await Future.wait([
        for (final s in live)
          if (model.stundeById(s.id!) case final latest?)
            model.moveStundeToCell(latest, srcKey),
      ]);
      await Future.wait([
        for (final p in session.partners)
          if (model.stundeById(p.id!) case final latest?)
            model.moveStundeToCell(latest, cellKey),
      ]);
    });
  }

  /// Klasse-only by gate ([_canPair]). The uniform rule with a
  /// [KlasseAnchor] target sets `klasseId` and `day`/`slot` while
  /// preserving the source's teacher / room — exactly the multi-teacher
  /// "add as another" semantic.
  Future<void> _pair() async {
    if (session.isFromSidebar) {
      if (session.preplanPaired) {
        await acceptPreplanPaired(model, cellKey, session.sidebarCreateMembers);
        return;
      }
      // Sidebar als-N+1: just append a fresh stunde for the dragged
      // teacher. The unique-teacher-per-cell invariant is guarded by
      // [_canPair]'s `groupCanAddAsExtras` check above — the stripe is
      // hidden when this teacher already occupies the target.
      _wallLog.info(
        'stripe.pair (sidebar): ${session.sidebarCreateMembers.length} member(s) '
        '→ ${cellKey.anchor} d=${cellKey.day} s=${cellKey.slot}',
      );
      // Append each member whose teacher isn't already in the cell (the
      // unique-teacher-per-cell invariant; the stripe gate guards the first
      // member, this guards the rest of a combined blueprint).
      final present = {
        for (final s in model.cellAt(cellKey).value.stunden) s.teacherId,
      };
      await model.withSuppressedSanityChecks(() async {
        for (final m in session.sidebarCreateMembers) {
          if (present.contains(m.teacherId)) continue;
          await model.assign(
            klasseId: cellKey.klasseId,
            day: cellKey.day,
            slot: cellKey.slot,
            teacherId: m.teacherId,
            fachId: m.fachId,
            raumId: m.raumId,
            attributeIds: m.attributeIds,
          );
        }
      });
      return;
    }
    _wallLog.info(
      'stripe.pair: src=${shortId(session.stunde.id)} '
      'partners=${session.partners.length} → '
      '${cellKey.anchor} d=${cellKey.day} s=${cellKey.slot} '
      'copy=${session.copyMode}',
    );
    await model.withSuppressedSanityChecks(() async {
      for (final p in session.partners) {
        final latest = model.stundeById(p.id!);
        if (latest == null) continue;
        if (session.copyMode) {
          await model.copyStundeToCell(latest, cellKey);
        } else {
          await model.moveStundeToCell(latest, cellKey);
        }
      }
    });
  }
}

/// One row in a [_DropAffordance] — the visible icon badge and its handler.
class _DropActionSpec {
  const _DropActionSpec({
    required this.label,
    required this.icon,
    required this.color,
    required this.op,
    required this.onAccept,
    this.conflict = (teacher: false, room: false),
  });

  /// One-word German label rendered under the active badge ("ersetzen",
  /// "tauschen", "als 2.", optionally followed by "(Kopie)").
  final String label;
  final IconData icon;

  /// Accent colour used for the active badge bg + label tint.
  final Color color;

  /// Which [DropOp] this stripe commits — drives the per-stripe conflict
  /// prediction used for both the badge tint and the per-stripe
  /// partner-flash on settled Plättchen at the same slot.
  final DropOp op;

  /// Result of [predictDropConflict] for this stripe's [op] at the target
  /// cell. Pre-computed by the parent stripes widget so the badge can tint
  /// red (and surface kind icons) when the specific stripe would cause a
  /// cross-klasse teacher / room collision after drop.
  final ({bool teacher, bool room}) conflict;

  final Future<void> Function() onAccept;
}

/// Stack of [actions.length] invisible drop zones (full cell height, equal
/// horizontal width) overlaid by a small icon strip positioned *above* the
/// cell. As the drag pointer moves between zones, the corresponding badge
/// fills with the action's accent colour and shows its label below — so the
/// user can see *what* will happen on release without the dragged plättchen
/// feedback ever occluding the affordance.
///
/// The strip floats with `top: -28` so it sits in the row above the cell
/// boundary, well clear of the cell-centered drag-feedback card (the top body
/// row instead anchors it bottom-inside the cell — see [placeStripBelow]); it
/// is wrapped in [IgnorePointer] so it never steals pointer events from the
/// zones beneath. The badge strip is hidden until the pointer enters at
/// least one zone, so only the cell currently being hovered shows its
/// affordance — matching the prior `_HoverGatedStripes` UX without nesting
/// a second DragTarget around the whole thing (the nesting was the source
/// of the lost-events bug where neither highlight nor accept fired).
class _DropAffordance extends StatefulWidget {
  const _DropAffordance({
    required this.expectedStundeId,
    required this.actions,
    this.onHoverIndexChanged,
    this.placeStripBelow = false,
    this.dwellDelay,
    this.onDwell,
    this.zonesDisabled,
  });

  /// Stunde id of the active drag — guards the DragTarget acceptors so an
  /// unrelated draggable (e.g. coupled-source) doesn't fire these handlers.
  final String expectedStundeId;
  final List<_DropActionSpec> actions;

  /// When both [dwellDelay] and [onDwell] are set, [onDwell] fires once with
  /// the affordance's global rect after the drag pointer has stayed inside
  /// any zone for [dwellDelay] — used by the split-mode member-zoom overlay
  /// on multi-teacher cells. Re-arms after the pointer leaves and re-enters.
  final Duration? dwellDelay;
  final void Function(Rect globalRect)? onDwell;

  /// Event-time gate: while it returns true the zones reject/ignore the drag
  /// (no highlight, no publish, no accept) **without any rebuild** — used
  /// while the member-zoom overlay covers this cell so the whole-cell ops
  /// beneath it can't fire; re-enabling needs no rebuild either. Also guards
  /// the accept path against Flutter delivering a release to a zone that was
  /// entered *before* the gate flipped (the avatar caches its active target).
  final bool Function()? zonesDisabled;

  /// When true, the icon strip anchors at the BOTTOM *inside* the cell instead
  /// of floating in the gutter above it. Used for the top body row (slot 1),
  /// whose `top: -28` strip would otherwise be drawn behind the pinned header
  /// row. Floating it *below* the cell isn't enough — the next row paints over
  /// it — so it sits inside its own bounds, on top of its own content (#15).
  final bool placeStripBelow;

  /// Fires whenever the hovered stripe index changes — including stripe ↔
  /// stripe transitions and the final stripe → none clear. Wired from
  /// [_DropStripes] / [_CollapsedDropStripes] so the partner-flash on
  /// settled Plättchen narrows to the *specific* stripe under the pointer
  /// (instead of the cell-level AND). Callers translate `null` to a
  /// notifier clear and a non-null index to a per-op publish (see
  /// [publishHoveredDropTarget]).
  final void Function(int? index)? onHoverIndexChanged;

  @override
  State<_DropAffordance> createState() => _DropAffordanceState();
}

class _DropAffordanceState extends State<_DropAffordance> {
  /// Index into [_DropAffordance.actions] of the zone the drag pointer is
  /// currently over; `null` between zones / before first move. Held on a
  /// notifier so per-pointer-move updates only rebuild the small icon row,
  /// not the entire affordance tree (which would tear down and re-mount
  /// the inner DragTargets and miss drop events).
  final ValueNotifier<int?> _hoveredIndex = ValueNotifier(null);

  int? _lastIndex;

  /// Armed on the first zone entry, canceled when the pointer leaves all
  /// zones (or the widget loses its dwell config). Fires [_fireDwell] once.
  Timer? _dwellTimer;

  @override
  void initState() {
    super.initState();
    _hoveredIndex.addListener(_onHoverIndexChanged);
  }

  @override
  void didUpdateWidget(covariant _DropAffordance old) {
    super.didUpdateWidget(old);
    if (widget.onDwell == null || widget.dwellDelay == null) {
      _dwellTimer?.cancel();
      _dwellTimer = null;
    }
  }

  void _onHoverIndexChanged() {
    final i = _hoveredIndex.value;
    if (i == _lastIndex) return;
    final was = _lastIndex;
    _lastIndex = i;
    widget.onHoverIndexChanged?.call(i);
    // Dwell: arm on entering the first zone; moving between zones keeps the
    // timer running (still inside the cell — the deferred `_maybeClear`
    // guarantees no transient null between zones); leaving all zones cancels.
    if (widget.onDwell != null && widget.dwellDelay != null) {
      if (was == null && i != null) {
        _dwellTimer?.cancel();
        _dwellTimer = Timer(widget.dwellDelay!, _fireDwell);
      } else if (i == null) {
        _dwellTimer?.cancel();
        _dwellTimer = null;
      }
    }
  }

  void _fireDwell() {
    _dwellTimer = null;
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    // The overlay takes over — drop the local zone highlight (which also
    // clears the published hovered-drop-target) so the strip doesn't linger
    // beneath it.
    _hoveredIndex.value = null;
    widget.onDwell?.call(rect);
  }

  @override
  void dispose() {
    _dwellTimer?.cancel();
    _hoveredIndex.removeListener(_onHoverIndexChanged);
    if (_lastIndex != null) {
      // Fire one final "no longer hovering" so subscribers can clear.
      widget.onHoverIndexChanged?.call(null);
    }
    _hoveredIndex.dispose();
    super.dispose();
  }

  bool get _zonesDisabled => widget.zonesDisabled?.call() ?? false;

  void _setHovered(int i) {
    if (_hoveredIndex.value != i) _hoveredIndex.value = i;
  }

  /// Pointer left zone [i]. Defer the clear to the next frame so a sibling
  /// zone's `onWillAccept`/`onMove` (firing in the *same* drag-avatar
  /// update for an across-boundary move) can overwrite [_hoveredIndex]
  /// first. The post-frame guard checks the value is *still* [i] before
  /// clearing — if the pointer moved to another zone, that zone's index
  /// already won.
  void _maybeClear(int i) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_hoveredIndex.value == i) _hoveredIndex.value = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final actions = widget.actions;
    if (actions.isEmpty) return const SizedBox.expand();
    final primary = Theme.of(context).colorScheme.primary;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        // Drop-zone marker — primary-tinted background + primary border
        // that fills the affordance's bounds whenever any stripe is
        // hovered. Matches the empty-cell drop visual byte-for-byte
        // (same tint alpha + border width) so the user gets the same
        // "this is where it lands" feedback regardless of whether the
        // target cell happens to be empty or occupied. For collapsed-
        // source overlays the affordance is inside a 2× OverflowBox, so
        // this marker naturally spans both cells of the combined drop
        // zone; for single sources it fills the one cell.
        //
        // Always built into the tree (alpha 0 when no zone is hovered) so
        // the depth of the nested DragTargets stays stable. IgnorePointer
        // so it doesn't intercept drag events from the DragTargets above.
        Positioned.fill(
          child: IgnorePointer(
            child: ValueListenableBuilder<int?>(
              valueListenable: _hoveredIndex,
              builder: (_, hovered, _) {
                final active = hovered != null;
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  curve: Curves.easeOut,
                  decoration: BoxDecoration(
                    color: active
                        ? primary.withValues(alpha: 0.12)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: active ? primary : Colors.transparent,
                      width: 1.5,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        // Invisible drop zones — full cell height, equal width. `onWillAccept`
        // doubles as the entry hook (set [_hoveredIndex] immediately on enter
        // so the badge highlights *before* the next pointer-move tick); the
        // ColoredBox(transparent) child is here so hit-testing reliably picks
        // up the zone even with no painted content. An empty SizedBox does
        // sometimes hit-test (via the DragTarget's `MetaData(translucent)`
        // wrapper) but the transparent box is the predictable choice.
        Row(
          children: [
            for (var i = 0; i < actions.length; i++)
              Expanded(
                child: DragTarget<Stunde>(
                  onWillAcceptWithDetails: (d) {
                    if (_zonesDisabled) return false;
                    final ok = d.data.id == widget.expectedStundeId;
                    if (ok) _setHovered(i);
                    return ok;
                  },
                  onMove: (_) {
                    // Zones can be disabled mid-hover (member-zoom overlay
                    // opened); Flutter keeps delivering onMove to targets
                    // entered before the flip, so re-check per event and
                    // drop the highlight instead of re-arming it.
                    if (_zonesDisabled) {
                      if (_hoveredIndex.value != null) {
                        _hoveredIndex.value = null;
                      }
                      return;
                    }
                    _setHovered(i);
                  },
                  onLeave: (_) => _maybeClear(i),
                  onAcceptWithDetails: (_) {
                    if (_zonesDisabled) return;
                    actions[i].onAccept();
                  },
                  // SizedBox.expand forces the zone to fill its Expanded
                  // slot (otherwise `_RenderColoredBox` with no child sizes
                  // to constraints.smallest = zero height inside a Row, and
                  // the DragTarget's MetaData is never hit-tested). The
                  // inner ColoredBox(opaque-on-transparent) gives the
                  // zone a reliable hit-target without painting anything.
                  builder: (_, _, _) => const SizedBox.expand(
                    child: ColoredBox(color: Color(0x00000000)),
                  ),
                ),
              ),
          ],
        ),
        // Icon strip. Normal rows float it in the gutter ABOVE the cell
        // (top:-28): that gutter belongs to the previous row, which paints
        // *before* this cell, so the strip lands on top and stays readable.
        // The top row (placeStripBelow) has no usable gutter — above is the
        // pinned header (painted on top → occludes) and floating *below* the
        // cell lands in the next row, which paints *after* this cell and
        // occludes the strip just the same. So anchor it at the BOTTOM *inside*
        // the cell's own bounds: painted on top of its own content, clear of
        // the header, and never hidden by a neighbour. (#15)
        // Hidden until at least one zone has been entered, so other cells
        // stay quiet.
        Positioned(
          top: widget.placeStripBelow ? null : -28,
          bottom: widget.placeStripBelow ? 2 : null,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: ValueListenableBuilder<int?>(
              valueListenable: _hoveredIndex,
              builder: (_, hovered, _) {
                if (hovered == null) return const SizedBox.shrink();
                return Row(
                  children: [
                    for (var i = 0; i < actions.length; i++)
                      Expanded(
                        child: _DropIconBadge(
                          action: actions[i],
                          active: hovered == i,
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// Small circular icon badge sat at the top edge of a cell — neutral white
/// chip by default, fills with [_DropActionSpec.color] when its zone is
/// under the drag pointer. The active badge also surfaces its label as a
/// tiny chip below the icon so the user can read what they're about to
/// commit to.
///
/// When [action.conflict] reports a teacher or room collision for this
/// stripe's [DropOp], the chip swaps its accent for [kConflictColor]
/// (active = red chip + white icon; inactive = white chip + red icon),
/// and a tiny `person` / `meeting_room` overlay names *which* axis is
/// colliding — same iconography as the in-cell `_ConflictKindIcons`.
class _DropIconBadge extends StatelessWidget {
  const _DropIconBadge({required this.action, required this.active});

  final _DropActionSpec action;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final hasConflict = action.conflict.teacher || action.conflict.room;
    final chipColor = hasConflict
        ? (active ? kConflictColor : Colors.white.withValues(alpha: 0.92))
        : (active ? action.color : Colors.white.withValues(alpha: 0.92));
    final iconColor = hasConflict
        ? (active ? Colors.white : kConflictColor)
        : (active ? Colors.white : Colors.black87);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              curve: Curves.easeOut,
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: chipColor,
                shape: BoxShape.circle,
                border: hasConflict && !active
                    ? Border.all(color: kConflictColor, width: 1.5)
                    : null,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: active ? 0.35 : 0.22,
                    ),
                    blurRadius: active ? 5 : 3,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: Icon(action.icon, size: 14, color: iconColor),
            ),
            // Conflict-kind overlays. Tiny chips at top-right / bottom-right
            // of the badge so the user can see *which* axis collides for
            // this specific stripe before committing.
            if (action.conflict.teacher)
              const Positioned(
                top: -3,
                right: -3,
                child: _StripeKindChip(icon: Icons.person),
              ),
            if (action.conflict.room)
              const Positioned(
                bottom: -3,
                right: -3,
                child: _StripeKindChip(icon: Icons.meeting_room),
              ),
          ],
        ),
        if (active) ...[
          const SizedBox(height: 2),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              action.label,
              style: const TextStyle(
                fontSize: 9,
                color: Colors.white,
                fontWeight: FontWeight.w600,
                height: 1.0,
              ),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ],
    );
  }
}

/// Tiny round chip overlay on a [_DropIconBadge] — names the conflict kind
/// (teacher / room) when the stripe's [DropOp] would cross-klasse-collide
/// after commit. Same icon shapes as the in-cell `_ConflictKindIcons` so
/// the conflict language is uniform across cell surfaces.
class _StripeKindChip extends StatelessWidget {
  const _StripeKindChip({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: kConflictColor,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 2,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Icon(icon, size: 9, color: Colors.white),
      ),
    );
  }
}

/// Sentinel wrapper so a null Fach is distinguishable from a cancelled menu.
class _FachPick {
  const _FachPick(this.fachId);
  final String? fachId;
}

/// Two-slot drop overlay used for every drop of a combined (collapsed-pair)
/// source onto an odd-slot anchor, plus the solo-source case where the target
/// is itself a collapsed pair. Stripe visibility is determined by source kind
/// and the [isCollapsedTarget] flag set by the parent cell:
///
/// | Source     | Target      | Stripes                          |
/// |------------|-------------|----------------------------------|
/// | combined   | collapsed   | ersetzen + tauschen + als 2.     |
/// | combined   | partial     | ersetzen + tauschen              |
/// | solo       | collapsed   | ersetzen + als 2.                |
///
/// Stripes span the N×_cellHeight target span (N = `session.sourceSlotCount`).
/// Single-slot anchor cells (`_OccupiedCell`, `_EmptyCell`) wrap this widget
/// in an `OverflowBox` of `collapsedRunOverlayHeight(N)` so it bleeds into
/// the slots below; a multi-slot `_PlaettchenCell` gives it the full N×
/// height directly.
///
/// "Als 2." is hidden unless the target's two slots form a coherent collapsed
/// pair. "Tauschen" is hidden in copy mode (a swap-copy has no clean semantic)
/// and for solo sources (1â†”2 cardinality). The asymmetric variant of
/// [_swapSingleSlot] handles partial targets by moving source partners into
/// empty target positions and vice versa.
class _CollapsedDropStripes extends StatelessWidget {
  const _CollapsedDropStripes({
    required this.model,
    required this.run,
    required this.session,
    required this.isCollapsedTarget,
    required this.ui,
  });

  final TimetableDataModel model;
  final CellRun run;
  final DragSession session;

  /// True iff the two target slots together form a collapsed pair (matching
  /// content). Drives the als-2. stripe â€” adding a second teacher only makes
  /// sense onto a coherent pair-shaped target.
  final bool isCollapsedTarget;

  /// Owner of the wall's [_WallUiState.hoveredDropTarget] — see the matching
  /// field on [_DropStripes] for the partner-flash story.
  final _WallUiState ui;

  /// "Als 2." appends the source teacher(s) to **every** covered target slot,
  /// so it's withheld unless no source-partner teacher already occupies any of
  /// those slots — otherwise the add would double a teacher in the cell
  /// (violating unique-teacher-per-cell). Mirrors the single-slot
  /// [_DropStripes._canPair] gate; collapsed pairs share one teacher across
  /// both slots, so checking every run key against the full partner set is
  /// equivalent and safely errs toward hiding.
  bool get _showAls2 =>
      isCollapsedTarget &&
      !_foreignCoupled &&
      run.keys.every((k) => groupCanAddAsExtras(model, session, k));

  bool get _showSwap =>
      !session.copyMode && session.isMultiSlotSource && !_foreignCoupled;

  /// Any covered slot holding a coupled non-partner Stunde blocks every op:
  /// replace/swap would break its cross-class pair, and "als 2." would make
  /// the slot multi-teacher on a coupled slot (forbidden — coupling and
  /// multi-teacher slots are mutually exclusive). (Collapsed runs can't
  /// actually contain coupled stunden, so this is defensive.)
  bool get _foreignCoupled => run.keys.any(
        (k) => targetHasForeignCoupledStunde(model, session, k),
      );

  @override
  Widget build(BuildContext context) {
    // Match the source Draggable's `data`, not the hit-tested anchor —
    // see [DragSession.dragDataId].
    final expectedId = session.dragDataId!;
    final handler = _CollapsedPairDropHandler(
      model: model,
      run: run,
      session: session,
    );
    final cellKey = CellKey.of(
      KlasseAnchor(run.klasseId),
      run.day,
      run.fromSlot,
    );
    final swapConflict = predictDropConflict(
      model: model,
      session: session,
      target: cellKey,
      op: DropOp.swap,
    );
    final replaceConflict = predictDropConflict(
      model: model,
      session: session,
      target: cellKey,
      op: DropOp.replace,
    );
    final pairConflict = predictDropConflict(
      model: model,
      session: session,
      target: cellKey,
      op: DropOp.pair,
    );
    final actions = <_DropActionSpec>[
      if (_showSwap)
        _DropActionSpec(
          label: 'tauschen',
          icon: Icons.sync_alt,
          color: Colors.blue,
          op: DropOp.swap,
          conflict: swapConflict,
          onAccept: handler.swap,
        ),
      if (!_foreignCoupled)
        _DropActionSpec(
          label: session.copyMode ? 'ersetzen (Kopie)' : 'ersetzen',
          icon: Icons.swap_horizontal_circle_outlined,
          color: Colors.orange,
          op: DropOp.replace,
          conflict: replaceConflict,
          onAccept: handler.replace,
        ),
      if (_showAls2)
        _DropActionSpec(
          label: session.copyMode ? 'als 2. (Kopie)' : 'als 2.',
          icon: Icons.add_circle_outline,
          color: Colors.green,
          op: DropOp.pair,
          conflict: pairConflict,
          onAccept: handler.pair,
        ),
    ];
    return _DropAffordance(
      expectedStundeId: expectedId,
      placeStripBelow: cellKey.slot == 1,
      onHoverIndexChanged: (i) {
        if (i == null) {
          clearHoveredDropTargetIfMatches(
            notifier: ui.hoveredDropTarget,
            cellKey: cellKey,
          );
        } else {
          publishHoveredDropTarget(
            notifier: ui.hoveredDropTarget,
            model: model,
            cellKey: cellKey,
            session: session,
            op: actions[i].op,
          );
        }
      },
      actions: actions,
    );
  }
}

/// Pure (widget-free) drop logic for the three collapsed-pair stripes.
/// Owning these handlers off the widget keeps drop semantics testable and
/// independent of Flutter's lifecycle: a regression in `replace` / `pair` /
/// `swap` is now a single-class diff.
class _CollapsedPairDropHandler {
  _CollapsedPairDropHandler({
    required this.model,
    required this.run,
    required this.session,
  });

  final TimetableDataModel model;
  final CellRun run;
  final DragSession session;

  Future<void> replace() async {
    // Delete all non-partner stunden in every covered slot first, reading
    // live state. For an N-slot run this iterates `run.keys`; for today's
    // 2-slot runs it visits odd + even.
    final partnerIds = {for (final p in session.partners) p.id};
    final liveStates = [for (final k in run.keys) model.cellAt(k).value];
    _wallLog.info(
      'collapsedStripe.replace: src=${shortId(session.stunde.id)} '
      'collapsedSrc=${session.isMultiSlotSource} '
      '→ ${shortId(run.klasseId)} d=${run.day} s=${run.slots.join('+')} '
      'copy=${session.copyMode} '
      'deletingPerSlot=${[for (final st in liveStates) st.stunden.length]}',
    );
    // Whole gesture in one bracket: the delete + move are a single user
    // action, so they share one sanity-suppression window *and* one undo
    // entry (otherwise each delete and the move would undo separately).
    await model.withSuppressedSanityChecks(() async {
      for (final st in liveStates) {
        for (final s in st.stunden) {
          if (!partnerIds.contains(s.id)) await model.deleteStunde(s);
        }
      }
      if (session.isMultiSlotSource) {
        await movePartnersBy(model, session, run.fromKey);
      } else {
        await writeSourceToRunSlots(model, session, run.keys);
      }
    });
  }

  Future<void> pair() async {
    _wallLog.info(
      'collapsedStripe.pair: src=${shortId(session.stunde.id)} '
      'collapsedSrc=${session.isMultiSlotSource} '
      '→ ${shortId(run.klasseId)} d=${run.day} s=${run.slots.join('+')} '
      'copy=${session.copyMode}',
    );
    if (session.isMultiSlotSource) {
      await model.withSuppressedSanityChecks(
        () => movePartnersBy(model, session, run.fromKey),
      );
    } else {
      await writeSourceToRunSlots(model, session, run.keys);
    }
  }

  /// Collapsed source ↔ target swap. Calls [swapSingleSlot] once per slot
  /// in the run (paired by position). Each `swapSingleSlot` write pair
  /// leaves a transient duplicate cell position (target moved into
  /// source's old slot before source moves out), so the whole sequence
  /// runs inside [TimetableDataModel.withSuppressedSanityChecks] —
  /// otherwise the per-batch sanity check scheduled by the first move
  /// would trip on the intermediate state. Solo-source swap is not
  /// supported (the stripe is hidden via `_showSwap` on
  /// [_CollapsedDropStripes]).
  Future<void> swap() async {
    if (!session.isMultiSlotSource) return;
    final anchor = session.stunde;
    final srcKeys = [
      for (var i = 0; i < run.slots.length; i++)
        CellKey(anchor.klasseId, anchor.day, anchor.slot + i),
    ];
    _wallLog.info(
      'collapsedStripe.swap: src ${shortId(anchor.klasseId)} '
      'd=${anchor.day} s=${[for (final k in srcKeys) k.slot].join('+')} ↔ '
      'dst ${shortId(run.klasseId)} d=${run.day} '
      's=${run.slots.join('+')}',
    );
    await model.withSuppressedSanityChecks(() async {
      for (var i = 0; i < run.keys.length; i++) {
        await swapSingleSlot(model, session, srcKeys[i], run.keys[i]);
      }
    });
  }
}

/// Replace + swap drop stripes for a **full coupled** drag landing on
/// destinations where at least one slot is occupied (gated by
/// `CoupledDropMode.replaceSwap`). Rendered on the hovered cell — the dragged
/// member's own destination — but the chosen action fans out across *every*
/// partner's destination via [coupledReplace] / [coupledSwap].
///
/// "Als 2." is intentionally absent: adding a couple as an extra teacher is
/// not supported (would need a pair/run in the target handled as one unit —
/// see CLAUDE.md). Conflict tinting is omitted for now; the cell-level outline
/// still reflects the couple's same-slot validity.
class _CoupledDropStripes extends StatelessWidget {
  const _CoupledDropStripes({
    required this.model,
    required this.cellKey,
    required this.session,
    required this.ui,
  });

  final TimetableDataModel model;

  /// The hovered cell = the dragged member's destination. [coupledReplace] /
  /// [coupledSwap] derive every partner's destination from it.
  final CellKey cellKey;
  final DragSession session;
  final _WallUiState ui;

  @override
  Widget build(BuildContext context) {
    // Per-stripe conflict prediction across *all* coupled destinations (the
    // dedicated coupled branch of [predictDropConflict] simulates every partner
    // at its own klasse) so the stripe tints red + the partner-flash lights up
    // the colliding settled plättchen — consistent with single-cell drops.
    final swapConflict = predictDropConflict(
      model: model,
      session: session,
      target: cellKey,
      op: DropOp.swap,
    );
    final replaceConflict = predictDropConflict(
      model: model,
      session: session,
      target: cellKey,
      op: DropOp.replace,
    );
    final actions = <_DropActionSpec>[
      _DropActionSpec(
        label: 'tauschen',
        icon: Icons.sync_alt,
        color: Colors.blue,
        op: DropOp.swap,
        conflict: swapConflict,
        onAccept: () => coupledSwap(model, session, cellKey),
      ),
      _DropActionSpec(
        label: 'ersetzen',
        icon: Icons.swap_horizontal_circle_outlined,
        color: Colors.orange,
        op: DropOp.replace,
        conflict: replaceConflict,
        onAccept: () => coupledReplace(model, session, cellKey),
      ),
    ];
    return _DropAffordance(
      expectedStundeId: session.dragDataId!,
      placeStripBelow: cellKey.slot == 1,
      onHoverIndexChanged: (i) {
        if (i == null) {
          clearHoveredDropTargetIfMatches(
            notifier: ui.hoveredDropTarget,
            cellKey: cellKey,
          );
        } else {
          publishHoveredDropTarget(
            notifier: ui.hoveredDropTarget,
            model: model,
            cellKey: cellKey,
            session: session,
            op: actions[i].op,
          );
        }
      },
      actions: actions,
    );
  }
}

/// Shared stub listenable for a null Fach (used when `stunde.fachId == null`).
final ValueNotifier<Fach?> _nullFach = ValueNotifier<Fach?>(null);

/// Shared stub listenable for a null Raum (used when no room applies).
final ValueNotifier<Raum?> _nullRaum = ValueNotifier<Raum?>(null);

/// Shared stub listenable for "no room conflict" (used when stunde has no id).
final ValueNotifier<bool> _nullConflict = ValueNotifier<bool>(false);

