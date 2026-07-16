part of 'wall_screen.dart';

/// Returns whether one of [candidates] is a partner of the conflict at the
/// currently hovered drop zone — drives the pulse-flash on a settled
/// Plättchen's collision border so the user can see which stunde is
/// causing the drop-zone outline they're hovering.
///
/// Pass a single-stunde list for a single-slot cell; pass every covered
/// slot's stunde for a multi-slot run (today: `[odd, ?even]`) so any
/// partner that matches the hovered `(day, slot)` triggers the flash.
/// Returns `(false, false)` when no drag is active or no candidate is at
/// one of the source partners' post-drop destinations.
///
/// **Per-partner destination matching**: for solo / group sources every
/// partner lands at `(hovered.day, hovered.slot)`; for multi-slot sources
/// each partner shifts by its own
/// `(p.day - source.day, p.slot - source.slot)` relative to the hovered
/// anchor, so a settled stunde at any destination slot of the run flashes
/// when its slot's partner cross-klasse-collides with it.
///
/// **Uniform rule alignment**: the partner's post-move teacher / effective
/// room / klasse depend on the target column kind (mirrors
/// [predictDropConflict] exactly):
/// * `LehrerAnchor` target → teacherId becomes anchor id; klasse stays.
/// * `RaumAnchor` target → effective room becomes anchor id; klasse stays.
/// * `KlasseAnchor` target → klasseId becomes anchor id; teacherId stays;
///   effective room = `partner.raumId ?? targetKlasse.klassenRaumId`.
/// Same-klasse hits (post-move klasse == candidate's klasse) are skipped —
/// multi-teacher slots within one klasse aren't cross-klasse conflicts.
({bool teacher, bool room}) partnerFlashFor({
  required TimetableDataModel model,
  required HoveredDropTarget? hovered,
  required DragSession? session,
  required List<Stunde> candidates,
}) {
  if (hovered == null || session == null) {
    return (teacher: false, room: false);
  }
  // Quick reject before any per-candidate / per-partner work — the wall
  // calls this on every settled cell on every pointer-cross, so the
  // common "no conflict at the hovered drop zone" path has to be cheap.
  if (!hovered.teacherConflict && !hovered.roomConflict) {
    return (teacher: false, room: false);
  }
  final partnerIds = session.partnerIds;
  final anchor = hovered.anchor;
  final sourceDay = session.stunde.day;
  final sourceSlot = session.stunde.slot;
  final isCollapsed = session.isMultiSlotSource;

  // Full coupled drag (single-slot couple or coupled run): every partner keeps
  // its **own** klasse and shifts by `(hovered − source)`. The generic loop
  // below rebinds all partners onto the target klasse (uniform rule), which is
  // wrong for coupled — so flash here against each partner's own destination.
  if (session.isFullCoupled && anchor is KlasseAnchor) {
    final dDay = hovered.day - sourceDay;
    final dSlot = hovered.slot - sourceSlot;
    var teacher = false;
    var room = false;
    for (final c in candidates) {
      if (c.id != null && partnerIds.contains(c.id)) continue;
      final cEffectiveRoom =
          c.raumId ?? model.klasseFor(c.klasseId).value?.klassenRaumId;
      for (final p in session.partners) {
        if (c.day != p.day + dDay || c.slot != p.slot + dSlot) continue;
        if (p.klasseId == c.klasseId) continue; // cross-klasse only
        // Time-disjoint by attributes → the pair can't conflict on any axis.
        if (model.attributesTimeDisjoint(p.attributeIds, c.attributeIds)) {
          continue;
        }
        if (!teacher && hovered.teacherConflict && p.teacherId == c.teacherId) {
          teacher = true;
        }
        if (!room && hovered.roomConflict && cEffectiveRoom != null) {
          final pRoom =
              p.raumId ?? model.klasseFor(p.klasseId).value?.klassenRaumId;
          if (pRoom == cEffectiveRoom) room = true;
        }
        if (teacher && room) return (teacher: true, room: true);
      }
    }
    return (teacher: teacher, room: room);
  }

  // Hoist anchor-kind dispatch and the KlasseAnchor's klassenRaumId out of
  // the inner loop — the target klasse's room is the same for every
  // partner under a KlasseAnchor drop, so re-reading it per partner is
  // wasted work on a per-pointer-move hot path.
  final isKlasseAnchor = anchor is KlasseAnchor;
  final isLehrerAnchor = anchor is LehrerAnchor;
  final isRaumAnchor = anchor is RaumAnchor;
  final String? klasseAnchorRoomId = isKlasseAnchor
      ? model.klasseFor(anchor.id).value?.klassenRaumId
      : null;

  var teacher = false;
  var room = false;

  for (final c in candidates) {
    if (c.id != null && partnerIds.contains(c.id)) continue;
    // Candidate's effective room — one klasse lookup per candidate,
    // pulled out of the partner loop.
    final String? cEffectiveRoom = c.raumId ??
        model.klasseFor(c.klasseId).value?.klassenRaumId;

    for (final p in session.partners) {
      // Per-partner destination — only collapsed-pair sources have a
      // non-zero delta; for solo / group all partners land at the anchor.
      final dDay = isCollapsed ? p.day - sourceDay : 0;
      final dSlot = isCollapsed ? p.slot - sourceSlot : 0;
      if (c.day != hovered.day + dDay) continue;
      if (c.slot != hovered.slot + dSlot) continue;

      // Cross-klasse only — same-klasse multi-teacher cells are not
      // conflicts, mirroring [_recomputeRaumConflicts] / the predictor.
      final pKlasseId = isKlasseAnchor ? anchor.id : p.klasseId;
      if (pKlasseId == c.klasseId) continue;

      var teacherMatch = false;
      if (!teacher && hovered.teacherConflict) {
        final pTeacherId = isLehrerAnchor ? anchor.id : p.teacherId;
        teacherMatch = pTeacherId == c.teacherId;
      }
      var roomMatch = false;
      if (!room && hovered.roomConflict && cEffectiveRoom != null) {
        final String? pEffectiveRoom;
        if (isRaumAnchor) {
          pEffectiveRoom = anchor.id;
        } else if (isKlasseAnchor) {
          pEffectiveRoom = p.raumId ?? klasseAnchorRoomId;
        } else {
          // LehrerAnchor → klasse + raum stay; inherited from partner's
          // *own* klasse.
          pEffectiveRoom =
              p.raumId ?? model.klasseFor(p.klasseId).value?.klassenRaumId;
        }
        roomMatch = pEffectiveRoom == cEffectiveRoom;
      }
      // Time-disjoint by attributes → no conflict on either axis. Checked
      // only on an actual match to keep the per-pointer-move path cheap.
      if ((teacherMatch || roomMatch) &&
          !model.attributesTimeDisjoint(p.attributeIds, c.attributeIds)) {
        if (teacherMatch) teacher = true;
        if (roomMatch) room = true;
      }
      if (teacher && room) return (teacher: true, room: true);
    }
  }
  return (teacher: teacher, room: room);
}

