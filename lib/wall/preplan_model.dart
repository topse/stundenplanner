import 'dart:async';

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:uuid/uuid.dart';

import '../db/write_conflict.dart';
import '../models/models.dart';
import 'preplan_logic.dart';
import 'timetable_data_model.dart';

final _log = Logger('PreplanModel');

/// One row in a class sidebar's pre-planning table: either a real
/// [PreplanBlueprint] (`blueprint != null`) or a synthetic *virtual* entry
/// (wall content with no blueprint; `planned == 0`). [real] is the matched
/// wall count (raw + weighted).
class PreplanRow {
  PreplanRow({
    required this.kind,
    required this.members,
    required this.planned,
    required this.real,
    this.blueprint,
  });

  final BlueprintKind kind;
  final List<MemberKey> members;
  final int planned;
  final RealCount real;

  /// `null` for a virtual entry — materialise it by setting planned > 0.
  final PreplanBlueprint? blueprint;

  bool get isVirtual => blueprint == null;
}

/// Reactive owner of the Pre-Plan (Vorplanung) blueprint store.
///
/// Deliberately separate from [TimetableDataModel]: blueprints never flow
/// through the wall's optimistic Stunde write paths. This model keeps its own
/// blueprint set fresh (changes feed), projects the wall into
/// blueprint-shaped occurrences (read-only, via [TimetableDataModel.allStunden]
/// + [TimetableDataModel.stundeValue]) for the "real count" side, and persists
/// edits conflict-tolerantly (admin-style — dropped on a 409, re-synced by the
/// feed; **not** wall-undoable).
///
/// All reactive consumers listen to [revision] (a monotonic tick bumped on any
/// blueprint *or* wall change) and then call the synchronous compute methods
/// ([rowsForKlasse], [plannedFor], [realFor]).
class PreplanModel {
  PreplanModel({
    required DartCouchDb db,
    required TimetableDataModel wall,
    Stream<ChangeEntry>? testChanges,
  })  : _db = db,
        _wall = wall,
        _testChanges = testChanges;

  final DartCouchDb _db;
  final TimetableDataModel _wall;
  final Stream<ChangeEntry>? _testChanges;
  static const _uuid = Uuid();

  final Map<String, PreplanBlueprint> _blueprints = {};
  StreamSubscription<dynamic>? _changesSub;

  final ValueNotifier<int> _revision = ValueNotifier(0);

  /// Bumped on any blueprint change (local or remote) and on any wall stunde
  /// change. Reactive UI rebuilds from this, then reads the compute methods.
  ValueListenable<int> get revision => _revision;

  /// Cached wall projection, refreshed on each wall tick.
  Map<BlueprintSignature, RealCount> _realBySignature = const {};
  Map<(String, String), RealCount> _realByTeacherKlasse = const {};

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  Future<void> init() async {
    // Seed the blueprint set. `blueprintsByKlasse` emits one row per member
    // class, so a paired blueprint appears multiple times — dedupe by id.
    final seq = await _db.changes(feedmode: FeedMode.normal, since: '0').first;
    final sinceSeq = seq.normal!.lastSeq;
    final result = await _db.query(
      'stundenplanner/blueprintsByKlasse',
      includeDocs: true,
    );
    if (result != null) {
      for (final row in result.rows) {
        if (row.doc is PreplanBlueprint) {
          final b = row.doc as PreplanBlueprint;
          _blueprints[b.id!] = b;
        }
      }
    }

    _recomputeWallProjection();
    _wall.stundenRevision.addListener(_onWallChanged);

    if (_testChanges case final testStream?) {
      _changesSub = testStream.listen(_onChangeEntry);
    } else {
      _changesSub = _db
          .changes(
            feedmode: FeedMode.continuous,
            since: sinceSeq,
            includeDocs: true,
          )
          .listen(
            (result) {
              if (result.type == ChangesResultType.continuous &&
                  result.continuous != null) {
                _onChangeEntry(result.continuous!);
              }
            },
            // Same rationale as the wall model's feed: a logout closes the
            // HTTP client mid-stream and a network loss is handled by the
            // connectionState guard — log instead of an unhandled zone error.
            onError: (Object e, StackTrace st) =>
                _log.warning('continuous changes feed closed with error', e, st),
          );
    }
    _revision.value++;
  }

