import '../models/models.dart';
import 'cell_key.dart';
import 'cell_state.dart';
import 'column_anchor.dart';
import 'drag_session.dart';
import 'timetable_data_model.dart';

/// The four ways a drop can happen at a target cell. The cell-level conflict
/// border ANDs the per-op predictions across whichever ops are *available*
/// at the target — if even one op produces a clean drop, the cell stays
/// quiet because the user can pick that op. Per-stripe icons (future) tint
/// based on each op's individual prediction.
///
/// * [move]   — empty target. Source partners land at target slot; nothing
///              else changes.
/// * [replace] — target's non-partner stunden are deleted; partners land.
/// * [swap]   — target's non-partner stunden move to the source cell under
///              the source-anchor's uniform rule; partners land at target.
/// * [pair]   — Klasse-cell only. Target's non-partner stunden stay;
///              partners are appended as additional teachers in the slot.
enum DropOp { move, replace, swap, pair }

/// Post-drop projection of one stunde at the slot it ends up in. Carries
/// just the fields that matter for cross-klasse conflict checks —
/// [attributeIds] because a teacher/room match is no conflict when the pair
/// is time-disjoint by attributes ([TimetableDataModel.attributesTimeDisjoint]).
class _ArrivalSim {
  const _ArrivalSim({
    required this.day,
    required this.slot,
    required this.klasseId,
    required this.teacherId,
    required this.effectiveRoomId,
    required this.attributeIds,
  });

  final int day;
  final int slot;
  final String klasseId;
  final String teacherId;
  final String? effectiveRoomId;
  final List<String> attributeIds;
}

/// Reanchor [p] under [anchor]'s kind, landing at `(day, slot)`. Mirrors the
/// uniform rule used by every drop write path: only the field matching the
/// target anchor's kind changes; the other fields carry over from [p].
_ArrivalSim _reanchor(
  TimetableDataModel model,
  Stunde p,
  ColumnAnchor anchor,
  int day,
  int slot,
) {
  switch (anchor) {
    case KlasseAnchor():
      final klasse = model.klasseFor(anchor.id).value;
      return _ArrivalSim(
        day: day,
        slot: slot,
        klasseId: anchor.id,
        teacherId: p.teacherId,
        effectiveRoomId: p.raumId ?? klasse?.klassenRaumId,
        attributeIds: p.attributeIds,
      );
    case LehrerAnchor():
      final klasse = model.klasseFor(p.klasseId).value;
      return _ArrivalSim(
        day: day,
        slot: slot,
        klasseId: p.klasseId,
        teacherId: anchor.id,
        effectiveRoomId: p.raumId ?? klasse?.klassenRaumId,
        attributeIds: p.attributeIds,
      );
    case RaumAnchor():
      return _ArrivalSim(
        day: day,
        slot: slot,
        klasseId: p.klasseId,
        teacherId: p.teacherId,
        effectiveRoomId: anchor.id,
        attributeIds: p.attributeIds,
      );
  }
}

/// True iff [arrival] would land at the same `(day, slot)` as some
/// non-removed stunde in a *different* klasse with the same teacher /
/// effective room. Cross-klasse only — same-klasse multi-teacher slots
/// share the inherited room but are not a room conflict (mirrors the static
/// rule in `_recomputeRaumConflicts` which requires `klasseIds.length > 1`).
/// Pairs that are time-disjoint by attributes
/// ([TimetableDataModel.attributesTimeDisjoint]) never conflict.
({bool teacher, bool room}) _checkArrival({
  required TimetableDataModel model,
  required _ArrivalSim arrival,
  required Iterable<_ArrivalSim> peers,
  required Set<String> removedIds,
}) {
  var teacher = false;
  var room = false;

  // Pre-existing slot occupants (excluding removed stunden) via the model's
  // indices — much cheaper than scanning every klasse's cell.
  final teacherKlassen = model.klassenBookingTeacherAt(
    arrival.teacherId,
    arrival.day,
    arrival.slot,
  );
  for (final k in teacherKlassen) {
    if (k == arrival.klasseId) continue;
    final cell = model
        .cellAt(CellKey(k, arrival.day, arrival.slot))
        .value;
    final hit = cell.stunden.any(
      (s) =>
          s.teacherId == arrival.teacherId &&
          (s.id == null || !removedIds.contains(s.id)) &&
          !model.attributesTimeDisjoint(arrival.attributeIds, s.attributeIds),
    );
    if (hit) {
      teacher = true;
      break;
    }
  }

  if (arrival.effectiveRoomId != null) {
    final ids = model.stundeIdsInRoomAt(
      arrival.effectiveRoomId!,
      arrival.day,
      arrival.slot,
    );
    for (final sid in ids) {
      if (removedIds.contains(sid)) continue;
      final s = model.stundeById(sid);
      if (s == null) continue;
      if (s.klasseId != arrival.klasseId &&
          !model.attributesTimeDisjoint(arrival.attributeIds, s.attributeIds)) {
        room = true;
        break;
      }
    }
  }

  // Other simulated arrivals at the same slot — neither the teacher nor
  // the room index has them yet, so handle them explicitly.
  for (final peer in peers) {
    if (identical(peer, arrival)) continue;
    if (peer.day != arrival.day || peer.slot != arrival.slot) continue;
    if (peer.klasseId == arrival.klasseId) continue;
    final needTeacher = !teacher && peer.teacherId == arrival.teacherId;
    final needRoom = !room &&
        arrival.effectiveRoomId != null &&
        peer.effectiveRoomId == arrival.effectiveRoomId;
    if ((needTeacher || needRoom) &&
        !model.attributesTimeDisjoint(
            arrival.attributeIds, peer.attributeIds)) {
      if (needTeacher) teacher = true;
      if (needRoom) room = true;
    }
    if (teacher && room) break;
  }

  return (teacher: teacher, room: room);
}

