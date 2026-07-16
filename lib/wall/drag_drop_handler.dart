import 'package:logging/logging.dart';

import '../models/models.dart';
import 'cell_key.dart';
import 'column_anchor.dart';
import 'drag_session.dart';
import 'drag_validation.dart';
import 'short_id.dart';
import 'timetable_data_model.dart';

final _log = Logger('DragDropHandler');

/// Unlocks every partner from the drag session. Always called from a
/// `finally` so a thrown write path doesn't leak locks. Idempotent per id —
/// safe to call again from [Draggable.onDragEnd].
void _unlockAll(TimetableDataModel model, DragSession session) {
  for (final p in session.partners) {
    final id = p.id;
    if (id != null) model.unlock(id);
  }
}

/// Paired-blueprint drop: create one stunde per member in its **own** klasse
/// at the dropped `(day, slot)`, then `couple()` them into a cross-class
/// group. Withheld (no-op) unless every member's target cell is empty — the
/// coupling invariant forbids coupling a stunde that shares its slot with
/// another teacher, so a partial/occupied drop would otherwise throw.
Future<void> acceptPreplanPaired(
  TimetableDataModel model,
  CellKey target,
  List<SidebarCreateMember> members,
) async {
  // Withhold if two members share a teacher — coupling the same teacher
  // across classes double-books them, and `model.couple` below would throw.
  final seenTeachers = <String>{};
  for (final m in members) {
    if (!seenTeachers.add(m.teacherId)) {
      _log.info('acceptDrop: paired drop withheld — duplicate teacher');
      return;
    }
  }
  for (final m in members) {
    final k = m.klasseId ?? target.klasseId;
    final occupied =
        model.cellAt(CellKey(k, target.day, target.slot)).value.stunden;
    if (occupied.isNotEmpty) {
      _log.info('acceptDrop: paired drop withheld — cell $k occupied');
      return;
    }
  }
  _log.info(
    'acceptDrop: paired create ${members.length} member(s) '
    'd=${target.day} s=${target.slot}',
  );
  await model.recordUndoable('Vorplanung ablegen (Kopplung)', () async {
    final created = <Stunde>[];
    for (final m in members) {
      created.add(await model.assign(
        klasseId: m.klasseId ?? target.klasseId,
        day: target.day,
        slot: target.slot,
        teacherId: m.teacherId,
        fachId: m.fachId,
        raumId: m.raumId,
        attributeIds: m.attributeIds,
      ));
    }
    await model.couple(created);
  });
}