  void dispose() {
    _wall.stundenRevision.removeListener(_onWallChanged);
    _changesSub?.cancel();
    _revision.dispose();
  }

  // ── Reactive plumbing ───────────────────────────────────────────────────────

  void _onWallChanged() {
    _recomputeWallProjection();
    _revision.value++;
  }

  void _recomputeWallProjection() {
    final occ = _buildOccurrences();
    _realBySignature = realCountsBySignature(occ);
    _realByTeacherKlasse = realCountsByTeacherKlasse(occ);
  }

  /// Apply a remote/echoed blueprint change to the in-memory set.
  void _onChangeEntry(ChangeEntry entry) {
    final id = entry.id;
    final doc = entry.doc;
    if (entry.deleted) {
      if (_blueprints.remove(id) != null) _revision.value++;
      return;
    }
    if (doc is PreplanBlueprint) {
      _blueprints[id] = doc;
      _revision.value++;
    }
  }

  /// Project the wall's stunden into blueprint-shaped occurrences: coupling
  /// groups → `paired`; remaining cells → `single` (1 teacher) or `combined`
  /// (≥2). Coupling ⟂ multi-teacher (a slot is one or the other), so the two
  /// passes never double-count a stunde.
  ///
  /// [onlyFixed] restricts the projection to locked stunden (`Stunde.fixed`)
  /// for the "Fixierte Stunden" planning rule. A coupling group locks as one
  /// unit, so any-fixed counts the whole group (mirrors `buildPlanRequest`'s
  /// keep rule — the counted occurrences are exactly the kept ones).
  List<PreplanWallOccurrence> _buildOccurrences({bool onlyFixed = false}) {
    var stunden = _wall.allStunden.toList();
    if (onlyFixed) {
      final fixedGroups = <String>{
        for (final s in stunden)
          if (s.fixed && s.couplingGroupId != null) s.couplingGroupId!,
      };
      stunden = [
        for (final s in stunden)
          if (s.fixed ||
              (s.couplingGroupId != null &&
                  fixedGroups.contains(s.couplingGroupId)))
            s,
      ];
    }
    final out = <PreplanWallOccurrence>[];
    final consumed = <String>{};

    final byGroup = <String, List<Stunde>>{};
    for (final s in stunden) {
      final g = s.couplingGroupId;
      if (g != null) byGroup.putIfAbsent(g, () => []).add(s);
    }
    for (final group in byGroup.values) {
      if (group.length < 2) continue; // malformed; healed elsewhere
      out.add(PreplanWallOccurrence(
        kind: BlueprintKind.paired,
        members: [for (final s in group) _occMember(s)],
      ));
      consumed.addAll(group.map((s) => s.id!));
    }

    final byCell = <(String, int, int), List<Stunde>>{};
    for (final s in stunden) {
      if (consumed.contains(s.id)) continue;
      byCell.putIfAbsent((s.klasseId, s.day, s.slot), () => []).add(s);
    }
    for (final cell in byCell.values) {
      out.add(PreplanWallOccurrence(
        kind: cell.length >= 2 ? BlueprintKind.combined : BlueprintKind.single,
        members: [for (final s in cell) _occMember(s)],
      ));
    }
    return out;
  }

  OccMember _occMember(Stunde s) => OccMember(
        klasseId: s.klasseId,
        teacherId: s.teacherId,
        fachId: s.fachId,
        value: _wall.stundeValue(s),
      );

  // ── Read surface (synchronous; reactive via [revision]) ─────────────────────

  List<PreplanBlueprint> get allBlueprints => _blueprints.values.toList();

  /// The live blueprint for an id, or null (e.g. a virtual-row drag-data id).
  PreplanBlueprint? blueprintById(String id) => _blueprints[id];

