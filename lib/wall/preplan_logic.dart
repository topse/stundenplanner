import '../models/preplan_blueprint.dart';

/// Pure, Flutter-free logic for the Pre-Plan (Vorplanung) feature:
/// blueprint ↔ wall matching, virtual-entry synthesis, the combined/paired
/// XOR validation, and the admin-matrix `setPlanned` / dissolve algorithm.
///
/// Everything here operates on plain data so it is exhaustively unit
/// testable without a DB or widget tree. The reactive model layer
/// (`PreplanModel`) feeds it the current blueprint set + a projection of
/// the wall (`PreplanWallOccurrence`s) and persists the diff it returns.

// ─────────────────────────────────────────────────────────────────────────
// Signatures
// ─────────────────────────────────────────────────────────────────────────

/// One normalized member key: `(klasseId, teacherId, fachId)`. `fachId`
/// null = unspecified (matches a teacher's fach-less wall stunden).
class MemberKey implements Comparable<MemberKey> {
  const MemberKey(this.klasseId, this.teacherId, this.fachId);

  final String klasseId;
  final String teacherId;
  final String? fachId;

  @override
  int compareTo(MemberKey o) {
    final k = klasseId.compareTo(o.klasseId);
    if (k != 0) return k;
    final t = teacherId.compareTo(o.teacherId);
    if (t != 0) return t;
    return (fachId ?? '').compareTo(o.fachId ?? '');
  }

  @override
  bool operator ==(Object other) =>
      other is MemberKey &&
      other.klasseId == klasseId &&
      other.teacherId == teacherId &&
      other.fachId == fachId;

  @override
  int get hashCode => Object.hash(klasseId, teacherId, fachId);

  @override
  String toString() => '$klasseId/$teacherId/${fachId ?? '-'}';
}

/// Canonical identity of a blueprint *or* a wall occurrence for matching:
/// its kind plus its member key multiset (order-independent). Two things
/// with the same signature are "the same plättchen type".
class BlueprintSignature {
  BlueprintSignature(this.kind, Iterable<MemberKey> members)
      : members = List<MemberKey>.unmodifiable(members.toList()..sort());

  final BlueprintKind kind;
  final List<MemberKey> members;

  static BlueprintSignature ofBlueprint(PreplanBlueprint b) =>
      BlueprintSignature(
        b.kind,
        b.members.map((m) => MemberKey(m.klasseId, m.teacherId, m.fachId)),
      );

  static BlueprintSignature ofOccurrence(PreplanWallOccurrence o) =>
      BlueprintSignature(o.kind, o.members.map((m) => m.key));

  @override
  bool operator ==(Object other) =>
      other is BlueprintSignature &&
      other.kind == kind &&
      _listEq(other.members, members);

  @override
  int get hashCode => Object.hash(kind, Object.hashAll(members));

  static bool _listEq(List<MemberKey> a, List<MemberKey> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  String toString() => '${kind.name}{${members.join(',')}}';
}

// ─────────────────────────────────────────────────────────────────────────
// Wall projection input
// ─────────────────────────────────────────────────────────────────────────

/// A single placed-on-the-wall member: a `Stunde`, already resolved to its
/// teacher/fach/klasse and its weighted [value] (`stundeValue`). The model
/// builds these from `_stundenById`; the logic stays DB-free.
class OccMember {
  const OccMember({
    required this.klasseId,
    required this.teacherId,
    this.fachId,
    this.value = 1.0,
  });

  final String klasseId;
  final String teacherId;
  final String? fachId;

  /// Weighted hour value of this member's stunde (attribute factors × class
  /// faktor). Used for the "Gewichte" toggle; raw count ignores it.
  final double value;

  MemberKey get key => MemberKey(klasseId, teacherId, fachId);
}

/// One placed thing on the wall, projected to a blueprint shape:
/// a solo stunde (`single`), a multi-teacher slot (`combined`), or a
/// coupling group (`paired`).
class PreplanWallOccurrence {
  PreplanWallOccurrence({required this.kind, required this.members});

  final BlueprintKind kind;
  final List<OccMember> members;
}

// ─────────────────────────────────────────────────────────────────────────
// Real-count matching & virtual entries
// ─────────────────────────────────────────────────────────────────────────

/// Raw + weighted real counts for one signature.
class RealCount {
  const RealCount(this.raw, this.weighted);
  final int raw;
  final double weighted;

