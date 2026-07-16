part of 'wall_screen.dart';

/// Dwell threshold before a hovered multi-teacher cell "zooms its members out
/// of the wall" during a split-mode drag (THEMENSPEICHER: "when hovering 2
/// seconds"). One shared constant so the drop affordance and tests agree.
const Duration kMemberZoomDwell = Duration(seconds: 2);

/// Request published by a multi-teacher cell's drop affordance after the
/// split-mode hover dwell: "zoom my members out of the wall so the drag can
/// replace/swap ONE of them". Consumed by [_MemberZoomOverlayHost].
class _MemberZoomRequest {
  const _MemberZoomRequest({
    required this.cellKey,
    required this.members,
    required this.cellRect,
    required this.session,
  });

  final CellKey cellKey;

  /// Cell content snapshot at dwell time, in render order (the same order the
  /// settled Plättchen row draws its per-teacher bodies), so each card starts
  /// its zoom from the member's own on-screen strip. Accept handlers re-read
  /// live state by id ([splitMemberReplace] / [splitMemberSwap]), so a stale
  /// snapshot degrades to a logged no-op, never a wrong write.
  final List<Stunde> members;

  /// Global rect of the hovered cell (already includes the wall scale).
  final Rect cellRect;

  final DragSession session;
}

/// Mounts/removes the [_MemberZoomOverlay] OverlayEntry in response to
/// [_WallUiState.memberZoom]. Rendering happens entirely inside the app
/// [Overlay] — zero wall rebuilds and no per-cell subscriptions (the wall's
/// own drop zones disable themselves via the event-time
/// [_DropAffordance.zonesDisabled] check while the overlay is up). The
/// overlay must live in the global Overlay rather than the cell's Stack:
/// cards spread into neighbouring columns, which paint *after* this cell and
/// would cover any in-cell OverflowBox (same reason the stripe icon strip
/// floats into the previous row).
class _MemberZoomOverlayHost extends StatefulWidget {
  const _MemberZoomOverlayHost({required this.model, required this.ui});

  final TimetableDataModel model;
  final _WallUiState ui;

  @override
  State<_MemberZoomOverlayHost> createState() => _MemberZoomOverlayHostState();
}

class _MemberZoomOverlayHostState extends State<_MemberZoomOverlayHost> {
  OverlayEntry? _entry;
  _MemberZoomRequest? _shown;

  @override
  void initState() {
    super.initState();
    widget.ui.memberZoom.addListener(_sync);
  }

  @override
  void didUpdateWidget(covariant _MemberZoomOverlayHost old) {
    super.didUpdateWidget(old);
    if (!identical(old.ui.memberZoom, widget.ui.memberZoom)) {
      old.ui.memberZoom.removeListener(_sync);
      widget.ui.memberZoom.addListener(_sync);
    }
  }

  @override
  void dispose() {
    widget.ui.memberZoom.removeListener(_sync);
    _removeEntry();
    super.dispose();
  }

  void _sync() {
    if (!mounted) return;
    final req = widget.ui.memberZoom.value;
    if (identical(req, _shown)) return;
    _removeEntry();
    _shown = req;
    if (req == null) return;
    final entry = OverlayEntry(
      builder: (_) => _MemberZoomOverlay(
        model: widget.model,
        ui: widget.ui,
        request: req,
        onDismissed: () {
          // Clearing the notifier removes the entry via [_sync] and re-arms
          // the cell's own drop zones (they gate on this value per event).
          if (identical(widget.ui.memberZoom.value, req)) {
            widget.ui.memberZoom.value = null;
          }
        },
      ),
    );
    _entry = entry;
    Overlay.of(context).insert(entry);
  }