  /// Sidebar rows for one class: its real blueprints (any member in the class)
  /// sorted by `order`, followed by virtual entries (wall content with no
  /// blueprint) involving the class.
  List<PreplanRow> rowsForKlasse(String klasseId) {
    // Sort alphabetically by the row's teacher label (stable), so rows never
    // jump around when a planned count changes — `order` was unreliable
    // (matrix-/materialise-created blueprints all default to 0).
    final real = _blueprints.values
        .where((b) => b.members.any((m) => m.klasseId == klasseId))
        .toList()
      ..sort((a, b) {
        final c = _rowSortKey(a).compareTo(_rowSortKey(b));
        return c != 0 ? c : a.id!.compareTo(b.id!);
      });
    final rows = <PreplanRow>[
      for (final b in real)
        PreplanRow(
          kind: b.kind,
          members: [
            for (final m in b.members) MemberKey(m.klasseId, m.teacherId, m.fachId),
          ],
          planned: b.count,
          real: realCountForBlueprint(b, _realBySignature),
          blueprint: b,
        ),
    ];
    for (final v in virtualEntriesForKlasse(
      klasseId: klasseId,
      blueprints: _blueprints.values,
      bySignature: _realBySignature,
    )) {
      rows.add(PreplanRow(
        kind: v.kind,
        members: v.members,
        planned: 0,
        real: v.real,
      ));
    }
    return rows;
  }

  /// Real (already-placed) count matching one blueprint's exact signature.
  /// Used by automatic planning's "Anpassen" mode to size the remaining gap
  /// (`count - real.raw`).
  RealCount realForBlueprint(PreplanBlueprint b) =>
      realCountForBlueprint(b, _realBySignature);

  /// Per-blueprint raw count of already-placed occurrences consisting of
  /// **fixed** stunden — replace-mode planning subtracts these from each
  /// blueprint's fresh count so a kept locked lesson isn't placed twice.
  /// Computed on demand (solve time only), not maintained reactively.
  Map<String, int> fixedRealRawByBlueprint() {
    final bySig = realCountsBySignature(_buildOccurrences(onlyFixed: true));
    return {
      for (final b in _blueprints.values)
        if (b.id != null) b.id!: realCountForBlueprint(b, bySig).raw,
    };
  }

  /// Admin-matrix planned count for `(klasseId, teacherId)`.
  int plannedFor(String klasseId, String teacherId) =>
      plannedForTeacherInKlasse(_blueprints.values, klasseId, teacherId);

  /// Raw occupied-slot count planned for one class: every blueprint with at
  /// least one member in the class occupies exactly one slot per `count`
  /// occurrence, regardless of how many teachers share that slot (a combined
  /// multi-teacher slot counts once, not once per teacher). This is the
  /// class-side "Belegte Stunden" notion — teacher multiplicity and weighting
  /// are teacher-side only, so it never weights.
  int plannedSlotsForKlasse(String klasseId) {
    var sum = 0;
    for (final b in _blueprints.values) {
      if (b.members.any((m) => m.klasseId == klasseId)) sum += b.count;
    }
    return sum;
  }

  /// Admin-matrix real count for `(klasseId, teacherId)`.
  RealCount realFor(String klasseId, String teacherId) =>
      _realByTeacherKlasse[(klasseId, teacherId)] ?? RealCount.zero;

  /// Slot-count summary for one class: the [plannedSlotsForKlasse] total plus
  /// the combined slots that make it lower than the sum of the per-teacher
  /// matrix cells (drives the Σ asterisk + detail). See [klasseSlotSummary].
  KlasseSlotSummary slotSummaryForKlasse(String klasseId) =>
      klasseSlotSummary(_blueprints.values, klasseId);

  /// Alphabetical sort key for a sidebar row: its members' teacher shortNames
  /// (sorted, joined). Falls back to the raw teacherId when a teacher is
  /// unknown so sorting stays deterministic.
  String _rowSortKey(PreplanBlueprint b) {
    final names = b.members
        .map((m) => _wall.lehrerById(m.teacherId)?.shortName ?? m.teacherId)
        .toList()
      ..sort();
    return names.join('+');
  }