/// Why a cell's [_PartnerPulseGlow] is lit — drives both *whether* it pulses
/// and *which colour* it uses. Coupling and conflict are distinguished so the
/// user can tell a (harmless) coupling partnership from a (problematic)
/// double-booking at a glance: coupling pulses in the partner Plättchen's own
/// colour, conflict in the shared warning amber.
enum PartnerPulseKind {
  /// No pulse.
  none,

  /// The candidate is a coupling partner of the hovered/dragged stunde.
  coupling,

  /// The candidate cross-klasse-conflicts (teacher or room) with the
  /// hovered/dragged stunde.
  conflict,
}

/// Why should the cell containing [candidate] pulse-glow as a "partner" of
/// whatever the user is currently hovering or dragging?
///
/// One value drives the unified [_PartnerPulseGlow] so coupling-partner,
/// conflict-partner (drag), conflict-partner (static hover) and hovered-self
/// highlights share one animation. Anything that previously needed a separate
/// pulse-glow widget routes through here instead.
///
/// Returns [PartnerPulseKind.coupling] when:
/// * [hoveredCouplingGroupId] equals the candidate's `couplingGroupId`
///   (covers coupling partners *and* the hovered cell itself).
///
/// Returns [PartnerPulseKind.conflict] when:
/// * The candidate is at the same `(day, slot)` as some id in
///   [staticHoverIds] **and** shares teacher (under a teacher-conflict
///   flag) or effective room (under a room-conflict flag) — also for the
///   hovered cell itself when it carries any conflict flag.
/// * The drag-time [partnerFlashFor] would fire for the candidate under
///   the active [dragSession] / [dragHovered].
///
/// Coupling wins over conflict when both apply (coupling is the more specific
/// relationship, and a slot is never both a couple and a multi-teacher cell).
PartnerPulseKind partnerPulseKind({
  required Stunde candidate,
  required TimetableDataModel model,
  required List<String>? staticHoverIds,
  required String? hoveredCouplingGroupId,
  required DragSession? dragSession,
  required HoveredDropTarget? dragHovered,
}) {
  final groupId = candidate.couplingGroupId;
  if (groupId != null && groupId == hoveredCouplingGroupId) {
    return PartnerPulseKind.coupling;
  }

  final id = candidate.id;
  if (id == null) return PartnerPulseKind.none;

  // Static-hover partner flash is suppressed while a drag is in flight.
  // Once the user picks up the hovered Plättchen the drag-time partner-
  // flash (driven by [HoveredDropTarget]) is the only signal that should
  // remain — the picked-up source is *about to leave its cell*, so the
  // settled-state "shares teacher/room with what you're hovering"
  // narrative no longer applies.
  if (dragSession == null &&
      staticHoverIds != null &&
      staticHoverIds.isNotEmpty) {
    final teacherC = model.stundeHasTeacherConflict(id).value;
    final roomC = model.stundeHasRoomConflict(id).value;
    if (teacherC || roomC) {
      final candidateRaum = model.effectiveRoomId(candidate);
      for (final hid in staticHoverIds) {
        final h = model.stundeById(hid);
        if (h == null) continue;
        if (h.day != candidate.day || h.slot != candidate.slot) continue;
        if (h.id == id) return PartnerPulseKind.conflict;
        // Time-disjoint by attributes → not partners of the same conflict.
        if (model.attributesTimeDisjoint(
            h.attributeIds, candidate.attributeIds)) {
          continue;
        }
        if (teacherC &&
            h.teacherId == candidate.teacherId &&
            model.stundeHasTeacherConflict(hid).value) {
          return PartnerPulseKind.conflict;
        }
        if (roomC &&
            candidateRaum != null &&
            model.stundeHasRoomConflict(hid).value) {
          if (model.effectiveRoomId(h) == candidateRaum) {
            return PartnerPulseKind.conflict;
          }
        }
      }
    }
  }

  if (dragSession != null && dragHovered != null) {
    final flash = partnerFlashFor(
      model: model,
      hovered: dragHovered,
      session: dragSession,
      candidates: [candidate],
    );
    if (flash.teacher || flash.room) return PartnerPulseKind.conflict;
  }

  return PartnerPulseKind.none;
}