/// Per-axis conflict prediction for one specific drop operation [op] at
/// [target]. Simulates the post-drop state at every slot the op touches
/// (target slot always; source slot too for [DropOp.swap]) and reports
/// whether any arriving stunde would cross-klasse-collide on teacher /
/// effective room.
///
/// This is the single answer source for every drag-time conflict signal —
/// cell border, drop-zone outline, partner-flash. Callers that don't know
/// which op the user is about to pick use [cellConflictUnderOps] to AND the
/// predictions across the available ops at that target.
///
/// [restrictArrivalsToSlot]: when non-null, only report conflicts for
/// partner arrivals that land at this specific slot. Used by the
/// collapsed-source 2-cell drop zone so each cell renders the conflict
/// for *its own* slot — the upper half shows the odd partner's conflict,
/// the lower half shows the even partner's. Swap-arrivals-at-source are
/// skipped under this mode (they happen at the source cell, not the
/// per-cell render target). Aggregate mode (null) is the default and
/// behaves as before.
/// [memberScopeId]: when non-null, [DropOp.replace] / [DropOp.swap] operate on
/// **only that one target stunde** (split-mode member ops — replace/swap a
/// single member of a coupled pair or multi-teacher cell): only it is removed
/// (replace) or relocated to the source cell (swap); the target's other
/// stunden stay put and keep counting as potential collisions.
({bool teacher, bool room}) predictDropConflict({
  required TimetableDataModel model,
  required DragSession session,
  required CellKey target,
  required DropOp op,
  int? restrictArrivalsToSlot,
  String? memberScopeId,
}) {
  // Sidebar drags only land on klasse cells; the wall rejects them
  // elsewhere, so no point flagging conflicts.
  if (session.isFromSidebar && target.anchor is! KlasseAnchor) {
    return (teacher: false, room: false);
  }

  // Full coupled drag (single-slot couple *or* coupled run): every partner
  // keeps its own klasse and shifts by `(target − stunde)`, and replace/swap
  // touch *every* destination, not just the hovered one. The uniform-rule path
  // below would rebind all partners onto the target klasse, so coupled drags
  // get their own simulation. Split-coupled keeps the solo path.
  if (session.isFullCoupled && target.anchor is KlasseAnchor) {
    return _predictCoupledDropConflict(
      model: model,
      session: session,
      target: target,
      op: op,
    );
  }

  // Partners-to-check follows the existing convention: group / collapsed
  // sessions land every partner, solo / coupled land only the anchor
  // stunde at the drop target (coupled's other partners are checked by
  // [coupledTargetValid], which rejects any non-partner content at the
  // shifted destinations).
  //
  // A **combined** Pre-Plan blueprint (≥2 members, all landing in the drop
  // target's klasse) is a sidebar drag whose phantom mirrors only the first
  // member — checking just the phantom previews the conflict for one teacher
  // (#25). Synthesize a stunde per member so every teacher/room is simulated.
  final List<Stunde> partnersToCheck;
  if (session.isFromSidebar &&
      !session.preplanPaired &&
      (session.preplanMembers?.length ?? 0) > 1) {
    partnersToCheck = [
      for (final m in session.preplanMembers!)
        Stunde(
          klasseId: session.stunde.klasseId,
          day: session.stunde.day,
          slot: session.stunde.slot,
          teacherId: m.teacherId,
          fachId: m.fachId,
          raumId: m.raumId,
          attributeIds: m.attributeIds,
        ),
    ];
  } else if (session.isGroup || session.isMultiSlotSource) {
    partnersToCheck = session.partners;
  } else {
    partnersToCheck = [session.stunde];
  }

  final partnerIds = session.partnerIds;
  final partnerArrivals = <_ArrivalSim>[];
  for (final p in partnersToCheck) {
    final dDay = session.isMultiSlotSource ? p.day - session.stunde.day : 0;
    final dSlot = session.isMultiSlotSource ? p.slot - session.stunde.slot : 0;
    partnerArrivals.add(
      _reanchor(model, p, target.anchor, target.day + dDay, target.slot + dSlot),
    );
  }

  // Per op: which non-partner target stunden are removed (replace/swap) or
  // re-routed back to the source slot (swap)?
  final targetCellStunden = model.cellAt(target).value.stunden;
  final targetNonPartner = [
    for (final s in targetCellStunden)
      if (s.id != null && !partnerIds.contains(s.id)) s,
  ];

  final removed = <String>{...partnerIds};
  final swapArrivalsAtSource = <_ArrivalSim>[];
  switch (op) {
    case DropOp.move:
      // Nothing extra removed; nothing arrives at source slot.
      break;
    case DropOp.replace:
      for (final s in targetNonPartner) {
        if (memberScopeId != null && s.id != memberScopeId) continue;
        removed.add(s.id!);
      }
    case DropOp.swap:
      // Target's non-partner stunden vacate target slot and re-anchor to
      // the source cell under the *source* anchor's uniform rule.
      final src = session.stunde;
      for (final t in targetNonPartner) {
        if (memberScopeId != null && t.id != memberScopeId) continue;
        removed.add(t.id!);
        swapArrivalsAtSource.add(
          _reanchor(model, t, session.sourceAnchor, src.day, src.slot),
        );
      }
    case DropOp.pair:
      // Non-partner targets stay — nothing extra removed.
      break;
  }

  var teacher = false;
  var room = false;

  for (final a in partnerArrivals) {
    if (restrictArrivalsToSlot != null && a.slot != restrictArrivalsToSlot) {
      continue;
    }
    final r = _checkArrival(
      model: model,
      arrival: a,
      peers: partnerArrivals,
      removedIds: removed,
    );
    if (r.teacher) teacher = true;
    if (r.room) room = true;
    if (teacher && room) return (teacher: true, room: true);
  }

  // Swap arrivals land at the source cell — irrelevant when the caller
  // is asking "what conflict happens at *this* target slot", so the
  // per-slot mode skips them entirely. Aggregate mode still includes
  // them so the cell-level red border flags swaps that conflict at
  // the source side.
  if (restrictArrivalsToSlot == null) {
    for (final a in swapArrivalsAtSource) {
      final r = _checkArrival(
        model: model,
        arrival: a,
        peers: swapArrivalsAtSource,
        removedIds: removed,
      );
      if (r.teacher) teacher = true;
      if (r.room) room = true;
      if (teacher && room) return (teacher: true, room: true);
    }
  }

  return (teacher: teacher, room: room);
}