  /// Weighted hour value of one blueprint member: `(sum of its attribute
  /// factors, or 1.0 if none) × the member class's lehrerStundenFaktor`.
  /// Mirrors [TimetableDataModel.stundeValue] so planned and real weights are
  /// directly comparable.
  double memberWeight(BlueprintMember m) =>
      _wall.weightFor(m.attributeIds, m.klasseId);

  /// Weighted planned hours of `(klasseId, teacherId)`: sum over every
  /// blueprint member matching that pair of `count × memberWeight`. The
  /// weighted counterpart of [plannedFor], used by the matrix's Gewichte
  /// toggle and the planned-load totals.
  double plannedWeightedFor(String klasseId, String teacherId) {
    var sum = 0.0;
    for (final b in _blueprints.values) {
      for (final m in b.members) {
        if (m.klasseId == klasseId && m.teacherId == teacherId) {
          sum += b.count * memberWeight(m);
        }
      }
    }
    return sum;
  }

  // ── Writes (conflict-tolerant, optimistic) ──────────────────────────────────

  /// Persist one blueprint (create when id/rev absent, else update). Applies
  /// optimistically to the in-memory set first; on a 409 the write is dropped
  /// and the doc re-synced from the DB (the feed re-delivers the winner).
  Future<void> createBlueprint(PreplanBlueprint blueprint) =>
      _persist(blueprint.id == null
          ? blueprint.copyWith(id: _uuid.v4())
          : blueprint);

  Future<void> updateBlueprint(PreplanBlueprint blueprint) =>
      _persist(blueprint);

  Future<void> deleteBlueprint(PreplanBlueprint blueprint) async {
    final id = blueprint.id;
    if (id == null) return;
    _blueprints.remove(id);
    _revision.value++;
    final rev = blueprint.rev;
    if (rev == null) return; // never persisted
    try {
      await _db.remove(id, rev);
    } catch (e) {
      if (!isRevisionConflict(e)) rethrow;
      _log.info('blueprint delete dropped on conflict (benign): $e');
      await _resync(id);
    }
  }

  /// Set one sidebar row's planned count. A real blueprint is updated
  /// (deleted at 0); a virtual row is *materialised* into a new blueprint of
  /// its shape when set > 0. Unlike the admin matrix [setPlanned] (which is
  /// per-teacher and may dissolve combos), this edits exactly the one row.
  Future<void> setRowPlanned(PreplanRow row, int value) async {
    final bp = row.blueprint;
    if (bp != null) {
      if (value <= 0) {
        await deleteBlueprint(bp);
      } else if (value != bp.count) {
        await updateBlueprint(bp.copyWith(count: value));
      }
      return;
    }
    if (value <= 0) return; // virtual + 0 → nothing to do
    // Materialise. Owner = alphabetically-first member class (row.members are
    // already sorted by the signature), matching the paired-storage rule.
    final owner = row.members.first.klasseId;
    await createBlueprint(PreplanBlueprint(
      klasseId: owner,
      kind: row.kind,
      count: value,
      members: [
        for (final m in row.members)
          BlueprintMember(teacherId: m.teacherId, klasseId: m.klasseId, fachId: m.fachId),
      ],
    ));
  }

  /// Add a single-teacher blueprint for `(klasseId, teacherId, fachId)`,
  /// incrementing an existing one of the same signature instead of creating a
  /// duplicate (two singles with the same signature would both claim the same
  /// wall stunden). Used by the sidebar's "+ Lehrkraft" row.
  Future<void> addSingleBlueprint({
    required String klasseId,
    required String teacherId,
    String? fachId,
  }) async {
    for (final b in _blueprints.values) {
      if (b.kind == BlueprintKind.single &&
          b.members.first.klasseId == klasseId &&
          b.members.first.teacherId == teacherId &&
          b.members.first.fachId == fachId) {
        await updateBlueprint(b.copyWith(count: b.count + 1));
        return;
      }
    }
    await createBlueprint(PreplanBlueprint(
      klasseId: klasseId,
      kind: BlueprintKind.single,
      count: 1,
      members: [
        BlueprintMember(teacherId: teacherId, klasseId: klasseId, fachId: fachId),
      ],
    ));
  }

