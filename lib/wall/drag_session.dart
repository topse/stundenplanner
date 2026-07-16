import '../models/models.dart';
import 'column_anchor.dart';

/// One stunde to create from a sidebar / pre-plan drop: teacher (+ optional
/// fach / raum). [klasseId] is null for single/combined (use the drop
/// target's klasse) and set per-member for a **paired** blueprint, whose
/// members each land in their own class at the dropped `(day, slot)`.
typedef SidebarCreateMember = ({
  String teacherId,
  String? fachId,
  String? raumId,
  String? klasseId,
  List<String> attributeIds,
});

/// Active drag session for the wall. Non-null while a Plättchen is being
/// dragged; cells watch this to live-highlight drop conflicts.
class DragSession {
  const DragSession({
    required this.stunde,
    required this.sourceAnchor,
    required this.copyMode,
    required this.partners,
    this.sourceSlotCount = 1,
    this.isFromSidebar = false,
    this.splitCoupled = false,
    this.preplanMembers,
    this.preplanPaired = false,
    String? dragDataId,
  }) : _dragDataId = dragDataId;

  /// Factory for a Lehrer-sidebar drag — "create a new Stunde with this
  /// teacherId at wherever the user drops". The Draggable still carries
  /// a [Stunde] so existing wall `DragTarget<Stunde>`s match, but the doc
  /// is a phantom: sentinel id (`__sidebar:<teacherId>`), empty klasseId,
  /// day=0/slot=0 (out of range — every [isSourceCell] check naturally
  /// fails). Accept handlers branch on [isFromSidebar] and call
  /// `model.assign(...)` instead of moving/copying the phantom.
  factory DragSession.sidebar({required String teacherId}) {
    final phantom = Stunde(
      id: '__sidebar:$teacherId',
      klasseId: '',
      day: 0,
      slot: 0,
      teacherId: teacherId,
    );
    return DragSession(
      stunde: phantom,
      // sourceAnchor is irrelevant for sidebar drags (swap is hidden) but
      // a placeholder is required by the const constructor. Use an empty
      // KlasseAnchor that can never match any real wall cell.
      sourceAnchor: const KlasseAnchor(''),
      copyMode: false,
      partners: [phantom],
      isFromSidebar: true,
    );
  }

  /// Factory for a Pre-Plan blueprint drag — "create the blueprint's stunden
  /// wherever the user drops". Mechanically a sidebar drag ([isFromSidebar] =
  /// true, so every wall conflict/drop visual and the assign-instead-of-move
  /// routing apply unchanged). A **single** blueprint passes one member; a
  /// **combined** blueprint passes ≥2 (creating a multi-teacher slot). The
  /// phantom mirrors the *first* member so the drag visuals work; the accept
  /// handlers create every member from [sidebarCreateMembers]. [partners]
  /// stays `[phantom]` so the session reads as solo (not [isGroup]) — the
  /// member fan-out is pre-plan-specific, not the wall's move-group path.
  factory DragSession.preplanBlueprint({
    required List<SidebarCreateMember> members,
    required String dragDataId,
    bool paired = false,
  }) {
    final first = members.first;
    final phantom = Stunde(
      id: dragDataId,
      klasseId: '',
      day: 0,
      slot: 0,
      teacherId: first.teacherId,
      fachId: first.fachId,
      raumId: first.raumId,
      // Attribute-aware conflict prediction reads the phantom for a single
      // blueprint (`partnersToCheck = [session.stunde]`) — without this a
      // "1. Halbjahr" blueprint would flag red against a "2. Halbjahr" cell.
      attributeIds: first.attributeIds,
    );
    return DragSession(
      stunde: phantom,
      sourceAnchor: const KlasseAnchor(''),
      copyMode: false,
      partners: [phantom],
      isFromSidebar: true,
      dragDataId: dragDataId,
      preplanMembers: members,
      preplanPaired: paired,
    );
  }

  /// Source stunde at drag start. The model entry for `stunde.id` may have
  /// been mutated since then; use [TimetableDataModel.stundeById] on drop.
  final Stunde stunde;

  /// Column anchor of the cell the drag was *picked up* from — required so
  /// the swap handler can construct the source cell's [CellKey] and apply
  /// the uniform rule in both directions (source → target, target → source).
  /// Without this, a swap onto a Lehrer / Raum column wouldn't know which
  /// field of the target stunde to overwrite to land it back at the
  /// source's position.
  final ColumnAnchor sourceAnchor;

  /// True if CTRL was held at drag start → duplicate instead of move.
  final bool copyMode;

  /// Partners snapshot at drag start (always includes [stunde]). Three sources:
  ///   * coupling-group members — each at its own cell; the drop shifts every
  ///     partner by the same (Δday, Δslot) derived from the target.
  ///   * multi-teacher slot group — every other stunde in the same source cell
  ///     ((klasseId, day, slot)). All partners land at the target cell as one.
  ///   * multi-slot run (today: collapsed pair; tomorrow: any run length) —
  ///     all stunden from every slot covered by the source [CellRun];
  ///     [sourceSlotCount] is that run's length.
  /// Coupling and group are mutually exclusive: a coupled drag never picks up
  /// same-slot partners (coupling semantics dominate).
  final List<Stunde> partners;

  /// Number of consecutive slots the drag source spans (the source
  /// [CellRun.slots.length]). 1 for a regular single-slot drag, 2 for a
  /// collapsed pair (today's only multi-slot case), 3+ for a future longer
  /// run. Drop validity and stripe behavior branch on this — see
  /// [isMultiSlotSource].
  final int sourceSlotCount;