/// Arrival of a coupled partner [p] shifted to `(day, slot)` with its **own**
/// klasse fixed (coupled moves never change klasse). Effective room inherits
/// the partner's klasse when no explicit override — same rule as the wall.
_ArrivalSim _coupledArrival(
  TimetableDataModel model,
  Stunde p,
  int day,
  int slot,
) {
  final klasse = model.klasseFor(p.klasseId).value;
  return _ArrivalSim(
    day: day,
    slot: slot,
    klasseId: p.klasseId,
    teacherId: p.teacherId,
    effectiveRoomId: p.raumId ?? klasse?.klassenRaumId,
    attributeIds: p.attributeIds,
  );
}

/// Per-axis conflict prediction for a **full coupled** drag (single-slot couple
/// or coupled run) landing at [target] under [op]. Every partner shifts by
/// `(target − stunde)` with its klasse fixed; replace/swap clear / relocate the
/// non-partner content at *every* destination (not just the hovered cell), so
/// the per-stripe preview lights up conflicts introduced at any column.
({bool teacher, bool room}) _predictCoupledDropConflict({
  required TimetableDataModel model,
  required DragSession session,
  required CellKey target,
  required DropOp op,
}) {
  final dDay = target.day - session.stunde.day;
  final dSlot = target.slot - session.stunde.slot;
  final partnerIds = session.partnerIds;

  final partnerArrivals = <_ArrivalSim>[
    for (final p in session.partners)
      _coupledArrival(model, p, p.day + dDay, p.slot + dSlot),
  ];

  // Removed set + swap-back arrivals across every destination.
  final removed = <String>{...partnerIds};
  final swapArrivalsAtSource = <_ArrivalSim>[];
  if (op == DropOp.replace || op == DropOp.swap) {
    for (final p in session.partners) {
      final destKey = CellKey(p.klasseId, p.day + dDay, p.slot + dSlot);
      for (final t in model.cellAt(destKey).value.stunden) {
        if (t.id == null || partnerIds.contains(t.id)) continue;
        removed.add(t.id!);
        if (op == DropOp.swap) {
          // Dest content moves back to the partner's source cell (klasse fixed,
          // original slot) — mirrors [coupledSwap]'s phase 1.
          swapArrivalsAtSource.add(
            _coupledArrival(model, t, p.day, p.slot),
          );
        }
      }
    }
  }

  var teacher = false;
  var room = false;
  for (final a in partnerArrivals) {
    final r = _checkArrival(
      model: model,
      arrival: a,
      peers: partnerArrivals,
      removedIds: removed,
    );
    if (r.teacher) teacher = true;
    if (r.room) room = true;
    if (teacher && room) return (teacher: true, room: true);
  }
  for (final a in swapArrivalsAtSource) {
    final r = _checkArrival(
      model: model,
      arrival: a,
      peers: swapArrivalsAtSource,
      removedIds: removed,
    );
    if (r.teacher) teacher = true;
    if (r.room) room = true;
    if (teacher && room) return (teacher: true, room: true);
  }
  return (teacher: teacher, room: room);
}

/// Cell-level conflict prediction: ANDs [predictDropConflict] across every
/// op in [availableOps]. The user has a clean option at this target if at
/// least one of the available ops produces no conflict on a given axis —
/// so the cell-level red border on that axis only fires when *every*
/// available op conflicts on that axis. Per-stripe coloring can use
/// [predictDropConflict] directly to surface which specific op is the bad
/// one.
///
/// [restrictArrivalsToSlot] is forwarded to [predictDropConflict] — used
/// for per-slot rendering on collapsed-source 2-cell drop zones.
({bool teacher, bool room}) cellConflictUnderOps({
  required TimetableDataModel model,
  required DragSession session,
  required CellKey target,
  required Set<DropOp> availableOps,
  int? restrictArrivalsToSlot,
}) {
  if (availableOps.isEmpty) return (teacher: false, room: false);
  bool? teacher;
  bool? room;
  for (final op in availableOps) {
    final r = predictDropConflict(
      model: model,
      session: session,
      target: target,
      op: op,
      restrictArrivalsToSlot: restrictArrivalsToSlot,
    );
    teacher = (teacher == null) ? r.teacher : (teacher && r.teacher);
    room = (room == null) ? r.room : (room && r.room);
    if (teacher == false && room == false) {
      return (teacher: false, room: false);
    }
  }
  return (teacher: teacher!, room: room!);
}

/// True iff [target] holds a Stunde that belongs to a coupling group and is
/// **not** part of [session]'s own partners. Every drop op is withheld on such
/// a target: replace would delete the coupled Stunde (orphaning its partner),
/// swap would relocate it (desyncing the pair), and "als 2." would make the
/// slot multi-teacher — which is forbidden on a coupled slot (coupling and
/// multi-teacher slots are mutually exclusive). The cell greys instead.
///
/// A coupled Stunde that *is* a session partner (the user is dragging the
/// couple itself) is handled by the dedicated coupled-drop path, not here.
bool targetHasForeignCoupledStunde(
  TimetableDataModel model,
  DragSession session,
  CellKey target,
) {
  final partnerIds = session.partnerIds;
  for (final s in model.cellAt(target).value.stunden) {
    if (s.couplingGroupId == null) continue;
    if (s.id != null && partnerIds.contains(s.id)) continue;
    return true;
  }
  return false;
}