  // ── Combine / pair / dissolve / member edits (slice e) ──────────────────────

  /// Combine two real blueprints into one `combined` (multi-teacher-in-slot)
  /// blueprint: members = a ∪ b, count 1; each source decremented by 1
  /// (deleted at 0). No-op (returns false) unless [canCombine] (neither paired,
  /// one class, distinct teachers) and the two are distinct docs. If a combined
  /// of the resulting signature already exists it is incremented instead of
  /// duplicated.
  Future<bool> combineBlueprints(PreplanBlueprint a, PreplanBlueprint b) async {
    if (a.id == null || b.id == null || a.id == b.id) return false;
    if (!canCombine(a, b)) return false;
    final klasseId = a.members.first.klasseId; // canCombine ⇒ one shared class
    final members = [
      for (final m in [...a.members, ...b.members])
        BlueprintMember(
            teacherId: m.teacherId,
            klasseId: m.klasseId,
            fachId: m.fachId,
            raumId: m.raumId,
            attributeIds: m.attributeIds),
    ];
    await _decrementSource(a);
    await _decrementSource(b);
    await _createOrIncrement(
        klasseId: klasseId, kind: BlueprintKind.combined, members: members);
    return true;
  }

  /// Pair two real blueprints into one `paired` (cross-class coupling)
  /// blueprint: members = a ∪ b, count 1; each source decremented by 1
  /// (deleted at 0). Owner = alphabetically-first member class. No-op (returns
  /// false) unless [canPair] (neither combined, all member classes distinct)
  /// and the two are distinct docs. Existing paired signature is incremented.
  Future<bool> pairBlueprints(PreplanBlueprint a, PreplanBlueprint b) async {
    if (a.id == null || b.id == null || a.id == b.id) return false;
    if (!canPair(a, b)) return false;
    final members = [
      for (final m in [...a.members, ...b.members])
        BlueprintMember(
            teacherId: m.teacherId,
            klasseId: m.klasseId,
            fachId: m.fachId,
            raumId: m.raumId,
            attributeIds: m.attributeIds),
    ];
    final owner = (members.map((m) => m.klasseId).toList()..sort()).first;
    await _decrementSource(a);
    await _decrementSource(b);
    await _createOrIncrement(
        klasseId: owner, kind: BlueprintKind.paired, members: members);
    return true;
  }

  /// Combine [base] with a **brand-new** member (teacher+fach in the same
  /// class) — the context-menu "Kombinieren… → Neue Lehrkraft" path, where no
  /// existing partner blueprint is picked. [base] is decremented by 1; the
  /// result is a combined of `base.members ∪ {new}`. No-op (false) if [base] is
  /// paired or already includes [teacherId].
  Future<bool> combineWithNewMember(
    PreplanBlueprint base, {
    required String teacherId,
    String? fachId,
  }) async {
    if (base.kind == BlueprintKind.paired) return false;
    if (base.members.any((m) => m.teacherId == teacherId)) return false;
    final klasseId = base.members.first.klasseId;
    final members = [
      for (final m in base.members)
        BlueprintMember(
            teacherId: m.teacherId,
            klasseId: m.klasseId,
            fachId: m.fachId,
            raumId: m.raumId,
            attributeIds: m.attributeIds),
      BlueprintMember(teacherId: teacherId, klasseId: klasseId, fachId: fachId),
    ];
    await _decrementSource(base);
    await _createOrIncrement(
        klasseId: klasseId, kind: BlueprintKind.combined, members: members);
    return true;
  }