/// Conflict-partner pulse colour — the shared warning amber. Coupling
/// partners instead pulse in their own Plättchen colour (resolved at the call
/// site via [plaettchenBackgroundColor]) so a double-booking reads differently
/// from a coupling partnership.
const Color kPartnerPulseColor = Color(0xFFFFB300); // amber.shade600

/// Counterpart to [partnerFlashFor] for the *no-drag* case: while the user
/// mouse-hovers a settled Plättchen, every other settled Plättchen at the
/// same `(day, slot)` that shares teacher or effective room — and itself
/// carries the matching conflict flag — pulses its collision border so the
/// partnership is visible without having to drag.
///
/// Gating by the per-stunde conflict flags (`stundeHasTeacherConflict` /
/// `stundeHasRoomConflict`) avoids false flashes: two stunden in the same
/// multi-teacher klasse cell trivially share klasse and therefore effective
/// room, but neither carries a room-conflict flag (that's only set for
/// cross-klasse collisions), so they correctly stay quiet.
({bool teacher, bool room}) staticHoverPartnerFlash({
  required TimetableDataModel model,
  required List<String>? hoveredIds,
  required List<Stunde> candidates,
}) {
  if (hoveredIds == null || hoveredIds.isEmpty) {
    return (teacher: false, room: false);
  }
  final hovered = <Stunde>[];
  for (final id in hoveredIds) {
    final s = model.stundeById(id);
    if (s != null) hovered.add(s);
  }
  if (hovered.isEmpty) return (teacher: false, room: false);

  var teacher = false;
  var room = false;
  for (final me in candidates) {
    final meId = me.id;
    if (meId == null) continue;
    final meHasTeacherC = model.stundeHasTeacherConflict(meId).value;
    final meHasRoomC = model.stundeHasRoomConflict(meId).value;
    if (!meHasTeacherC && !meHasRoomC) continue;
    final meRaum = model.effectiveRoomId(me);
    for (final h in hovered) {
      if (h.day != me.day || h.slot != me.slot) continue;
      if (h.id == meId) continue;
      final hId = h.id;
      if (hId == null) continue;
      // Time-disjoint by attributes → not partners of the same conflict.
      if (model.attributesTimeDisjoint(h.attributeIds, me.attributeIds)) {
        continue;
      }
      if (!teacher && meHasTeacherC && h.teacherId == me.teacherId &&
          model.stundeHasTeacherConflict(hId).value) {
        teacher = true;
      }
      if (!room && meHasRoomC && meRaum != null &&
          model.stundeHasRoomConflict(hId).value) {
        final hRaum = model.effectiveRoomId(h);
        if (hRaum == meRaum) room = true;
      }
      if (teacher && room) break;
    }
    if (teacher && room) break;
  }
  return (teacher: teacher, room: room);
}