  RealCount operator +(RealCount o) =>
      RealCount(raw + o.raw, weighted + o.weighted);

  static const zero = RealCount(0, 0);
}

/// Aggregate wall occurrences by signature. Raw = number of occurrences;
/// weighted = sum of each occurrence's member values.
Map<BlueprintSignature, RealCount> realCountsBySignature(
  Iterable<PreplanWallOccurrence> occurrences,
) {
  final out = <BlueprintSignature, RealCount>{};
  for (final o in occurrences) {
    final sig = BlueprintSignature.ofOccurrence(o);
    final w = o.members.fold<double>(0, (s, m) => s + m.value);
    out[sig] = (out[sig] ?? RealCount.zero) + RealCount(1, w);
  }
  return out;
}

/// Per-`(klasseId, teacherId)` real counts — each occurrence *member*
/// contributes (so a combined slot counts 1 for each of its teachers).
/// This is the admin-matrix "real" value: blind to combined/paired shape,
/// symmetric to [plannedForTeacherInKlasse].
Map<(String, String), RealCount> realCountsByTeacherKlasse(
  Iterable<PreplanWallOccurrence> occurrences,
) {
  final out = <(String, String), RealCount>{};
  for (final o in occurrences) {
    for (final m in o.members) {
      final key = (m.klasseId, m.teacherId);
      out[key] = (out[key] ?? RealCount.zero) + RealCount(1, m.value);
    }
  }
  return out;
}

/// The real count matching a blueprint's exact shape.
RealCount realCountForBlueprint(
  PreplanBlueprint b,
  Map<BlueprintSignature, RealCount> bySignature,
) =>
    bySignature[BlueprintSignature.ofBlueprint(b)] ?? RealCount.zero;

/// A synthetic "virtual" row: wall content (some signature) that no
/// blueprint covers. Planned is implicitly 0; materialising it (setting
/// planned > 0) turns it into a real [PreplanBlueprint] with these members.
class VirtualEntry {
  VirtualEntry({required this.kind, required this.members, required this.real});

  final BlueprintKind kind;
  final List<MemberKey> members;
  final RealCount real;
}

/// Signatures present on the wall but covered by no blueprint, restricted
/// to those that involve [klasseId] (so a class sidebar shows only its own
/// virtual rows). A paired signature surfaces in every member class.
List<VirtualEntry> virtualEntriesForKlasse({
  required String klasseId,
  required Iterable<PreplanBlueprint> blueprints,
  required Map<BlueprintSignature, RealCount> bySignature,
}) {
  final covered = blueprints.map(BlueprintSignature.ofBlueprint).toSet();
  final out = <VirtualEntry>[];
  for (final entry in bySignature.entries) {
    final sig = entry.key;
    if (covered.contains(sig)) continue;
    if (!sig.members.any((m) => m.klasseId == klasseId)) continue;
    out.add(VirtualEntry(
      kind: sig.kind,
      members: sig.members,
      real: entry.value,
    ));
  }
  return out;
}

// ─────────────────────────────────────────────────────────────────────────
// XOR validation (combined ⟂ paired; distinct teachers / classes)
// ─────────────────────────────────────────────────────────────────────────

/// Whether two blueprints may be *combined* (multi-teacher in one slot):
/// neither is paired, all members share one class, and the resulting
/// teacher set stays distinct.
bool canCombine(PreplanBlueprint a, PreplanBlueprint b) {
  if (a.kind == BlueprintKind.paired || b.kind == BlueprintKind.paired) {
    return false;
  }
  final klassen = {
    ...a.members.map((m) => m.klasseId),
    ...b.members.map((m) => m.klasseId),
  };
  if (klassen.length != 1) return false;
  final teachers = <String>{};
  for (final m in [...a.members, ...b.members]) {
    if (!teachers.add(m.teacherId)) return false; // duplicate teacher
  }
  return true;
}

/// Whether two blueprints may be *paired* (cross-class coupling): neither
/// is combined, their member classes are all distinct, **and** their teachers
/// are all distinct. A paired blueprint becomes a wall coupling when placed,
/// and coupling the same teacher across classes would double-book that teacher
/// at the slot — so it's rejected here, mirroring the wall's `couple()` guard
/// (and `canCombine`'s distinct-teacher rule).
bool canPair(PreplanBlueprint a, PreplanBlueprint b) {
  if (a.kind == BlueprintKind.combined || b.kind == BlueprintKind.combined) {
    return false;
  }
  final klassen = <String>{};
  final teachers = <String>{};
  for (final m in [...a.members, ...b.members]) {
    if (!klassen.add(m.klasseId)) return false; // class collision
    if (!teachers.add(m.teacherId)) return false; // duplicate teacher
  }
  return true;
}

// ─────────────────────────────────────────────────────────────────────────
// Admin-matrix setPlanned + dissolve
// ─────────────────────────────────────────────────────────────────────────

/// Result of a [setPlanned] edit: the new full blueprint set and any
/// human-readable notes for a SnackBar (e.g. a dissolved pairing).
class PreplanEditResult {
  PreplanEditResult(this.blueprints, this.notes);
  final List<PreplanBlueprint> blueprints;
  final List<String> notes;
}

/// Planned count of [teacherId] in [klasseId]: sum of `count` over every
/// blueprint that has a member `(klasseId, teacherId)`. Combined/paired
/// state is invisible here — this is the admin-matrix cell value.
int plannedForTeacherInKlasse(
  Iterable<PreplanBlueprint> all,
  String klasseId,
  String teacherId,
) {
  var sum = 0;
  for (final b in all) {
    if (b.members
        .any((m) => m.klasseId == klasseId && m.teacherId == teacherId)) {
      sum += b.count;
    }
  }
  return sum;
}

/// One combined slot touching a class: ≥2 of its members are in that class,
/// so the class occupies a single slot even though the per-teacher matrix
/// cells each count the [count] occurrences. Used to explain why the class Σ
/// is lower than the sum of its teacher cells.
class KlasseSlotMerge {
  KlasseSlotMerge({required this.members, required this.count});