  void _removeEntry() {
    _entry?.remove();
    _entry = null;
    _shown = null;
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// The zoomed-out member row itself: one card per member of the target
/// multi-teacher cell, spread horizontally and centered on the cell (clamped
/// into the screen, so edge-column cells push their cards inward instead of
/// off-screen), each card carrying a **tauschen** and an **ersetzen** drop
/// zone that operates on just that member. Cards animate out of the member's
/// own strip inside the cell (transform-only — laid out once at final size,
/// so the zoom costs paint, not layout). Leaving the whole zone plays the
/// reverse zoom ("reintegrate") before removal; drag-end or a committed drop
/// removes immediately.
class _MemberZoomOverlay extends StatefulWidget {
  const _MemberZoomOverlay({
    required this.model,
    required this.ui,
    required this.request,
    required this.onDismissed,
  });

  final TimetableDataModel model;
  final _WallUiState ui;
  final _MemberZoomRequest request;

  /// Invoked exactly once when the overlay is done (exit animation finished,
  /// drop committed, or drag ended). The host clears the request notifier,
  /// which removes the entry.
  final VoidCallback onDismissed;

  @override
  State<_MemberZoomOverlay> createState() => _MemberZoomOverlayState();
}

class _MemberZoomOverlayState extends State<_MemberZoomOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    reverseDuration: const Duration(milliseconds: 200),
  );
  late final CurvedAnimation _anim = CurvedAnimation(
    parent: _ctrl,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  bool _closing = false;

  /// Dismissal region (global coords), refreshed each build. Region exit is
  /// detected ONLY by checking drag pointer positions against this rect (see
  /// [_onGlobalPointer]) — the backdrop DragTarget's `onLeave` is unusable
  /// for it twice over: (a) a target only fires `onLeave` after it was
  /// *entered*, and a pointer that rests while the overlay opens and leaves
  /// in one fast move never enters it; (b) Flutter's drag avatar re-fires
  /// didLeave on every entered target whenever the hit-tested target list
  /// changes, so merely crossing between the member cards would fire a
  /// spurious backdrop-leave and close the overlay mid-choice.
  Rect? _region;

  @override
  void initState() {
    super.initState();
    _ctrl.forward();
    widget.ui.dragSession.addListener(_onSessionChanged);
    // Global route: sees every pointer event regardless of hit-testing (the
    // drag owns the pointer, so an ordinary Listener here would get nothing).
    // Registered only while the overlay exists.
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onGlobalPointer);
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onGlobalPointer);
    widget.ui.dragSession.removeListener(_onSessionChanged);
    clearHoveredDropTargetIfMatches(
      notifier: widget.ui.hoveredDropTarget,
      cellKey: widget.request.cellKey,
    );
    _anim.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _onGlobalPointer(PointerEvent event) {
    if (_closing) return;
    if (event is! PointerMoveEvent) return;
    final region = _region;
    if (region != null && !region.contains(event.position)) _reintegrate();
  }

  /// Drag finished (dropped on a card zone, elsewhere, or canceled) — the
  /// zoomed cards have nothing left to offer; dismiss immediately. The
  /// reverse "reintegrate" zoom is reserved for leaving the zone mid-drag.
  void _onSessionChanged() {
    if (widget.ui.dragSession.value == null) _dismiss();
  }

  void _dismiss() {
    if (_closing) return;
    _closing = true;
    widget.onDismissed();
  }