/// Apply the user's drop intent for [session] at [target]. Dispatches by
/// session kind:
///   * collapsedPair → [movePartnersBy] for empty target
///   * group → move/copy each partner to [target]
///   * solo / coupled → single move/copy on the anchor stunde (the repository
///     shifts coupling partners itself)
///
/// Always unlocks every partner that was locked at drag-start in a
/// `finally` block, so buffered change-feed entries flush even if the
/// Draggable callback is skipped.
Future<void> acceptDrop(
  TimetableDataModel model,
  CellKey target,
  DragSession session,
) async {
  // Sidebar drag = create a new Stunde for the dragged teacher. The
  // phantom in [session.stunde] is not in the model, so the move/copy
  // paths below would no-op; route to assign() instead. Non-klasse
  // targets are already filtered out at the cell level — guard here too
  // for safety. No locks were ever taken for the phantom, so no unlock.
  if (session.isFromSidebar) {
    if (target.anchor is! KlasseAnchor) return;
    final members = session.sidebarCreateMembers;
    if (session.preplanPaired) {
      await acceptPreplanPaired(model, target, members);
      return;
    }
    _log.info(
      'acceptDrop: sidebar create ${members.length} member(s) '
      '→ ${target.klasseId} d=${target.day} s=${target.slot}',
    );
    // One member (Lehrer sidebar / single blueprint) → one assign. Combined
    // blueprint → N multi-teacher stunden in the (empty/valid) target cell,
    // grouped into a single undo step.
    await model.recordUndoable('Vorplanung ablegen', () async {
      for (final m in members) {
        await model.assign(
          klasseId: target.klasseId,
          day: target.day,
          slot: target.slot,
          teacherId: m.teacherId,
          fachId: m.fachId,
          raumId: m.raumId,
          attributeIds: m.attributeIds,
        );
      }
    });
    return;
  }
  // Non-klasse targets: solo + collapsed-pair use the uniform rule
  // (P6-101). Coupled and group sessions on Lehrer/Raum targets stay
  // deferred — coupled has cross-klasse semantics that don't map cleanly
  // to a single-cell drop, and group on a lehrer column would collapse
  // every partner onto one teacher (violating unique-teacher-per-cell).
  if (target.anchor is! KlasseAnchor) {
    if (session.isCoupled || session.isGroup) {
      _log.info(
        'acceptDrop: non-klasse target rejects ${session.isCoupled ? "coupled" : "group"} session',
      );
      _unlockAll(model, session);
      return;
    }
    if (session.isMultiSlotSource) {
      _log.info(
        'acceptDrop: uniform-rule collapsedPair ${session.copyMode ? "copy" : "move"} '
        'target=${target.anchor} d=${target.day} s=${target.slot}',
      );
      try {
        await model.withSuppressedSanityChecks(
          () => _moveCollapsedPartnersUniform(model, session, target),
        );
      } finally {
        _unlockAll(model, session);
      }
      return;
    }
    _log.info(
      'acceptDrop: uniform-rule ${session.copyMode ? "copy" : "move"} '
      'target=${target.anchor} d=${target.day} s=${target.slot}',
    );
    try {
      final current = model.stundeById(session.stunde.id!);
      if (current == null) return;
      if (session.copyMode) {
        await model.copyStundeToCell(current, target);
      } else {
        await model.moveStundeToCell(current, target);
      }
    } finally {
      _unlockAll(model, session);
    }
    return;
  }
  final kind = session.isMultiSlotSource
      ? 'collapsedPair'
      : session.splitCoupled
      ? 'splitCoupled'
      : session.isCoupled
      ? 'coupled'
      : session.isGroup
      ? 'group'
      : 'solo';
  _log.info(
    'acceptDrop: kind=$kind copy=${session.copyMode} '
    'target=${shortId(target.klasseId)} d=${target.day} s=${target.slot} '
    'partners=${session.partners.length}',
  );
  try {
    if (session.isMultiSlotSource) {
      // Each partner shifts by (Δday, Δslot) = (target - anchor). Sanity
      // checks are suppressed for the duration because sequential per-stunde
      // moves can create transient duplicate-teacher states; the final
      // check after the batch verifies the end state.
      await model.withSuppressedSanityChecks(
        () => movePartnersBy(model, session, target),
      );
      return;
    }
    if (session.isGroup) {
      // Move (or copy) every group partner to the target cell. Writes run in
      // parallel — each partner is a distinct doc so the puts don't race.
      await model.withSuppressedSanityChecks(() async {
        final futures = <Future<void>>[];
        for (final partner in session.partners) {
          final latest = model.stundeById(partner.id!);
          if (latest == null) continue;
          futures.add(
            session.copyMode
                ? model.copy(
                    latest,
                    toKlasseId: target.klasseId,
                    toDay: target.day,
                    toSlot: target.slot,
                  )
                : model.move(
                    latest,
                    toKlasseId: target.klasseId,
                    toDay: target.day,
                    toSlot: target.slot,
                  ),
          );
        }
        await Future.wait(futures);
      });
      return;
    }
    if (session.splitCoupled) {
      // Split-coupled drag: only this member moves, to another klasse at the
      // SAME (day, slot). Route through the uniform-rule solo path (which
      // preserves couplingGroupId) — NOT model.move(), which would fan the
      // shift out to every group member. Validity (same slot, distinct klasse,
      // empty target) is enforced by `splitCoupledTargetValid` at the cell.
      final current = model.stundeById(session.stunde.id!);
      if (current == null) return;
      if (session.copyMode) {
        await model.copyStundeToCell(current, target);
      } else {
        await model.moveStundeToCell(current, target);
      }
      _log.fine('acceptDrop: split-coupled write complete');
      return;
    }
    // Single / coupled drag: the repository shifts coupling partners itself.
    final current = model.stundeById(session.stunde.id!);
    if (current == null) {
      _log.warning(
        'acceptDrop: source ${shortId(session.stunde.id)} '
        'vanished before write (tombstone)',
      );
      // Overwrite SnackBar is already shown via AppEvents from unlock.
      return;
    }
    final dDay = target.day - session.stunde.day;
    final dSlot = target.slot - session.stunde.slot;
    if (session.copyMode) {
      if (session.isCoupled && !session.splitCoupled) {
        // Full coupled copy → duplicate every member, re-coupling the copies.
        // [copyCoupledMembers] handles both a single-slot couple (one group)
        // and a coupled run (two groups) from `session.partners`; plain copy
        // would duplicate only `current` and drop the coupling.
        await model.copyCoupledMembers(
          session.partners,
          dDay: dDay,
          dSlot: dSlot,
        );
      } else {
        await model.copy(
          current,
          toKlasseId: target.klasseId,
          toDay: target.day,
          toSlot: target.slot,
        );
      }
    } else if (session.isCoupled && !session.splitCoupled) {
      // Full coupled move → shift every member (single-slot couple OR coupled
      // run spanning two groups). [model.move] fans out only a single
      // couplingGroupId, leaving a run's second slot behind.
      await model.moveCoupledMembers(
        session.partners,
        dDay: dDay,
        dSlot: dSlot,
      );
    } else {
      await model.move(
        current,
        toKlasseId: target.klasseId,
        toDay: target.day,
        toSlot: target.slot,
      );
    }
    _log.fine('acceptDrop: $kind write complete');
  } finally {
    // Unlock every partner we locked at drag-start. Tying the unlock to the
    // write path (instead of only to Draggable.onDragEnd) guarantees buffered
    // change-feed entries flush even if the Draggable callback is skipped —
    // e.g. when the source Plättchen is unmounted before the gesture
    // completes. onDragEnd still unlocks for the canceled-drag case; unlock
    // is idempotent per id, so the overlap is harmless.
    for (final p in session.partners) {
      final id = p.id;
      if (id != null) model.unlock(id);
    }
  }
}