/// True when [session] is the kind of source split-mode **member ops** can
/// serve: any source that stands for exactly ONE stunde. That's a plain solo
/// wall drag, a Lehrer-sidebar drag, or a **single** Pre-Plan blueprint —
/// sidebar sources behave like every other drop, minus tauschen (a phantom
/// has no source cell to swap into; gated where swap is offered). Group /
/// coupled / collapsed-pair wall drags and combined / paired blueprints are
/// multi-entity sources with no single-card semantics against one member.
bool sessionEligibleForMemberOps(DragSession session) {
  if (session.isFromSidebar) {
    return !session.preplanPaired && session.sidebarCreateMembers.length == 1;
  }
  return !session.isCoupled && !session.isGroup && !session.isMultiSlotSource;
}

/// True when replacing/swapping [member] with [session]'s dragged stunde
/// would duplicate a teacher — either inside the target cell (another member
/// of the multi-teacher slot already has the source's teacher; would violate
/// unique-teacher-per-cell) or inside [member]'s coupling group (a
/// same-teacher couple double-books the teacher — forbidden at every coupling
/// entry point, mirroring `couple()` / `groupCanAddAsExtras`). The op is
/// withheld, not shown red.
bool memberOpSharesTeacher(
  TimetableDataModel model,
  DragSession session,
  CellKey target,
  Stunde member,
) {
  final srcTeacher = session.stunde.teacherId;
  for (final s in model.cellAt(target).value.stunden) {
    if (s.id == member.id) continue;
    if (s.teacherId == srcTeacher) return true;
  }
  final memberId = member.id;
  if (memberId != null) {
    for (final pid in model.couplingPartnersOf(memberId)) {
      if (pid == memberId) continue;
      final p = model.stundeById(pid);
      if (p != null && p.teacherId == srcTeacher) return true;
    }
  }
  return false;
}

/// The coupled stunde at [target] that split-mode member ops (replace / swap
/// **one partner of a coupled pair**, keeping the partnership alive — the
/// incoming stunde adopts the group's `couplingGroupId`) would operate on, or
/// null when the feature doesn't apply:
///   * split mode ("Paare öffnen") inactive — the foreign-coupled block stays;
///   * non-klasse target (member ops are a klasse-column concept, like every
///     coupled/group drop);
///   * ineligible session (see [sessionEligibleForMemberOps]); or
///   * the op would leave the group with two members sharing a teacher
///     ([memberOpSharesTeacher]) — withheld, the cell greys instead.
Stunde? splitCoupledMemberOpTarget(
  TimetableDataModel model,
  DragSession session,
  CellKey target, {
  required bool splitModeActive,
}) {
  if (!splitModeActive) return null;
  if (target.anchor is! KlasseAnchor) return null;
  if (!sessionEligibleForMemberOps(session)) return null;
  final partnerIds = session.partnerIds;
  Stunde? member;
  for (final s in model.cellAt(target).value.stunden) {
    if (s.couplingGroupId == null) continue;
    if (s.id != null && partnerIds.contains(s.id)) continue;
    member = s;
    break;
  }
  if (member == null) return null;
  if (memberOpSharesTeacher(model, session, target, member)) return null;
  return member;
}

/// Set of drop ops available at [target] for [session]. Mirrors the
/// availability gates used by `_DropStripes._canSwap` / `_canPair` and the
/// `_OccupiedCellDropFlags.compute` branches, centralized here so cell-
/// border predictions and per-stripe tinting stay in sync.
///
/// [splitModeActive]: live "Paare öffnen" state. When set, a foreign coupled
/// stunde at the target no longer blocks everything — an eligible solo drag
/// gets member-scoped replace/swap instead (see [splitCoupledMemberOpTarget]).
Set<DropOp> availableDropOpsAt({
  required TimetableDataModel model,
  required DragSession session,
  required CellKey target,
  required CellState state,
  bool splitModeActive = false,
}) {
  // Empty target → only "move" (no stripes are rendered).
  if (state.stunden.isEmpty ||
      state.stunden.every((s) => s.id != null && session.partnerIds.contains(s.id))) {
    return const {DropOp.move};
  }
  final sameKind =
      session.sourceAnchor.runtimeType == target.anchor.runtimeType;
  // A coupled non-partner Stunde at the target blocks *every* op — replace
  // deletes it, swap relocates it, "als 2." would make the slot multi-teacher
  // on a coupled slot. Exception: split-mode member ops replace/swap just
  // that one partner while the partnership survives (the incoming stunde
  // adopts the group), so they don't orphan anything. "als 2." stays
  // withheld either way (coupling ⟂ multi-teacher).
  if (targetHasForeignCoupledStunde(model, session, target)) {
    final member = splitCoupledMemberOpTarget(
      model,
      session,
      target,
      splitModeActive: splitModeActive,
    );
    if (member == null) return const {};
    return {
      DropOp.replace,
      // Sidebar sources never swap (no source cell) — same rule as the
      // normal stripes; the phantom's placeholder KlasseAnchor('') would
      // otherwise pass the same-kind check.
      if (!session.isFromSidebar && !session.copyMode && sameKind) DropOp.swap,
    };
  }
  final ops = <DropOp>{DropOp.replace};
  if (!session.isFromSidebar &&
      !session.copyMode &&
      sameKind &&
      state.stunden.isNotEmpty) {
    ops.add(DropOp.swap);
  }
  if (target.anchor is KlasseAnchor &&
      groupCanAddAsExtras(model, session, target)) {
    ops.add(DropOp.pair);
  }
  return ops;
}