  /// Pointer left the whole zone mid-drag → reverse the zoom (the items are
  /// "reintegrated into the wall"), then remove.
  void _reintegrate() {
    if (_closing) return;
    _closing = true;
    _ctrl.reverse().whenCompleteOrCancel(widget.onDismissed);
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    final ui = widget.ui;
    final req = widget.request;
    final session = req.session;
    final cellKey = req.cellKey;
    final screen = MediaQuery.sizeOf(context);
    final n = req.members.length;
    final cell = req.cellRect;

    // ── Geometry ─────────────────────────────────────────────────────────
    // Final card row centered on the cell, clamped into the screen. Border
    // columns therefore get their cards pushed inward (never clipped off
    // the left/right edge); if even the shrunken row can't fit (tiny
    // window), cards shrink to fit before clamping.
    const gap = 12.0;
    const margin = 8.0;
    var cardW = (cell.width * 1.5).clamp(150.0, 220.0).toDouble();
    final cardH = (cell.height * 1.6).clamp(96.0, 132.0).toDouble();
    final maxRowW = screen.width - 2 * margin;
    if (n * cardW + (n - 1) * gap > maxRowW) {
      cardW = ((maxRowW - (n - 1) * gap) / n).clamp(60.0, 220.0).toDouble();
    }
    final rowW = n * cardW + (n - 1) * gap;
    final left0 = (cell.center.dx - rowW / 2)
        .clamp(margin, max(margin, screen.width - margin - rowW))
        .toDouble();
    final top = (cell.center.dy - cardH / 2)
        .clamp(margin, max(margin, screen.height - margin - cardH))
        .toDouble();
    final endRects = [
      for (var i = 0; i < n; i++)
        Rect.fromLTWH(left0 + i * (cardW + gap), top, cardW, cardH),
    ];
    // Each card zooms out of its member's own strip inside the cell (the
    // settled row renders one Expanded body per teacher, left → right).
    final startRects = [
      for (var i = 0; i < n; i++)
        Rect.fromLTWH(
          cell.left + i * cell.width / n,
          cell.top,
          cell.width / n,
          cell.height,
        ),
    ];
    var region = cell;
    for (final r in endRects) {
      region = region.expandToInclude(r);
    }
    region = region.inflate(24);
    _region = region;

    return Stack(
      children: [
        // Backdrop + scrim. Accepts the session's drag so a release over it
        // ends as a harmless no-op HERE instead of falling through to the
        // wall cell beneath (whose whole-cell ops this overlay deliberately
        // hides). Deliberately NO `onLeave`: Flutter's drag avatar re-fires
        // didLeave on every entered target whenever the hit-tested target
        // list changes at all, so crossing between the cards (zone → gap →
        // zone) would fire a spurious backdrop-leave and close the overlay
        // mid-choice. Region exit is detected solely by the global pointer
        // route ([_onGlobalPointer]), which is immune to that.
        Positioned.fromRect(
          rect: region,
          child: DragTarget<Stunde>(
            onWillAcceptWithDetails: (d) => d.data.id == session.dragDataId,
            onAcceptWithDetails: (_) => _dismiss(),
            builder: (context, _, _) => FadeTransition(
              opacity: _anim,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.30),
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ),
        for (var i = 0; i < n; i++)
          AnimatedBuilder(
            animation: _anim,
            builder: (context, child) {
              final r = Rect.lerp(startRects[i], endRects[i], _anim.value)!;
              // Transform-only zoom: the card is laid out ONCE at its final
              // size; position + scale animate in paint. No per-frame layout,
              // no transient RenderFlex overflow while the rect is small.
              return Positioned(
                left: r.left,
                top: r.top,
                width: endRects[i].width,
                height: endRects[i].height,
                child: Transform.scale(
                  scaleX: r.width / endRects[i].width,
                  scaleY: r.height / endRects[i].height,
                  alignment: Alignment.topLeft,
                  child: child,
                ),
              );
            },
            child: _MemberZoomCard(
              model: model,
              ui: ui,
              cellKey: cellKey,
              member: req.members[i],
              session: session,
              onCommitted: _dismiss,
            ),
          ),
      ],
    );
  }
}

/// One zoomed member card: mini-Plättchen header (teacher / fach / raum in
/// the member's own colour) over a tauschen + ersetzen drop-zone row. A
/// member whose replace/swap would duplicate a teacher in the cell renders
/// greyed with no zones — the same "withheld, not red" language as every
/// other teacher-uniqueness gate.
class _MemberZoomCard extends StatelessWidget {
  const _MemberZoomCard({
    required this.model,
    required this.ui,
    required this.cellKey,
    required this.member,
    required this.session,
    required this.onCommitted,
  });

  final TimetableDataModel model;
  final _WallUiState ui;
  final CellKey cellKey;
  final Stunde member;
  final DragSession session;

  /// Called after a zone committed its op so the overlay can close.
  final VoidCallback onCommitted;