/// Writes [session.stunde] into [oddKey] and [evenKey] so that the target
/// collapsed pair ends up with identical content in both slots (preserving
/// the collapse).
///
/// Non-copy mode: `move` to odd slot in parallel with `copy` to even slot.
/// Copy mode: two `copy`s in parallel.
///
/// The two writes touch disjoint docs (move updates the source; copy creates
/// a fresh uuid), and `copy` only reads `teacherId`/`fachId` from the source
/// — neither of which `move` mutates — so running them concurrently is safe.
Future<void> writeSourceToRunSlots(
  TimetableDataModel model,
  DragSession session,
  List<CellKey> keys,
) async {
  if (keys.isEmpty) return;

  // Sidebar / Pre-Plan source: the phantom isn't in `_stundenById`, so a
  // move/copy of it is a no-op. Create the blueprint's members directly in
  // *every* run slot instead (mirrors the single-cell sidebar assign). Without
  // this, replacing a collapsed run from the sidebar cleared the run but never
  // repopulated it (#21).
  if (session.isFromSidebar) {
    final futures = <Future<void>>[
      for (final k in keys)
        for (final m in session.sidebarCreateMembers)
          model.assign(
            klasseId: k.klasseId,
            day: k.day,
            slot: k.slot,
            teacherId: m.teacherId,
            fachId: m.fachId,
            raumId: m.raumId,
            attributeIds: m.attributeIds,
          ),
    ];
    await Future.wait(futures);
    return;
  }

  final current = model.stundeById(session.stunde.id!);
  if (current == null) return; // tombstone; AppEvents already shown by unlock

  // First slot: move (or copy if copyMode); every other slot: always copy
  // (the run needs N independent stunde docs and the source can only end
  // up at one of them, so the rest must be fresh copies). Writes touch
  // disjoint docs and `copy` only reads `teacherId`/`fachId` from the
  // source — neither of which `move` mutates — so they run in parallel.
  await Future.wait([
    session.copyMode
        ? model.copy(
            current,
            toKlasseId: keys.first.klasseId,
            toDay: keys.first.day,
            toSlot: keys.first.slot,
          )
        : model.move(
            current,
            toKlasseId: keys.first.klasseId,
            toDay: keys.first.day,
            toSlot: keys.first.slot,
          ),
    for (final k in keys.skip(1))
      model.copy(
        current,
        toKlasseId: k.klasseId,
        toDay: k.day,
        toSlot: k.slot,
      ),
  ]);
}