/// Back-compat wrapper that answers the original "would dropping here as
/// a plain move teacher-conflict?" question. Kept so existing callers that
/// already encode "this is the move-only path" (collapsed-pair shifted
/// slots, etc.) keep their semantics; new code should prefer
/// [predictDropConflict] / [cellConflictUnderOps].
bool wouldConflict(
  TimetableDataModel model,
  DragSession session,
  CellKey target,
) {
  return predictDropConflict(
    model: model,
    session: session,
    target: target,
    op: DropOp.move,
  ).teacher;
}

/// Recompute `state.hasConflict` while excluding stunden currently being
/// dragged. The dragged stunde and its partners are about to leave their
/// source cells, so they shouldn't make same-slot cells in *other* klassen
/// (or the source cell itself) still appear in conflict.
bool effectiveCellHasConflict(
  TimetableDataModel model,
  DragSession? session,
  CellState state,
) {
  if (session == null || !state.hasConflict) return state.hasConflict;

  final partnerIds = session.partnerIds;
  if (partnerIds.isEmpty) return state.hasConflict;

  for (final s in state.stunden) {
    if (s.id != null && partnerIds.contains(s.id)) continue;
    final bookings = model.klassenBookingTeacherAt(s.teacherId, s.day, s.slot);
    for (final klasseId in bookings) {
      if (klasseId == s.klasseId) continue;
      final cellStunden = model
          .cellAt(CellKey(klasseId, s.day, s.slot))
          .value
          .stunden;
      final hasReal = cellStunden.any(
        (x) =>
            x.teacherId == s.teacherId &&
            !partnerIds.contains(x.id) &&
            !model.attributesTimeDisjoint(s.attributeIds, x.attributeIds),
      );
      if (hasReal) return true;
    }
  }
  return false;
}

/// Per-stunde teacher-conflict flag, with the active drag's partners filtered
/// out. The model's [TimetableDataModel.stundeHasTeacherConflict] notifier
/// includes every Klasse currently booking the teacher; while a drag is in
/// flight the source stunden are about to leave their cells, so they
/// shouldn't keep the visual on for stunden that would otherwise be alone.
bool effectiveStundeHasTeacherConflict(
  TimetableDataModel model,
  DragSession? session,
  Stunde stunde,
) {
  final id = stunde.id;
  if (id == null) return false;
  final base = model.stundeHasTeacherConflict(id).value;
  if (!base) return false;
  if (session == null) return true;
  final partnerIds = session.partnerIds;
  if (partnerIds.contains(id)) return false;
  if (partnerIds.isEmpty) return true;
  // A real conflict remains when another klasse still holds a non-partner
  // stunde with the same teacher that isn't time-disjoint by attributes.
  final bookings = model.klassenBookingTeacherAt(
    stunde.teacherId,
    stunde.day,
    stunde.slot,
  );
  for (final klasseId in bookings) {
    if (klasseId == stunde.klasseId) continue;
    final cellStunden = model
        .cellAt(CellKey(klasseId, stunde.day, stunde.slot))
        .value
        .stunden;
    final hasReal = cellStunden.any(
      (x) =>
          x.teacherId == stunde.teacherId &&
          !partnerIds.contains(x.id) &&
          !model.attributesTimeDisjoint(stunde.attributeIds, x.attributeIds),
    );
    if (hasReal) return true;
  }
  return false;
}

/// Per-stunde room-conflict flag, with the active drag's partners filtered
/// out. Mirrors [effectiveStundeHasTeacherConflict] for room collisions.
bool effectiveStundeHasRoomConflict(
  TimetableDataModel model,
  DragSession? session,
  Stunde stunde,
) {
  final id = stunde.id;
  if (id == null) return false;
  final base = model.stundeHasRoomConflict(id).value;
  if (!base) return false;
  if (session == null) return true;
  final partnerIds = session.partnerIds;
  if (partnerIds.contains(id)) return false;
  if (partnerIds.isEmpty) return true;
  final klasse = model.klasseFor(stunde.klasseId).value;
  final effectiveRaumId = stunde.raumId ?? klasse?.klassenRaumId;
  if (effectiveRaumId == null) return false;
  final ids = model.stundeIdsInRoomAt(
    effectiveRaumId,
    stunde.day,
    stunde.slot,
  );
  // A real conflict remains when a non-partner stunde in another klasse
  // still shares the room and isn't time-disjoint by attributes
  // (cross-klasse only, mirroring `_recomputeRaumConflicts`).
  for (final otherId in ids) {
    if (otherId == id || partnerIds.contains(otherId)) continue;
    final other = model.stundeById(otherId);
    if (other == null) continue;
    if (other.klasseId == stunde.klasseId) continue;
    if (model.attributesTimeDisjoint(stunde.attributeIds, other.attributeIds)) {
      continue;
    }
    return true;
  }
  return false;
}

/// Back-compat wrapper that answers the original "would dropping here as
/// a plain move room-conflict?" question. Kept so the collapsed-pair
/// shifted-slot path (which still uses the move semantic explicitly)
/// keeps compiling; new code should prefer [predictDropConflict] /
/// [cellConflictUnderOps].
bool wouldRoomConflict(
  TimetableDataModel model,
  DragSession session,
  CellKey target,
) {
  return predictDropConflict(
    model: model,
    session: session,
    target: target,
    op: DropOp.move,
  ).room;
}