  /// Pair [base] with a **brand-new** member in another class — the
  /// context-menu "Gekoppelten Partner… → Neue Klasse" path. [base] is
  /// decremented by 1; the result is a paired of `base.members ∪ {new}` owned
  /// by the alphabetically-first class. No-op (false) if [base] is combined,
  /// already involves [klasseId], or already uses [teacherId] (a paired
  /// blueprint becomes a wall coupling — the same teacher across classes would
  /// double-book them; mirrors the wall `couple()` guard).
  Future<bool> pairWithNewMember(
    PreplanBlueprint base, {
    required String teacherId,
    required String klasseId,
    String? fachId,
  }) async {
    if (base.kind == BlueprintKind.combined) return false;
    if (base.members.any((m) => m.klasseId == klasseId)) return false;
    if (base.members.any((m) => m.teacherId == teacherId)) return false;
    final members = [
      for (final m in base.members)
        BlueprintMember(
            teacherId: m.teacherId,
            klasseId: m.klasseId,
            fachId: m.fachId,
            raumId: m.raumId,
            attributeIds: m.attributeIds),
      BlueprintMember(teacherId: teacherId, klasseId: klasseId, fachId: fachId),
    ];
    final owner = (members.map((m) => m.klasseId).toList()..sort()).first;
    await _decrementSource(base);
    await _createOrIncrement(
        klasseId: owner, kind: BlueprintKind.paired, members: members);
    return true;
  }

  /// Couple [count] occurrences of [base] with an existing [partner] blueprint
  /// into a `paired` (cross-class coupling) blueprint. Count-aware
  /// generalisation of [pairBlueprints] used by the sidebar's staged
  /// "Gekoppelten Partner…" dialog: both sources are decremented by the
  /// coupled count (clamped to what each has available), and the paired result
  /// is created/incremented by that count. No-op (false) unless [canPair] and
  /// the two are distinct docs, or if the clamped count is ≤ 0.
  Future<bool> coupleBlueprints(
    PreplanBlueprint base,
    PreplanBlueprint partner, {
    required int count,
  }) async {
    if (base.id == null || partner.id == null || base.id == partner.id) {
      return false;
    }
    if (!canPair(base, partner)) return false;
    final n = _clamp(count, base.count < partner.count ? base.count : partner.count);
    if (n <= 0) return false;
    final members = [
      for (final m in [...base.members, ...partner.members])
        BlueprintMember(
            teacherId: m.teacherId,
            klasseId: m.klasseId,
            fachId: m.fachId,
            raumId: m.raumId,
            attributeIds: m.attributeIds),
    ];
    final owner = (members.map((m) => m.klasseId).toList()..sort()).first;
    await _decrementSourceBy(base, n);
    await _decrementSourceBy(partner, n);
    await _createOrIncrement(
        klasseId: owner, kind: BlueprintKind.paired, members: members, by: n);
    return true;
  }

  /// Couple [count] occurrences of [base] with a **brand-new** member in
  /// another class (teacher/fach/raum specified inline) — the staged dialog's
  /// "+ Neuer Eintrag" path. Count-aware generalisation of [pairWithNewMember]:
  /// [base] is decremented by the clamped count and the paired result is
  /// created at that count. Same guards as [pairWithNewMember] (base not
  /// combined, class + teacher not already involved).
  Future<bool> coupleWithNewMember(
    PreplanBlueprint base, {
    required String teacherId,
    required String klasseId,
    String? fachId,
    String? raumId,
    required int count,
  }) async {
    if (base.kind == BlueprintKind.combined) return false;
    if (base.members.any((m) => m.klasseId == klasseId)) return false;
    if (base.members.any((m) => m.teacherId == teacherId)) return false;
    final n = _clamp(count, base.count);
    if (n <= 0) return false;
    final members = [
      for (final m in base.members)
        BlueprintMember(
            teacherId: m.teacherId,
            klasseId: m.klasseId,
            fachId: m.fachId,
            raumId: m.raumId,
            attributeIds: m.attributeIds),
      BlueprintMember(
          teacherId: teacherId, klasseId: klasseId, fachId: fachId, raumId: raumId),
    ];
    final owner = (members.map((m) => m.klasseId).toList()..sort()).first;
    await _decrementSourceBy(base, n);
    await _createOrIncrement(
        klasseId: owner, kind: BlueprintKind.paired, members: members, by: n);
    return true;
  }