/// P6-101: collapsed-pair drop on a Lehrer / Raum target. Each partner
/// maps to a cell of the same anchor kind, with day/slot shifted by the
/// (target - source.anchor) delta. The uniform rule on each per-partner
/// write changes exactly the target-kind field; klasse + the other two
/// fields stay on each partner's source values.
///
/// Writes are issued in parallel — partners are distinct docs and the
/// non-klasse path doesn't need swap-style sequencing.
Future<void> _moveCollapsedPartnersUniform(
  TimetableDataModel model,
  DragSession session,
  CellKey target,
) async {
  final anchorDay = session.stunde.day;
  final anchorSlot = session.stunde.slot;
  final futures = <Future<void>>[];
  for (final partner in session.partners) {
    final partnerId = partner.id;
    if (partnerId == null) continue;
    final latest = model.stundeById(partnerId);
    if (latest == null) continue;
    final shiftedDay = target.day + (partner.day - anchorDay);
    final shiftedSlot = target.slot + (partner.slot - anchorSlot);
    final shiftedKey = CellKey.of(target.anchor, shiftedDay, shiftedSlot);
    futures.add(
      session.copyMode
          ? model.copyStundeToCell(latest, shiftedKey)
          : model.moveStundeToCell(latest, shiftedKey),
    );
  }
  await Future.wait(futures);
}

/// Shifts every [session.partners] entry by `(Δday, Δslot)` derived from
/// `target - session.stunde`. Each partner lands at `(target.klasseId,
/// shifted day, shifted slot)`.
///
/// Used by the collapsed-pair drag flow: by [acceptDrop] for empty targets
/// and by the collapsed drop stripes' replace handler for occupied
/// collapsed targets.
Future<void> movePartnersBy(
  TimetableDataModel model,
  DragSession session,
  CellKey target,
) async {
  final anchorDay = session.stunde.day;
  final anchorSlot = session.stunde.slot;
  _log.info(
    'movePartnersBy: partners=${session.partners.length} '
    'anchor=${shortId(session.stunde.id)} '
    'anchorPos=(d=$anchorDay s=$anchorSlot) '
    'target=(k=${shortId(target.klasseId)} d=${target.day} s=${target.slot}) '
    'copy=${session.copyMode}',
  );
  // Each partner is a distinct doc; fire all writes in parallel.
  final futures = <Future<void>>[];
  for (final partner in session.partners) {
    final partnerId = partner.id;
    if (partnerId == null) {
      _log.warning('movePartnersBy: partner has null id; skipping');
      continue;
    }
    final latest = model.stundeById(partnerId);
    if (latest == null) {
      _log.warning(
        'movePartnersBy: partner ${shortId(partnerId)} '
        'vanished from index before move (snapshot was '
        'k=${shortId(partner.klasseId)} d=${partner.day} '
        's=${partner.slot}); skipping',
      );
      continue;
    }
    final newDay = target.day + (partner.day - anchorDay);
    final newSlot = target.slot + (partner.slot - anchorSlot);
    _log.fine(
      'movePartnersBy: ${session.copyMode ? 'copy' : 'move'} '
      '${shortId(partnerId)} '
      'from (k=${shortId(latest.klasseId)} d=${latest.day} '
      's=${latest.slot}) '
      'to (k=${shortId(target.klasseId)} d=$newDay s=$newSlot)',
    );
    futures.add(
      session.copyMode
          ? model.copy(
              latest,
              toKlasseId: target.klasseId,
              toDay: newDay,
              toSlot: newSlot,
            )
          : model.move(
              latest,
              toKlasseId: target.klasseId,
              toDay: newDay,
              toSlot: newSlot,
            ),
    );
  }
  await Future.wait(futures);
  _log.info('movePartnersBy: done');
}