  /// True when the drag picked up more than one consecutive slot **and the run
  /// is not coupled** — i.e. a plain collapsed pair (or, in the future, a longer
  /// run) handled by the collapsed-pair drop paths. A *coupled* run
  /// ([isCoupledRun]) is routed through the full-coupled machinery instead, so
  /// it is deliberately excluded here to keep the two paths unambiguous. Drops
  /// are only valid on a target slot whose source-relative range stays in range
  /// of the day's slot count.
  bool get isMultiSlotSource => sourceSlotCount > 1 && !isCoupled;

  /// True iff the drag originated from the Lehrer sidebar — a virtual
  /// "create a new Stunde for this teacher" drag, not a move/copy of an
  /// existing stunde. [stunde] is a phantom carrying only the teacherId
  /// (see [DragSession.sidebar]); the sentinel id is matched by every
  /// existing `DragTarget<Stunde>` filter so the wall's drag visuals work
  /// unchanged, while accept handlers (`acceptDrop`, `_DropStripes`)
  /// branch on this flag to call `model.assign(...)` instead of
  /// looking the phantom up in `_stundenById`.
  final bool isFromSidebar;

  /// True when the drag picked up **one** member of a coupling group while
  /// expand/"Paare öffnen" was active (the "Split" gesture). Instead of moving
  /// the whole group as a unit, only [stunde] travels — and it is constrained
  /// to land in another klasse at the **same** `(day, slot)` (validated by
  /// `splitCoupledTargetValid`), so the group's same-slot / distinct-klasse
  /// invariant survives. [partners] holds just [stunde]; the other members
  /// stay put and aren't moved.
  final bool splitCoupled;

  /// Non-null for a Pre-Plan blueprint drag: every stunde to create on drop
  /// (one entry for a single blueprint, ≥2 for a combined one). Null for a
  /// plain Lehrer-sidebar drag and all wall-internal drags.
  final List<SidebarCreateMember>? preplanMembers;

  /// True for a **paired** blueprint drag: the [preplanMembers] span distinct
  /// klassen and the accept path creates one stunde per member at the dropped
  /// `(day, slot)` then `couple()`s them. False for single/combined (members
  /// all land in the drop target's klasse).
  final bool preplanPaired;

  /// The stunden a sidebar/pre-plan drop should create. For a pre-plan
  /// blueprint this is [preplanMembers]; for a plain Lehrer-sidebar drag it's
  /// the single phantom teacher (+ null fach/raum) — so the three sidebar
  /// accept sites can loop uniformly over this list.
  List<SidebarCreateMember> get sidebarCreateMembers =>
      preplanMembers ??
      [
        (
          teacherId: stunde.teacherId,
          fachId: stunde.fachId,
          raumId: stunde.raumId,
          klasseId: null,
          attributeIds: const <String>[],
        ),
      ];

  /// Id of the Stunde the **source Draggable carries as its `data`** — i.e.
  /// the source cell's *first* stunde, captured at build time. Drop-zone
  /// `onWillAccept` gates must match `d.data.id` against this, **not**
  /// [stunde.id]: [stunde] is the *hit-tested* anchor (which teacher the
  /// pointer actually grabbed), and that differs from the build-time `data`
  /// whenever a non-first teacher in a multi-teacher cell is grabbed. Gating
  /// on [stunde.id] there silently rejected every drop ("grab the 2nd teacher
  /// of a pair → no drop zones"). Falls back to [stunde.id] for sessions built
  /// without an explicit data id (sidebar phantom, tests).
  String? get dragDataId => _dragDataId ?? stunde.id;
  final String? _dragDataId;

  bool get isCoupled => stunde.couplingGroupId != null;

  /// A coupled drag that moves the whole group as a unit (all partners shift
  /// by one `(Δday, Δslot)`, klasse fixed). The default coupled pickup;
  /// contrast [splitCoupled], which moves a single member to another klasse.
  bool get isFullCoupled => isCoupled && !splitCoupled;

  /// True for a **coupled run**: a collapsed double-height cell whose two slots
  /// are each their own cross-class coupling group (symmetric pairing). The
  /// drag spans `sourceSlotCount` slots × the coupled klassen, so [partners]
  /// holds every member across both slots and both columns. Routed through the
  /// full-coupled drop machinery (destinations / replace / swap) rather than the
  /// plain collapsed-pair paths — hence [isMultiSlotSource] excludes it.
  bool get isCoupledRun => isCoupled && !splitCoupled && sourceSlotCount > 1;

  /// True for a multi-teacher slot drag: ≥2 partners in the same source cell.
  /// Distinct from [isCoupled] (cross-cell partners) and [isMultiSlotSource]
  /// (cross-slot partners). N=1 is a plain single-stunde drag.
  bool get isGroup => !isCoupled && !isMultiSlotSource && partners.length > 1;

  /// Snapshot of every partner's stunde id, with nulls filtered. Conflict and
  /// validation helpers use this to exclude the drag's own partners (they're
  /// about to leave their source cells, so they shouldn't count as collisions
  /// at the target). Centralized here so every call site agrees on the
  /// null-handling — a freshly-built session before persistence has null ids,
  /// and a `{for (p in partners) p.id}` literal would silently let those nulls
  /// into the set.
  Set<String> get partnerIds => {
        for (final p in partners)
          if (p.id != null) p.id!,
      };
}