/// Description of the drop zone currently under the active drag — the cell
/// the user is hovering plus whether dropping there would teacher- or
/// room-conflict. Stored on [_WallUiState.hoveredDropTarget]; settled
/// Plättchen in the same `(day, slot)` use it to decide whether to
/// pulse-flash their own collision border in answer to the drop zone's
/// static one.
class HoveredDropTarget {
  const HoveredDropTarget({
    required this.anchor,
    required this.day,
    required this.slot,
    required this.teacherConflict,
    required this.roomConflict,
  });

  /// The column anchor of the cell under the drag — drives both the
  /// partner-flash logic (klasse-id lookup gated on [isKlasse]) and the
  /// dynamic drag-preview rendering, which adapts the feedback body to
  /// match how the dragged Stunde would be displayed when settled in this
  /// column kind.
  final ColumnAnchor anchor;
  final int day;
  final int slot;
  final bool teacherConflict;
  final bool roomConflict;

  /// Legacy accessor for the anchor's id. Only meaningful when [anchor] is
  /// a [KlasseAnchor]; for the other kinds it returns the lehrer/raum id.
  /// Callers that need true klasse semantics must check the anchor kind
  /// explicitly.
  String get klasseId => anchor.id;
}

/// Publish the hovered drop zone on [notifier] for [cellKey] under the
/// current [session]. Computes the teacher/room conflict flags via the
/// project's uniform-rule validators so every drop target stays consistent
/// — call this from any `onMove` / `onWillAccept` callback that owns a
/// drop zone, not just the empty-cell `DragTarget`. No-op when [session]
/// is null. Dedups against the existing notifier value so per-pointer-move
/// ticks don't churn listeners.
void publishHoveredDropTarget({
  required ValueNotifier<HoveredDropTarget?> notifier,
  required TimetableDataModel model,
  required CellKey cellKey,
  required DragSession? session,
  DropOp? op,
  String? memberScopeId,
}) {
  if (session == null) return;
  // When [op] is non-null, predict only for that specific stripe — used by
  // [_DropStripes] / [_CollapsedDropStripes] to make the partner-flash on
  // settled Plättchen narrow to the hovered stripe instead of the
  // cell-level AND. [memberScopeId] narrows further to a split-mode member
  // op (only that one target stunde is replaced/relocated). When null, fall
  // back to the conservative cell-level read so a single-DragTarget call
  // site (empty cell, coupled drop) matches the cell-level red border.
  final ({bool teacher, bool room}) prediction;
  if (op != null) {
    prediction = predictDropConflict(
      model: model,
      session: session,
      target: cellKey,
      op: op,
      memberScopeId: memberScopeId,
    );
  } else {
    final state = model.cellAt(cellKey).value;
    final ops = availableDropOpsAt(
      model: model,
      session: session,
      target: cellKey,
      state: state,
    );
    prediction = cellConflictUnderOps(
      model: model,
      session: session,
      target: cellKey,
      availableOps: ops,
    );
  }
  final teacherConflict = prediction.teacher;
  final roomConflict = prediction.room;
  final current = notifier.value;
  if (current != null &&
      current.anchor == cellKey.anchor &&
      current.day == cellKey.day &&
      current.slot == cellKey.slot &&
      current.teacherConflict == teacherConflict &&
      current.roomConflict == roomConflict) {
    return;
  }
  notifier.value = HoveredDropTarget(
    anchor: cellKey.anchor,
    day: cellKey.day,
    slot: cellKey.slot,
    teacherConflict: teacherConflict,
    roomConflict: roomConflict,
  );
}

/// Counterpart to [publishHoveredDropTarget]: clear the notifier only if
/// it still points at [cellKey]. Survives the case where pointer movement
/// across drop-zone boundaries fires `onLeave` on the old zone *after* the
/// new zone's `onMove` has already taken ownership.
void clearHoveredDropTargetIfMatches({
  required ValueNotifier<HoveredDropTarget?> notifier,
  required CellKey cellKey,
}) {
  final current = notifier.value;
  if (current != null &&
      current.anchor == cellKey.anchor &&
      current.day == cellKey.day &&
      current.slot == cellKey.slot) {
    notifier.value = null;
  }
}