/// True if [target] is the home cell of any partner in [session] (including
/// the dragged stunde itself) under the §Drag uniform rule. Dropping on a
/// source cell is a no-op move, so it is rejected.
///
/// For Lehrer / Raum targets the partner must already match on the anchor
/// field (teacherId / raumId) plus (day, slot). Multi-partner sessions are
/// rejected upstream for non-klasse targets, so only the single dragged
/// stunde is checked there.
bool isSourceCell(DragSession session, CellKey target) {
  final anchor = target.anchor;
  if (anchor is KlasseAnchor) {
    for (final p in session.partners) {
      if (p.klasseId == anchor.id &&
          p.day == target.day &&
          p.slot == target.slot) {
        return true;
      }
    }
    return false;
  }
  // Non-klasse anchors only accept solo sessions.
  final s = session.stunde;
  if (s.day != target.day || s.slot != target.slot) return false;
  return switch (anchor) {
    LehrerAnchor() => s.teacherId == anchor.id,
    RaumAnchor() => (s.raumId ?? '') == anchor.id,
    KlasseAnchor() => false, // unreachable
  };
}

/// For a coupled drag: can every partner land at its shifted position without
/// leaving the grid or colliding with a non-partner Stunde?
/// Also enforces the cross-class constraint: the dragged member's klasse must
/// equal the target klasse — coupled moves never change klasse.
bool coupledTargetValid(
  TimetableDataModel model,
  DragSession session,
  CellKey target, {
  required int numDays,
  required int numSlots,
}) {
  if (!session.isCoupled) return true;
  if (target.anchor is! KlasseAnchor) return false;
  if (target.klasseId != session.stunde.klasseId) return false;
  // A coupled run anchors on an odd slot (keeps the odd-start collapse
  // convention) — mirror [coupledDropModeAt]'s guard so ghosts / move marker
  // never promise an even-slot landing the accept gate would reject.
  if (session.isCoupledRun && target.slot.isEven) return false;
  final deltaDay = target.day - session.stunde.day;
  final deltaSlot = target.slot - session.stunde.slot;
  final partnerIds = session.partnerIds;
  for (final p in session.partners) {
    final nd = p.day + deltaDay;
    final ns = p.slot + deltaSlot;
    if (nd < 1 || nd > numDays) return false;
    if (ns < 1 || ns > numSlots) return false;
    final destStunden = model.cellAt(CellKey(p.klasseId, nd, ns)).value.stunden;
    for (final s in destStunden) {
      if (!partnerIds.contains(s.id)) return false;
    }
  }
  return true;
}

/// How a **full** coupled drag may land at [target]. The whole group shifts by
/// `(target − stunde)`; each partner stays in its own klasse column and lands
/// at `(klasse, day+Δ, slot+Δ)`:
///   * [invalid] — out of grid, klasse changed, or a foreign couple at a
///     destination reaches *outside* our destination set (replace/swap there
///     would orphan/desync it). Greyed, no drop.
///   * [move] — every destination is empty (or holds only our partners). Plain
///     coupled move; drop marker + partner ghosts.
///   * [replaceSwap] — at least one destination holds non-partner content, and
///     every foreign couple touched is fully contained in our destinations.
///     Offer replace + swap, applied across *all* destinations.
enum CoupledDropMode { invalid, move, replaceSwap }

/// Destination cells of [session]'s coupled group when it lands at [target]
/// (one per partner, klasse fixed, slot/day shifted by `target − stunde`).
List<CellKey> coupledDestinations(DragSession session, CellKey target) {
  final dDay = target.day - session.stunde.day;
  final dSlot = target.slot - session.stunde.slot;
  return [
    for (final p in session.partners)
      CellKey(p.klasseId, p.day + dDay, p.slot + dSlot),
  ];
}

/// Classify a full coupled drop at [target] — see [CoupledDropMode]. Split and
/// non-coupled sessions return [CoupledDropMode.invalid] (they're handled by
/// other paths).
CoupledDropMode coupledDropModeAt(
  TimetableDataModel model,
  DragSession session,
  CellKey target, {
  required int numDays,
  required int numSlots,
}) {
  if (!session.isCoupled || session.splitCoupled) {
    return CoupledDropMode.invalid;
  }
  if (target.anchor is! KlasseAnchor) return CoupledDropMode.invalid;
  if (target.klasseId != session.stunde.klasseId) {
    return CoupledDropMode.invalid; // coupled moves never change klasse
  }
  // A coupled run anchors on an odd slot so the landing pair keeps the
  // odd-start collapse convention (odd + even re-merges into a double-height).
  if (session.isCoupledRun && target.slot.isEven) {
    return CoupledDropMode.invalid;
  }
  final dests = coupledDestinations(session, target);
  for (final key in dests) {
    if (key.day < 1 || key.day > numDays) return CoupledDropMode.invalid;
    if (key.slot < 1 || key.slot > numSlots) return CoupledDropMode.invalid;
  }
  final partnerIds = session.partnerIds;
  final destSet = dests.toSet();
  var anyOccupied = false;
  for (final key in dests) {
    for (final s in model.cellAt(key).value.stunden) {
      if (s.id == null || partnerIds.contains(s.id)) continue;
      anyOccupied = true;
      // A foreign coupled stunde here must have *every* member inside our
      // destination set, else replace/swap would dismantle it → block.
      final gid = s.couplingGroupId;
      if (gid == null) continue;
      for (final mid in model.couplingPartnersOf(s.id!)) {
        final m = model.stundeById(mid);
        if (m == null) continue;
        if (!destSet.contains(CellKey(m.klasseId, m.day, m.slot))) {
          return CoupledDropMode.invalid;
        }
      }
    }
  }
  return anyOccupied ? CoupledDropMode.replaceSwap : CoupledDropMode.move;
}