  @override
  Widget build(BuildContext context) {
    final lehrer = model.lehrerById(member.teacherId);
    final klasse = model.klasseFor(member.klasseId).value;
    final fach = member.fachId != null ? model.fachById(member.fachId!) : null;
    final roomId = member.raumId ?? klasse?.klassenRaumId;
    final raumName = roomId != null ? model.raumFor(roomId).value?.name : null;
    final bg = plaettchenBackgroundColor(
      anchor: cellKey.anchor,
      lehrer: lehrer,
      klasse: klasse,
      context: context,
    );
    final onBg = ThemeData.estimateBrightnessForColor(bg) == Brightness.dark
        ? Colors.white
        : Colors.black87;

    final blocked = memberOpSharesTeacher(model, session, cellKey, member);
    // Sidebar sources never swap (no source cell) — same rule as the stripes;
    // the phantom's placeholder KlasseAnchor('') would pass the kind check.
    final canSwap = !session.isFromSidebar &&
        !session.copyMode &&
        session.sourceAnchor.runtimeType == cellKey.anchor.runtimeType;
    final memberId = member.id;

    final secondary = [
      if (fach != null) fach.shortName,
      if (raumName != null) 'R $raumName',
    ].join(' / ');

    final zones = <_DropActionSpec>[
      if (canSwap)
        _DropActionSpec(
          label: 'tauschen',
          icon: Icons.sync_alt,
          color: Colors.blue,
          op: DropOp.swap,
          conflict: predictDropConflict(
            model: model,
            session: session,
            target: cellKey,
            op: DropOp.swap,
            memberScopeId: memberId,
          ),
          onAccept: () async {
            onCommitted();
            await splitMemberSwap(model, session, cellKey, memberId!);
          },
        ),
      _DropActionSpec(
        label: session.copyMode ? 'ersetzen (Kopie)' : 'ersetzen',
        icon: Icons.swap_horizontal_circle_outlined,
        color: Colors.orange,
        op: DropOp.replace,
        conflict: predictDropConflict(
          model: model,
          session: session,
          target: cellKey,
          op: DropOp.replace,
          memberScopeId: memberId,
        ),
        onAccept: () async {
          onCommitted();
          await splitMemberReplace(model, session, cellKey, memberId!);
        },
      ),
    ];

    final card = Material(
      elevation: 8,
      borderRadius: BorderRadius.circular(10),
      color: bg,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  lehrer?.shortName ?? '?',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: onBg,
                  ),
                ),
                if (secondary.isNotEmpty)
                  Text(
                    secondary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: onBg),
                  ),
              ],
            ),
          ),
          Expanded(
            child: blocked || memberId == null
                ? Center(
                    child: Icon(
                      Icons.block,
                      size: 18,
                      color: onBg.withValues(alpha: 0.7),
                    ),
                  )
                : Row(
                    children: [
                      for (final spec in zones)
                        Expanded(
                          child: _MemberZoomZone(
                            // Stable per-member per-op key so tests (and
                            // debugging) can target one zone precisely.
                            key: ValueKey(
                              'memberZoom:${spec.op.name}:$memberId',
                            ),
                            spec: spec,
                            expectedId: session.dragDataId!,
                            onHover: () => publishHoveredDropTarget(
                              notifier: ui.hoveredDropTarget,
                              model: model,
                              cellKey: cellKey,
                              session: session,
                              op: spec.op,
                              memberScopeId: memberId,
                            ),
                            onLeave: () => clearHoveredDropTargetIfMatches(
                              notifier: ui.hoveredDropTarget,
                              cellKey: cellKey,
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
    return blocked ? Opacity(opacity: 0.35, child: card) : card;
  }
}

/// One drop zone inside a [_MemberZoomCard] — persistent icon + label (unlike
/// the invisible in-cell stripes, the zoomed card exists to make the choice
/// explicit), accent-filled while hovered, conflict-tinted red with the same
/// kind chips as the stripe badges.
class _MemberZoomZone extends StatelessWidget {
  const _MemberZoomZone({
    super.key,
    required this.spec,
    required this.expectedId,
    required this.onHover,
    required this.onLeave,
  });

  final _DropActionSpec spec;
  final String expectedId;
  final VoidCallback onHover;
  final VoidCallback onLeave;

  @override
  Widget build(BuildContext context) {
    return DragTarget<Stunde>(
      onWillAcceptWithDetails: (d) => d.data.id == expectedId,
      onMove: (_) => onHover(),
      onLeave: (_) => onLeave(),
      onAcceptWithDetails: (_) => spec.onAccept(),
      builder: (context, candidate, _) {
        final active = candidate.isNotEmpty;
        final hasConflict = spec.conflict.teacher || spec.conflict.room;
        final accent = hasConflict ? kConflictColor : spec.color;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          margin: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: active
                ? accent.withValues(alpha: 0.22)
                : Colors.white.withValues(alpha: 0.60),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: active ? accent : Colors.black26,
              width: active ? 2 : 0.5,
            ),
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(
                      spec.icon,
                      size: 16,
                      color: hasConflict ? kConflictColor : Colors.black87,
                    ),
                    if (spec.conflict.teacher)
                      const Positioned(
                        top: -5,
                        right: -7,
                        child: _StripeKindChip(icon: Icons.person),
                      ),
                    if (spec.conflict.room)
                      const Positioned(
                        bottom: -5,
                        right: -7,
                        child: _StripeKindChip(icon: Icons.meeting_room),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  spec.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: hasConflict
                        ? kConflictColor
                        : (active ? accent : Colors.black87),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