/// During a **full** coupled drag, true when [cellKey] is where one of the
/// *other* partners (not the member under the cursor) will land for the
/// currently [hovered] target. Empty partner-destination cells use this to
/// paint a "ghost" drop marker, so the user sees the whole couple's landing
/// row — not just the single cell under the pointer.
///
/// Gated on the hovered coupled drop being valid (via [coupledTargetValid]),
/// so ghosts never promise a landing that won't actually happen. Returns
/// false for split drags (only one member travels) and non-coupled drags.
bool isCoupledPartnerGhostTarget({
  required TimetableDataModel model,
  required DragSession? session,
  required HoveredDropTarget? hovered,
  required CellKey cellKey,
  required int numDays,
  required int numSlots,
}) {
  if (session == null || hovered == null) return false;
  if (!session.isCoupled || session.splitCoupled) return false;
  if (hovered.anchor is! KlasseAnchor || cellKey.anchor is! KlasseAnchor) {
    return false;
  }
  final hoveredKey = CellKey.of(hovered.anchor, hovered.day, hovered.slot);
  if (!coupledTargetValid(
    model,
    session,
    hoveredKey,
    numDays: numDays,
    numSlots: numSlots,
  )) {
    return false;
  }
  final dDay = hovered.day - session.stunde.day;
  final dSlot = hovered.slot - session.stunde.slot;
  final cellKlasseId = (cellKey.anchor as KlasseAnchor).id;
  for (final p in session.partners) {
    if (p.id == session.stunde.id) continue; // under the cursor → real marker
    if (p.klasseId == cellKlasseId &&
        p.day + dDay == cellKey.day &&
        p.slot + dSlot == cellKey.slot) {
      return true;
    }
  }
  return false;
}

/// Single conflict colour — used for the cell border and the inline
/// teacher/room conflict badges. Both teacher and room collisions use the
/// same red so the conflict language is uniform regardless of which
/// resource is doubled.
const Color kConflictColor = Color(0xFFC62828); // red.shade800

/// Animated 2 px border + soft glow that pulses 380 ms reverse. Used as
/// the unified "partner highlight" language across the wall — coupling
/// partners (amber) and hover-revealed conflict partners (red) render the
/// same shape so the only thing the user has to read is the colour.
///
/// Always built into the tree (alpha 0 when [active] is false) so the
/// depth of any nested `Draggable` stays stable — same rule as
/// `_CollisionVisual` and `feedback_draggable_tree_depth.md`.
class _PartnerPulseGlow extends StatefulWidget {
  const _PartnerPulseGlow({
    required this.color,
    required this.active,
    required this.borderRadius,
  });

  final Color color;
  final bool active;
  final BorderRadius borderRadius;

  @override
  State<_PartnerPulseGlow> createState() => _PartnerPulseGlowState();
}

class _PartnerPulseGlowState extends State<_PartnerPulseGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );

  @override
  void initState() {
    super.initState();
    _syncPulse();
  }

  @override
  void didUpdateWidget(covariant _PartnerPulseGlow old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) _syncPulse();
  }

  void _syncPulse() {
    if (widget.active) {
      _pulse.repeat(reverse: true);
    } else {
      _pulse
        ..stop()
        ..value = 1.0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _pulse,
        builder: (context, _) {
          final t = widget.active ? 0.35 + 0.55 * _pulse.value : 0.0;
          final borderColor =
              widget.color.withValues(alpha: widget.active ? 0.95 * t : 0.0);
          final glowColor = widget.color.withValues(alpha: 0.8 * t);
          return DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: widget.borderRadius,
              border: Border.all(color: borderColor, width: 4),
              boxShadow: t <= 0
                  ? const []
                  : [
                      BoxShadow(
                        color: glowColor,
                        blurRadius: 10,
                        spreadRadius: 2,
                      ),
                    ],
            ),
          );
        },
      ),
    );
  }
}