/// For a **split-coupled** drag (one group member picked up while
/// expand/"Paare öffnen" was active): the member may move to *another* klasse
/// but must stay in the **same** `(day, slot)`. Valid when:
///   * the target is a Klasse column;
///   * `target.(day, slot)` equals the source's — splitting never changes the
///     slot, so the group's same-slot invariant holds;
///   * the destination klasse is not already occupied by another group member
///     (keeps members in distinct klassen); and
///   * the destination cell holds no non-partner content (lands on an empty
///     slot, mirroring the full-coupled rule).
///
/// The other group members aren't in [session.partners] (only the dragged one
/// is), so their klassen are resolved live from the model's coupling index.
bool splitCoupledTargetValid(
  TimetableDataModel model,
  DragSession session,
  CellKey target,
) {
  if (!session.splitCoupled) return true;
  if (target.anchor is! KlasseAnchor) return false;
  final src = session.stunde;
  // Same slot only.
  if (target.day != src.day || target.slot != src.slot) return false;
  final srcId = src.id;
  // Distinct-klasse: the target klasse must not already host a *different*
  // group member. (The dragged member is leaving its own klasse.)
  if (srcId != null) {
    for (final pid in model.couplingPartnersOf(srcId)) {
      if (pid == srcId) continue;
      final p = model.stundeById(pid);
      if (p != null && p.klasseId == target.klasseId) return false;
    }
  }
  // Destination cell must be empty of non-partner content.
  for (final s in model.cellAt(target).value.stunden) {
    if (s.id != srcId) return false;
  }
  return true;
}

/// For a multi-teacher slot drag: all N partners land at [target]. Valid when
/// the target cell is empty or contains only group partners (i.e. the source
/// cell). Occupied non-source targets are handled via the drop stripes
/// (replace / tauschen / als-N+1) instead.
bool groupTargetValid(
  TimetableDataModel model,
  DragSession session,
  CellKey target,
) {
  if (!session.isGroup) return true;
  if (target.anchor is! KlasseAnchor) return false;
  final partnerIds = session.partnerIds;
  final destStunden = model.cellAt(target).value.stunden;
  for (final s in destStunden) {
    if (!partnerIds.contains(s.id)) return false;
  }
  return true;
}

/// True when no partner-teacher in [session] already exists in [target].
/// Used to gate the "als (N+1)." stripe — adding source partners as
/// additional members is only valid when no teacher collides with a
/// non-partner stunde already present at the target.
bool groupCanAddAsExtras(
  TimetableDataModel model,
  DragSession session,
  CellKey target,
) {
  final partnerIds = session.partnerIds;
  final dstStunden = model.cellAt(target).value.stunden;
  final dstTeachers = <String>{
    for (final s in dstStunden)
      if (!partnerIds.contains(s.id)) s.teacherId,
  };
  for (final p in session.partners) {
    if (dstTeachers.contains(p.teacherId)) return false;
  }
  return true;
}

/// True iff [target] is a bounds-valid odd-slot anchor for a collapsed-pair
/// drop: odd slot, with `target.slot + 1` within the wall's slot range.
/// Content (empty / occupied / matching) is irrelevant here — every
/// non-source odd slot accepts the drop, with the per-content affordances
/// chosen by [collapsedTargetHasNonPartnerContent] and the cell type that
/// renders the anchor.
///
/// P6-101: accepted on every anchor kind (klasse / lehrer / raum). Both
/// partners share the same teacher (collapsed-pair invariant), so a
/// lehrer-target drop sets both to the new teacher; a raum-target drop
/// sets both raumIds. No unique-teacher-per-cell violations arise.
bool collapsedPairTargetValid(
  DragSession session,
  CellKey target, {
  required int numSlots,
}) {
  if (!session.isMultiSlotSource) return true;
  if (target.slot.isEven) return false;
  if (target.slot + 1 > numSlots) return false;
  return true;
}

/// Hidden klasse columns the planner would want visible while [session] hovers
/// the drop slot [hoveredTarget]. Two sources, both about seeing the full
/// cross-class picture of the drop:
///
///   1. **Landing row** — the *other* klassen a multi-cell drop lands in: a
///      full coupled drag's partner klassen, or a **paired** Pre-Plan
///      blueprint's member klassen.
///   2. **Conflict partners** — the klassen holding a settled stunde the drop
///      would cross-klasse-collide with (same teacher or effective room at the
///      target slot). This is what makes a hidden conflicting class pop into
///      view so the planner can see *why* the slot is flagged red.
///
/// When such a klasse has no visible column (Custom preset, or a filtered
/// Klassen preset) its anchor is appended transiently so the planner can see
/// the whole landing row / both sides of the conflict.
///
/// Returns [KlasseAnchor]s for the related klassen that are (a) not already
/// among [visibleAnchors] and (b) still exist in the model, sorted
/// alphabetically by klasse name so the appended order is stable frame-to-frame.
/// A plain solo drag onto a non-conflicting empty slot reveals nothing.
///
/// This is **cosmetic only** — the drop itself commits via the model regardless
/// of which columns are rendered, so no drop-validation gate consults this.
List<ColumnAnchor> revealedAnchorsForHover({
  required TimetableDataModel model,
  required DragSession session,
  required CellKey hoveredTarget,
  required Iterable<ColumnAnchor> visibleAnchors,
}) {
  final related = <String>{};
  // 1. Multi-cell landing row.
  if (session.isFullCoupled) {
    for (final p in session.partners) {
      related.add(p.klasseId);
    }
  }
  if (session.preplanPaired) {
    final members = session.preplanMembers;
    if (members != null) {
      for (final m in members) {
        final id = m.klasseId;
        if (id != null) related.add(id);
      }
    }
  }
  // 2. Cross-klasse conflict partners at the hovered target.
  related.addAll(_conflictKlassenAt(model, session, hoveredTarget));
  if (related.isEmpty) return const [];

  final visibleKlasseIds = <String>{
    for (final a in visibleAnchors)
      if (a is KlasseAnchor) a.id,
  };
  final out = <KlasseAnchor>[];
  for (final id in related) {
    if (visibleKlasseIds.contains(id)) continue;
    if (model.klasseFor(id).value == null) continue;
    out.add(KlasseAnchor(id));
  }
  out.sort((a, b) {
    final na = model.klasseFor(a.id).value?.name ?? a.id;
    final nb = model.klasseFor(b.id).value?.name ?? b.id;
    return na.compareTo(nb);
  });
  return out;
}