/// Coupled **replace**: clear every destination of its non-partner content,
/// then move the whole couple by `(target − stunde)`. Pre-validated by
/// [coupledDropModeAt] == [CoupledDropMode.replaceSwap], which guarantees any
/// foreign couple at a destination is fully contained there — so deleting all
/// the destinations' content removes such a couple wholesale (no orphan).
///
/// Sanity is suppressed for the batch: deleting members and the group move
/// pass through transient states the per-batch checks would otherwise trip.
Future<void> coupledReplace(
  TimetableDataModel model,
  DragSession session,
  CellKey target,
) async {
  final partnerIds = session.partnerIds;
  final dests = coupledDestinations(session, target);
  _log.info(
    'coupledReplace: ${session.partners.length} partners → '
    'target k=${target.klasseId} d=${target.day} s=${target.slot} '
    'dests=${[for (final k in dests) 's${k.slot}'].join(',')}',
  );
  final dDay = target.day - session.stunde.day;
  final dSlot = target.slot - session.stunde.slot;
  await model.withSuppressedSanityChecks(() async {
    for (final key in dests) {
      for (final s in [...model.cellAt(key).value.stunden]) {
        if (!partnerIds.contains(s.id)) await model.deleteStunde(s);
      }
    }
    // Shift every member (single-slot couple OR coupled run's two groups).
    // [model.move] would fan out only one couplingGroupId.
    await model.moveCoupledMembers(session.partners, dDay: dDay, dSlot: dSlot);
  });
}

/// Coupled **swap**: per-stunde (no group fan-out). Phase 1 moves every
/// destination's non-partner content to the matching *source* cell (same
/// klasse, the partner's original slot); phase 2 moves every partner to its
/// destination. Each stunde is moved individually via [moveStundeToCell] so
/// its `couplingGroupId` is preserved — so our couple and any fully-contained
/// foreign couple both end up at a single consistent slot, staying valid.
/// Using [TimetableDataModel.move] here instead would fan a coupled member's
/// shift out to its partners and double-handle them.
Future<void> coupledSwap(
  TimetableDataModel model,
  DragSession session,
  CellKey target,
) async {
  final partnerIds = session.partnerIds;
  final dDay = target.day - session.stunde.day;
  final dSlot = target.slot - session.stunde.slot;
  _log.info(
    'coupledSwap: ${session.partners.length} partners ↔ '
    'target k=${target.klasseId} d=${target.day} s=${target.slot}',
  );
  await model.withSuppressedSanityChecks(() async {
    // Phase 1: dest non-partner content → source cell (reverse shift).
    for (final p in session.partners) {
      final destKey = CellKey(p.klasseId, p.day + dDay, p.slot + dSlot);
      final srcKey = CellKey(p.klasseId, p.day, p.slot);
      for (final s in [...model.cellAt(destKey).value.stunden]) {
        if (partnerIds.contains(s.id)) continue;
        final latest = model.stundeById(s.id!);
        if (latest != null) await model.moveStundeToCell(latest, srcKey);
      }
    }
    // Phase 2: partners → destinations.
    for (final p in session.partners) {
      final pid = p.id;
      if (pid == null) continue;
      final latest = model.stundeById(pid);
      if (latest == null) continue;
      await model.moveStundeToCell(
        latest,
        CellKey(p.klasseId, p.day + dDay, p.slot + dSlot),
      );
    }
  });
}

/// Split-mode ("Paare öffnen") member **replace**: the dragged source takes
/// the place of the target-cell member [memberId] — for a coupled partner it
/// adopts the coupling group, so the partnership survives with the new
/// teacher/fach/raum; for a multi-teacher member the rest of the cell stays
/// untouched. A sidebar / single-blueprint source *creates* the replacement
/// stunde (same assign path as every other sidebar drop) instead of moving an
/// existing doc. Live-reads all docs at drop time (Live State Reads); no-ops
/// with a log when one vanished mid-drag.
Future<void> splitMemberReplace(
  TimetableDataModel model,
  DragSession session,
  CellKey target,
  String memberId,
) async {
  final member = model.stundeById(memberId);
  if (member == null) {
    _log.warning('splitMemberReplace: member vanished; skipping');
    return;
  }
  if (session.isFromSidebar) {
    // Eligibility ([sessionEligibleForMemberOps]) guarantees exactly one
    // create-member here. Delete + assign share one bracket = one undo entry.
    final m = session.sidebarCreateMembers.single;
    _log.info(
      'splitMemberReplace (sidebar): teacher=${shortId(m.teacherId)} '
      '→ member=${shortId(memberId)} '
      '(k=${shortId(member.klasseId)} d=${member.day} s=${member.slot}) '
      'coupling=${member.couplingGroupId ?? "-"}',
    );
    await model.withSuppressedSanityChecks(() async {
      await model.deleteStunde(member);
      await model.assign(
        klasseId: member.klasseId,
        day: member.day,
        slot: member.slot,
        teacherId: m.teacherId,
        fachId: m.fachId,
        raumId: m.raumId,
        attributeIds: m.attributeIds,
        couplingGroupId: member.couplingGroupId,
      );
    });
    return;
  }
  final sourceId = session.stunde.id;
  final source = sourceId == null ? null : model.stundeById(sourceId);
  if (source == null) {
    _log.warning('splitMemberReplace: source vanished; skipping');
    return;
  }
  _log.info(
    'splitMemberReplace: src=${shortId(sourceId)} '
    '→ member=${shortId(memberId)} '
    '(k=${shortId(member.klasseId)} d=${member.day} s=${member.slot}) '
    'coupling=${member.couplingGroupId ?? "-"} copy=${session.copyMode}',
  );
  await model.replaceCellMember(
    member: member,
    source: source,
    copy: session.copyMode,
  );
}