  /// Clamp a requested count to `[0, max]`.
  static int _clamp(int value, int max) =>
      value < 0 ? 0 : (value > max ? max : value);

  /// Split a combined/paired blueprint back into per-member `single`
  /// blueprints, preserving each member's total (count carried to each single,
  /// incrementing an existing single of the same signature). No-op on a single.
  Future<void> dissolveBlueprint(PreplanBlueprint bp) async {
    if (bp.kind == BlueprintKind.single) return;
    final members = bp.members;
    final count = bp.count;
    await deleteBlueprint(bp);
    for (final m in members) {
      await _createOrIncrement(
        klasseId: m.klasseId,
        kind: BlueprintKind.single,
        members: [
          BlueprintMember(
              teacherId: m.teacherId,
              klasseId: m.klasseId,
              fachId: m.fachId,
              raumId: m.raumId,
              attributeIds: m.attributeIds),
        ],
        by: count,
      );
    }
  }

  /// Replace one member's teacher (context-menu "Lehrkraft ändern").
  Future<void> changeBlueprintTeacher(
          PreplanBlueprint bp, int index, String teacherId) =>
      _replaceMember(bp, index, (m) => BlueprintMember(
          teacherId: teacherId,
          klasseId: m.klasseId,
          fachId: m.fachId,
          raumId: m.raumId,
          attributeIds: m.attributeIds));

  /// Replace one member's teacher *and* fach in one write (context-menu
  /// "Lehrkraft ändern" via the teacher picker, which re-picks the fach).
  Future<void> changeBlueprintTeacherFach(
          PreplanBlueprint bp, int index, String teacherId, String? fachId) =>
      _replaceMember(bp, index, (m) => BlueprintMember(
          teacherId: teacherId,
          klasseId: m.klasseId,
          fachId: fachId,
          raumId: m.raumId,
          attributeIds: m.attributeIds));

  /// Replace one member's fach (`null` = unspecified).
  Future<void> changeBlueprintFach(
          PreplanBlueprint bp, int index, String? fachId) =>
      _replaceMember(bp, index, (m) => BlueprintMember(
          teacherId: m.teacherId,
          klasseId: m.klasseId,
          fachId: fachId,
          raumId: m.raumId,
          attributeIds: m.attributeIds));

  /// Replace one member's raum (`null` = inherit class room).
  Future<void> changeBlueprintRaum(
          PreplanBlueprint bp, int index, String? raumId) =>
      _replaceMember(bp, index, (m) => BlueprintMember(
          teacherId: m.teacherId,
          klasseId: m.klasseId,
          fachId: m.fachId,
          raumId: raumId,
          attributeIds: m.attributeIds));

  /// Replace one member's Stunde-Attribute set (context-menu "Attribute…").
  /// Placed stunden created from this blueprint inherit it, and it feeds the
  /// weighted-planned total (see [memberWeight]).
  Future<void> changeBlueprintAttributes(
          PreplanBlueprint bp, int index, List<String> attributeIds) =>
      _replaceMember(bp, index, (m) => BlueprintMember(
          teacherId: m.teacherId,
          klasseId: m.klasseId,
          fachId: m.fachId,
          raumId: m.raumId,
          attributeIds: attributeIds));

  Future<void> _replaceMember(PreplanBlueprint bp, int index,
      BlueprintMember Function(BlueprintMember) edit) async {
    final members = [...bp.members];
    members[index] = edit(members[index]);
    await updateBlueprint(bp.copyWith(members: members));
  }

  Future<void> _decrementSource(PreplanBlueprint bp) async {
    if (bp.count <= 1) {
      await deleteBlueprint(bp);
    } else {
      await updateBlueprint(bp.copyWith(count: bp.count - 1));
    }
  }