/// Klasse ids of settled stunden the drop at [target] would cross-klasse-collide
/// with — same teacher or same effective room at the arrival slot, in a
/// *different* klasse, excluding [session]'s own partners (they're leaving their
/// source cells). Mirrors the cross-klasse rule in [predictDropConflict] /
/// `_recomputeRaumConflicts` but collects the *klassen* instead of a bool, so
/// [revealedAnchorsForHover] can surface a hidden conflicting class. Conflict
/// partners are always cross-klasse, so this only produces [KlasseAnchor]
/// candidates regardless of the target's own anchor kind.
Set<String> _conflictKlassenAt(
  TimetableDataModel model,
  DragSession session,
  CellKey target,
) {
  // Full coupled drag: every partner keeps its own klasse and shifts by
  // `(target − stunde)`. Mirror the dedicated coupled prediction so a hidden
  // class colliding at *any* partner's destination is revealed.
  if (session.isFullCoupled && target.anchor is KlasseAnchor) {
    final dDay = target.day - session.stunde.day;
    final dSlot = target.slot - session.stunde.slot;
    final partnerIds = session.partnerIds;
    final out = <String>{};
    for (final p in session.partners) {
      final a = _coupledArrival(model, p, p.day + dDay, p.slot + dSlot);
      for (final k
          in model.klassenBookingTeacherAt(a.teacherId, a.day, a.slot)) {
        if (k == a.klasseId) continue;
        final cell = model.cellAt(CellKey(k, a.day, a.slot)).value;
        final hit = cell.stunden.any((s) =>
            s.teacherId == a.teacherId &&
            (s.id == null || !partnerIds.contains(s.id)) &&
            !model.attributesTimeDisjoint(a.attributeIds, s.attributeIds));
        if (hit) out.add(k);
      }
      final room = a.effectiveRoomId;
      if (room != null) {
        for (final sid in model.stundeIdsInRoomAt(room, a.day, a.slot)) {
          if (partnerIds.contains(sid)) continue;
          final s = model.stundeById(sid);
          if (s == null) continue;
          if (s.klasseId != a.klasseId &&
              !model.attributesTimeDisjoint(a.attributeIds, s.attributeIds)) {
            out.add(s.klasseId);
          }
        }
      }
    }
    return out;
  }

  // Which source stunden actually land (same selection as predictDropConflict).
  final List<Stunde> partnersToCheck;
  if (session.isFromSidebar &&
      !session.preplanPaired &&
      (session.preplanMembers?.length ?? 0) > 1) {
    partnersToCheck = [
      for (final m in session.preplanMembers!)
        Stunde(
          klasseId: session.stunde.klasseId,
          day: session.stunde.day,
          slot: session.stunde.slot,
          teacherId: m.teacherId,
          fachId: m.fachId,
          raumId: m.raumId,
          attributeIds: m.attributeIds,
        ),
    ];
  } else if (session.isGroup || session.isMultiSlotSource) {
    partnersToCheck = session.partners;
  } else {
    partnersToCheck = [session.stunde];
  }

  final partnerIds = session.partnerIds;
  final out = <String>{};
  for (final p in partnersToCheck) {
    final dDay = session.isMultiSlotSource ? p.day - session.stunde.day : 0;
    final dSlot = session.isMultiSlotSource ? p.slot - session.stunde.slot : 0;
    final a = _reanchor(
        model, p, target.anchor, target.day + dDay, target.slot + dSlot);

    // Teacher collisions: other klassen booking this teacher at the slot, that
    // still hold a non-partner stunde with it.
    for (final k in model.klassenBookingTeacherAt(a.teacherId, a.day, a.slot)) {
      if (k == a.klasseId) continue;
      final cell = model.cellAt(CellKey(k, a.day, a.slot)).value;
      final hit = cell.stunden.any((s) =>
          s.teacherId == a.teacherId &&
          (s.id == null || !partnerIds.contains(s.id)) &&
          !model.attributesTimeDisjoint(a.attributeIds, s.attributeIds));
      if (hit) out.add(k);
    }

    // Room collisions: non-partner stunden sharing the effective room at the
    // slot, in a different klasse.
    final room = a.effectiveRoomId;
    if (room != null) {
      for (final sid in model.stundeIdsInRoomAt(room, a.day, a.slot)) {
        if (partnerIds.contains(sid)) continue;
        final s = model.stundeById(sid);
        if (s == null) continue;
        if (s.klasseId != a.klasseId &&
            !model.attributesTimeDisjoint(a.attributeIds, s.attributeIds)) {
          out.add(s.klasseId);
        }
      }
    }
  }
  return out;
}

/// True iff at least one of [oddKey] / `oddKey.slot+1` holds a stunde that is
/// not part of [session.partners]. The two non-collapsed cell types use this
/// to switch between a plain drop indicator (both slots free) and the
/// replace+tauschen overlay (any content present). The bothCollapsed case
/// never reaches here — those targets render as a collapsed pair cell which
/// renders the drop stripes directly with the als-2. stripe enabled.
bool collapsedTargetHasNonPartnerContent(
  TimetableDataModel model,
  DragSession session,
  CellKey oddKey,
) {
  final partnerIds = session.partnerIds;
  for (var offset = 0; offset <= 1; offset++) {
    final key = CellKey(oddKey.klasseId, oddKey.day, oddKey.slot + offset);
    for (final s in model.cellAt(key).value.stunden) {
      if (!partnerIds.contains(s.id)) return true;
    }
  }
  return false;
}