/// Split-mode member **swap**: the target-cell member [memberId] moves to the
/// drag's source cell (leaving its coupling group, if any) and the dragged
/// stunde takes the member's place (joining that group). Source cell key is
/// derived from the session's source anchor — same rule as
/// `_DropStripes._swap`. Not offered in copy mode (a swap-copy has no clean
/// semantic).
Future<void> splitMemberSwap(
  TimetableDataModel model,
  DragSession session,
  CellKey target,
  String memberId,
) async {
  // Sidebar phantoms have no source cell — the swap zones are never offered
  // for them; this is a defensive no-op should one slip through.
  if (session.isFromSidebar) return;
  final member = model.stundeById(memberId);
  final sourceId = session.stunde.id;
  final source = sourceId == null ? null : model.stundeById(sourceId);
  if (member == null || source == null) {
    _log.warning('splitMemberSwap: member/source vanished; skipping');
    return;
  }
  final src = session.stunde;
  final srcKey = CellKey.of(session.sourceAnchor, src.day, src.slot);
  _log.info(
    'splitMemberSwap: src=${shortId(sourceId)} '
    '↔ member=${shortId(memberId)} '
    '(k=${shortId(member.klasseId)} d=${member.day} s=${member.slot}) '
    'coupling=${member.couplingGroupId ?? "-"}',
  );
  await model.swapCellMember(member: member, source: source, sourceCell: srcKey);
}

/// Swaps the contents of [srcKey] and [dstKey], handling asymmetric shapes.
/// Source partners at [srcKey] move to [dstKey], and any non-partner stunden
/// currently at [dstKey] move back to [srcKey]. When one side is empty the
/// move is one-way.
///
/// Used by "tauschen" on collapsed-pair targets (one slot pair at a time).
Future<void> swapSingleSlot(
  TimetableDataModel model,
  DragSession session,
  CellKey srcKey,
  CellKey dstKey,
) async {
  final srcPartners = [
    for (final p in session.partners)
      if (p.klasseId == srcKey.klasseId &&
          p.day == srcKey.day &&
          p.slot == srcKey.slot)
        p,
  ];
  final liveDst = [...model.cellAt(dstKey).value.stunden];

  // Move every dst stunde → src first, then every src partner → dst. The
  // two phases must stay sequential — running them all in parallel would
  // place src and dst docs at the same cell simultaneously, which the
  // unique-teacher-per-cell invariant rejects. Within each phase the writes
  // are independent docs and run concurrently. The intermediate state may
  // transiently hold both at the same cell; callers wrap this in
  // withSuppressedSanityChecks.
  await Future.wait([
    for (final dstStunde in liveDst)
      if (model.stundeById(dstStunde.id!) case final dstLatest?)
        model.move(
          dstLatest,
          toKlasseId: srcKey.klasseId,
          toDay: srcKey.day,
          toSlot: srcKey.slot,
        ),
  ]);
  await Future.wait([
    for (final srcStunde in srcPartners)
      if (model.stundeById(srcStunde.id!) case final srcLatest?)
        model.move(
          srcLatest,
          toKlasseId: dstKey.klasseId,
          toDay: dstKey.day,
          toSlot: dstKey.slot,
        ),
  ]);
}