  /// Decrement a source blueprint by [by] occurrences, deleting it when the
  /// remaining count reaches 0. The count-aware counterpart of
  /// [_decrementSource] used by [coupleBlueprints] / [coupleWithNewMember].
  Future<void> _decrementSourceBy(PreplanBlueprint bp, int by) async {
    if (bp.count - by <= 0) {
      await deleteBlueprint(bp);
    } else {
      await updateBlueprint(bp.copyWith(count: bp.count - by));
    }
  }

  /// Create a blueprint of the given shape, or — if one of the same
  /// [BlueprintSignature] already exists — increment that one by [by]. Keeps
  /// the real-count matching unambiguous (two docs of one signature would both
  /// claim the same wall occurrences).
  Future<void> _createOrIncrement({
    required String klasseId,
    required BlueprintKind kind,
    required List<BlueprintMember> members,
    int by = 1,
  }) async {
    final sig = BlueprintSignature(
        kind, members.map((m) => MemberKey(m.klasseId, m.teacherId, m.fachId)));
    for (final b in _blueprints.values) {
      if (BlueprintSignature.ofBlueprint(b) == sig) {
        await updateBlueprint(b.copyWith(count: b.count + by));
        return;
      }
    }
    await createBlueprint(PreplanBlueprint(
      klasseId: klasseId,
      kind: kind,
      count: by,
      members: members,
      order: _nextOrder(klasseId),
    ));
  }

  /// Next sidebar order for a class = max existing member order + 1.
  double _nextOrder(String klasseId) {
    var maxOrder = -1.0;
    for (final b in _blueprints.values) {
      if (b.members.any((m) => m.klasseId == klasseId) && b.order > maxOrder) {
        maxOrder = b.order;
      }
    }
    return maxOrder + 1;
  }

  Future<void> _persist(PreplanBlueprint blueprint) async {
    final id = blueprint.id!;
    _blueprints[id] = blueprint;
    _revision.value++;
    try {
      final canonical = await _db.put(blueprint) as PreplanBlueprint;
      _blueprints[id] = canonical;
      _revision.value++;
    } catch (e) {
      if (!isRevisionConflict(e)) rethrow;
      _log.info('blueprint write dropped on conflict (benign): $e');
      await _resync(id);
    }
  }

  /// Re-pull one blueprint from the DB after a dropped write, so memory
  /// reflects the winning revision (or removes a doc that's now gone).
  Future<void> _resync(String id) async {
    final doc = await _db.get(id);
    if (doc is PreplanBlueprint) {
      _blueprints[id] = doc;
    } else {
      _blueprints.remove(id);
    }
    _revision.value++;
  }

  /// Apply the admin-matrix [setPlanned] algorithm and persist the diff
  /// (creates / updates / deletes), conflict-tolerantly. Returns the human
  /// notes (e.g. "Paarung aufgelöst") for a SnackBar.
  Future<List<String>> setPlanned({
    required String klasseId,
    required String teacherId,
    required int target,
  }) async {
    final before = {for (final b in _blueprints.values) b.id!: b};
    final result = applySetPlanned(
      all: before.values.toList(),
      klasseId: klasseId,
      teacherId: teacherId,
      target: target,
      newId: () => _uuid.v4(),
    );
    final after = {for (final b in result.blueprints) b.id!: b};

    // Deletes: in before, gone from after.
    for (final id in before.keys) {
      if (!after.containsKey(id)) {
        await deleteBlueprint(before[id]!);
      }
    }
    // Creates / updates: changed or new.
    for (final entry in after.entries) {
      final old = before[entry.key];
      if (old == null) {
        await createBlueprint(entry.value);
      } else if (old.count != entry.value.count) {
        // Carry the live rev so the update isn't a guaranteed 409.
        await updateBlueprint(entry.value.copyWith(rev: _blueprints[entry.key]?.rev));
      }
    }
    return result.notes;
  }
}