/// Stack-based wrapper that overlays a static red conflict border on top of
/// [child] without affecting the child's layout. The border layer is always
/// present in the tree (animated to transparent when no conflict is active)
/// so the depth of any nested `Draggable` stays stable across state
/// transitions — same constraint as the comment at `_PlaettchenBody.build`
/// and `feedback_draggable_tree_depth.md`.
///
/// Used by settled Plättchen, empty drop zones, and occupied-cell drop
/// indicators so the conflict language is the same everywhere on the wall.
///
/// **No pulse here.** The "partner is hovered, look at me" pulse is owned
/// by the cell-level [_PartnerPulseGlow] so coupling-partner and
/// conflict-partner highlights share one animation and one colour.
class _CollisionVisual extends StatelessWidget {
  const _CollisionVisual({
    required this.child,
    required this.borderRadius,
    this.teacherConflict = false,
    this.roomConflict = false,
    this.showKindIcons = false,
    this.iconTeacherConflict,
    this.iconRoomConflict,
  });

  final Widget child;
  final BorderRadius borderRadius;

  /// True when this stunde's teacher is also booked in another klasse at the
  /// same day/slot. Drives the red border (same colour as [roomConflict]).
  final bool teacherConflict;

  /// True when this stunde's effective room is also occupied at the same
  /// day/slot in another klasse. Drives the red border (same colour as
  /// [teacherConflict]).
  final bool roomConflict;

  /// Show the teacher / room kind icons (left / right half) on top of the
  /// border. Set true on drop-zone call sites so the drag preview names the
  /// kind of conflict; leave false on settled `_PlaettchenBody` because the
  /// body's `_ConflictBadge`s already wrap the colliding text in red — the
  /// icons would only duplicate that signal.
  final bool showKindIcons;

  /// Optional independent drivers for the **kind icons** (the 👤 / 🚪 that
  /// predict *"dropping here would teacher/room-conflict"*). Default to
  /// [teacherConflict] / [roomConflict]. Split out so a merged cell border can
  /// light for a *settled* conflict (so a multi-teacher cell reads as one
  /// border) while the icons stay strictly the drop-**prediction** signal —
  /// they should never appear just because the cell already had a conflict
  /// before the drag.
  final bool? iconTeacherConflict;
  final bool? iconRoomConflict;

  /// Conflict border width. Thick enough that the red reads clearly against
  /// coloured Plättchen backgrounds during a drag.
  static const double _borderWidth = 4;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        child,
        Positioned.fill(
          child: IgnorePointer(
            child: _ConflictBorder(
              borderRadius: borderRadius,
              width: _borderWidth,
              hasConflict: teacherConflict || roomConflict,
              pulseAlpha: 1.0,
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: _ConflictKindIcons(
              teacherConflict:
                  (iconTeacherConflict ?? teacherConflict) && showKindIcons,
              roomConflict: (iconRoomConflict ?? roomConflict) && showKindIcons,
            ),
          ),
        ),
      ],
    );
  }
}

/// Overlay that names the *kind* of conflict by showing a teacher icon on
/// the left half of the cell and a room icon on the right half. Each icon
/// is independently shown/hidden so a cell with only a teacher collision
/// gets the left icon, only a room collision gets the right, and both
/// collisions get both. Always built into the tree (opacity 0 when off) so
/// the depth of any nested `Draggable` stays stable — same constraint as
/// `_CollisionVisual` and `feedback_draggable_tree_depth.md`.
class _ConflictKindIcons extends StatelessWidget {
  const _ConflictKindIcons({
    required this.teacherConflict,
    required this.roomConflict,
  });

  final bool teacherConflict;
  final bool roomConflict;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Center(
            child: AnimatedOpacity(
              opacity: teacherConflict ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 140),
              child: const _ConflictKindIcon(icon: Icons.person),
            ),
          ),
        ),
        Expanded(
          child: Center(
            child: AnimatedOpacity(
              opacity: roomConflict ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 140),
              child: const _ConflictKindIcon(icon: Icons.meeting_room),
            ),
          ),
        ),
      ],
    );
  }
}

class _ConflictKindIcon extends StatelessWidget {
  const _ConflictKindIcon({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Colors.white,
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
        padding: const EdgeInsets.all(3),
        child: Icon(icon, size: 16, color: kConflictColor),
      ),
    );
  }
}

class _ConflictBorder extends StatelessWidget {
  const _ConflictBorder({
    required this.borderRadius,
    required this.width,
    required this.hasConflict,
    required this.pulseAlpha,
  });

  final BorderRadius borderRadius;
  final double width;
  final bool hasConflict;
  final double pulseAlpha;

  @override
  Widget build(BuildContext context) {
    final color = hasConflict
        ? kConflictColor.withValues(alpha: 0.95 * pulseAlpha)
        : Colors.transparent;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        border: Border.all(color: color, width: width),
      ),
    );
  }
}