  /// The members of the combined blueprint that live in the class (≥2).
  final List<MemberKey> members;

  /// Planned occurrences of the blueprint.
  final int count;
}

/// Slot-count summary for one class: the raw occupied-slot total (identical to
/// [PreplanModel.plannedSlotsForKlasse]) plus the list of combined slots that
/// make that total lower than the sum of the per-teacher cells. When [merges]
/// is non-empty the matrix marks the Σ with an asterisk and offers the detail.
class KlasseSlotSummary {
  KlasseSlotSummary({required this.slots, required this.merges});

  final int slots;
  final List<KlasseSlotMerge> merges;

  bool get hasMerges => merges.isNotEmpty;
}

/// Compute the [KlasseSlotSummary] for [klasseId] over [all] blueprints.
///
/// `slots` = Σ `count` over every blueprint with at least one member in the
/// class (each occurrence occupies exactly one slot regardless of how many
/// teachers share it). A blueprint is a *merge* when it has ≥2 members in the
/// class (a combined multi-teacher slot owned by the class): those are the only
/// blueprints whose per-teacher matrix cells sum higher than their slot cost. A
/// `paired` blueprint contributes one member per class, so it never merges.
KlasseSlotSummary klasseSlotSummary(
  Iterable<PreplanBlueprint> all,
  String klasseId,
) {
  var slots = 0;
  final merges = <KlasseSlotMerge>[];
  for (final b in all) {
    if (b.count <= 0) continue;
    final inClass = b.members.where((m) => m.klasseId == klasseId).toList();
    if (inClass.isEmpty) continue;
    slots += b.count;
    if (inClass.length >= 2) {
      merges.add(KlasseSlotMerge(
        members: [for (final m in inClass) MemberKey(m.klasseId, m.teacherId, m.fachId)],
        count: b.count,
      ));
    }
  }
  return KlasseSlotSummary(slots: slots, merges: merges);
}

/// Apply the locked admin-matrix edit algorithm: drive the planned count of
/// `(klasseId, teacherId)` to [target].
///
/// Increment creates/bumps a fach-null single blueprint for the teacher.
/// Decrement bumps down a single blueprint if one exists; otherwise it
/// *cleanly dissolves* one combined/paired blueprint into per-member single
/// blueprints (every member — including teachers in a paired partner class —
/// keeps their total), then bumps down the now-single blueprint. Dissolve
/// tie-break: combined before paired, then fewest members, then stable by id.
PreplanEditResult applySetPlanned({
  required List<PreplanBlueprint> all,
  required String klasseId,
  required String teacherId,
  required int target,
  required String Function() newId,
}) {
  // Mutable working copy keyed by id (real blueprints always have ids).
  final work = <String, PreplanBlueprint>{
    for (final b in all) b.id!: b,
  };
  final notes = <String>[];

  int planned() => plannedForTeacherInKlasse(work.values, klasseId, teacherId);

  // Find a single blueprint for the teacher in the class, preferring the
  // fach-null one (matrix-created), then lowest id for determinism.
  PreplanBlueprint? findSingle({bool fachNullOnly = false}) {
    final candidates = work.values.where((b) =>
        b.kind == BlueprintKind.single &&
        b.members.first.klasseId == klasseId &&
        b.members.first.teacherId == teacherId &&
        (!fachNullOnly || b.members.first.fachId == null)).toList()
      ..sort((a, b) {
        final fa = a.members.first.fachId == null ? 0 : 1;
        final fb = b.members.first.fachId == null ? 0 : 1;
        if (fa != fb) return fa - fb;
        return a.id!.compareTo(b.id!);
      });
    return candidates.isEmpty ? null : candidates.first;
  }

  // Merge a single (klasse, teacher, fach) by delta, creating/deleting.
  void mergeSingle(String k, String t, String? f, int delta) {
    final existing = work.values.firstWhere(
      (b) =>
          b.kind == BlueprintKind.single &&
          b.members.first.klasseId == k &&
          b.members.first.teacherId == t &&
          b.members.first.fachId == f,
      orElse: () => _missing,
    );
    if (!identical(existing, _missing)) {
      final next = existing.count + delta;
      if (next <= 0) {
        work.remove(existing.id);
      } else {
        work[existing.id!] = existing.copyWith(count: next);
      }
    } else if (delta > 0) {
      final id = newId();
      work[id] = PreplanBlueprint(
        id: id,
        klasseId: k,
        kind: BlueprintKind.single,
        count: delta,
        members: [BlueprintMember(teacherId: t, klasseId: k, fachId: f)],
      );
    }
  }

  // Dissolve one combined/paired blueprint containing the teacher in the
  // class into per-member single blueprints (totals preserved), then return.
  bool dissolveOne() {
    final combos = work.values
        .where((b) =>
            b.kind != BlueprintKind.single &&
            b.members.any(
                (m) => m.klasseId == klasseId && m.teacherId == teacherId))
        .toList()
      ..sort((a, b) {
        // combined before paired
        final ka = a.kind == BlueprintKind.combined ? 0 : 1;
        final kb = b.kind == BlueprintKind.combined ? 0 : 1;
        if (ka != kb) return ka - kb;
        // fewest members
        if (a.members.length != b.members.length) {
          return a.members.length - b.members.length;
        }
        return a.id!.compareTo(b.id!); // stable
      });
    if (combos.isEmpty) return false;
    final c = combos.first;
    work.remove(c.id);
    for (final m in c.members) {
      mergeSingle(m.klasseId, m.teacherId, m.fachId, c.count);
    }
    notes.add(c.kind == BlueprintKind.paired
        ? 'Paarung aufgelöst'
        : 'Kombination aufgelöst');
    return true;
  }

  // Increment: bump/create the fach-null single.
  while (planned() < target) {
    final s = findSingle(fachNullOnly: true);
    if (s != null) {
      work[s.id!] = s.copyWith(count: s.count + 1);
    } else {
      mergeSingle(klasseId, teacherId, null, 1);
    }
  }

  // Decrement: single first, else dissolve then retry.
  var guard = 0;
  while (planned() > target) {
    if (++guard > 10000) break; // defensive; never expected
    final s = findSingle();
    if (s != null) {
      if (s.count <= 1) {
        work.remove(s.id);
      } else {
        work[s.id!] = s.copyWith(count: s.count - 1);
      }
    } else if (!dissolveOne()) {
      break; // nothing left to reduce
    }
  }

  return PreplanEditResult(work.values.toList(), notes);
}

/// Sentinel for `firstWhere` "not found".
final PreplanBlueprint _missing = PreplanBlueprint(
  id: '__missing__',
  klasseId: '',
  kind: BlueprintKind.single,
  members: const [],
);
