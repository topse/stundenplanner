import 'package:dart_couch/dart_couch.dart';
import 'package:logging/logging.dart';

import '../models/models.dart';

final _log = Logger('SanityChecks');

/// Why a set of coupling-group members is invalid, or `null` when the group
/// is well-formed. A coupling group models the same lesson taught in parallel
/// across **different** classes in the **same** slot, so every member must:
///   * number at least 2 (a 1-member group is a half-finished uncouple);
///   * share the same `(day, slot)` — the defining "paired" invariant; and
///   * live in distinct klassen (coupling is cross-class; two members in one
///     klasse-slot would be a multi-teacher cell, not a couple).
///
/// Shared by [SanityChecker._checkCouplingConsistency], the model's
/// `_verifyInMemoryIntegrity`, and the boot-time repair pass so all three
/// agree on exactly what "consistent pair" means. The message prefix carries
/// a stable tag (`size` / `slot` / `klasse`) for log greps.
String? couplingGroupViolation(List<Stunde> members) {
  if (members.length < 2) {
    return 'size: group has ${members.length} member(s); need ≥2';
  }
  final first = members.first;
  final klassen = <String>{};
  for (final m in members) {
    if (m.day != first.day || m.slot != first.slot) {
      return 'slot: members span multiple positions '
          '(${first.day}/${first.slot} vs ${m.day}/${m.slot})';
    }
    if (!klassen.add(m.klasseId)) {
      return 'klasse: two members share klasse ${m.klasseId}';
    }
  }
  return null;
}

/// Thrown by [SanityChecker] when the database violates an invariant.
///
/// [SanityChecker] is intentionally not wrapped in `try/catch` anywhere — a
/// thrown [SanityViolation] is meant to surface as a clean uncaught error so
/// development crashes loudly the moment data corruption appears.
class SanityViolation extends Error {
  SanityViolation(this.message);

  final String message;

  @override
  String toString() => 'SanityViolation: $message';
}

/// Everything [SanityChecker] validates, captured at one instant.
///
/// The checker used to load each of these with its own view query, so a
/// single `runAll` compared stunden read at T₁ against klassen read at T₂ —
/// under replication the two can disagree, and the checker blamed the data
/// for the torn read. A snapshot is instead built synchronously from the
/// caller's already-consistent state (`TimetableDataModel`'s in-memory
/// indices), which is also what the wall renders.
class SanitySnapshot {
  const SanitySnapshot({
    required this.stunden,
    required this.klasseIds,
    required this.lehrerIds,
    required this.fachIds,
    required this.attributeIds,
    required this.attributeCategoryIds,
    required this.attributes,
    required this.settings,
  });

  /// Read the snapshot from the database. For callers validating the on-disk
  /// doc set at a moment they know is quiescent — a finished test, a restore,
  /// a boot. **Not** for the live changes feed: these are separate view
  /// queries, so a snapshot taken while replication is running can tear
  /// across them. `TimetableDataModel` builds its snapshot from memory.
  static Future<SanitySnapshot> fromDb(DartCouchDb db) async {
    Future<Set<String>> ids(String view) async {
      final result = await db.query(view);
      if (result == null) return const {};
      return {
        for (final row in result.rows)
          if (row.id != null) row.id!,
      };
    }

    Future<List<T>> docs<T>(String view) async {
      final result = await db.query(view, includeDocs: true);
      if (result == null) return const [];
      return [
        for (final row in result.rows)
          if (row.doc is T) row.doc as T,
      ];
    }

    final settings = await db.get(ProjectSettings.singletonId);
    return SanitySnapshot(
      stunden: await docs<Stunde>('stundenplanner/stundenByKlasse'),
      klasseIds: await ids('stundenplanner/klassenByName'),
      lehrerIds: await ids('stundenplanner/lehrer'),
      fachIds: await ids('stundenplanner/faecher'),
      attributeIds: await ids('stundenplanner/attributesByCategory'),
      attributeCategoryIds: await ids(
        'stundenplanner/attributeCategoriesByOrder',
      ),
      attributes: await docs<Attribute>('stundenplanner/attributesByCategory'),
      settings: settings is ProjectSettings ? settings : null,
    );
  }

  final List<Stunde> stunden;
  final Set<String> klasseIds;
  final Set<String> lehrerIds;
  final Set<String> fachIds;
  final Set<String> attributeIds;
  final Set<String> attributeCategoryIds;
  final List<Attribute> attributes;
  final ProjectSettings? settings;
}

/// Verifies stundenplanner-wide invariants over a [SanitySnapshot].
///
/// Each invariant lives in its own private check method; [runAll] feeds every
/// check from the one snapshot. The first violation throws a
/// [SanityViolation]; the remaining checks do not run.
///
/// **These are the *semantic* invariants — they hold at a transaction
/// boundary, not after every change batch.** Replication delivers an
/// arbitrary prefix of another instance's transaction, so a half-arrived
/// group-atomic delete or a coupled move whose partners landed in different
/// batches transiently looks exactly like corruption. Callers must therefore
/// run this on a *settled* state (see `TimetableDataModel`'s debounced
/// scheduling), never per batch. Structural index-parity checks — which do
/// hold after every batch — live in `_verifyInMemoryIntegrity` instead.
///
/// Disable by flipping [enabled] to `false`. On by default in every build —
/// data corruption is unrecoverable, so we'd rather crash a shipped app than
/// let bad state propagate silently.
class SanityChecker {
  const SanityChecker();

  /// Master switch. Defaults to `true` in every build; set to `false` to
  /// skip every check.
  static bool enabled = true;

  /// Log a human-readable description at `severe` *before* throwing, so the
  /// violation is visible in the console/crash log even on web/release where an
  /// uncaught [SanityViolation] can otherwise surface as a bare stack with no
  /// context. Every check throws through here. Returns [Never] so call sites can
  /// use it in expression position without a following `throw`.
  Never _fail(String message) {
    _log.severe('SANITY VIOLATION — $message');
    throw SanityViolation(message);
  }

  /// Runs every invariant check against [snap]. Throws [SanityViolation] on
  /// the first failure. No-op when [enabled] is `false`.
  ///
  /// Synchronous by design: an `async` checker interleaves with the changes
  /// feed, so overlapping runs pile up and a late one can outlive the model
  /// it was checking.
  ///
  /// `UserWallLayout` docs (per-user wall layout) are intentionally not
  /// checked here — `anchorOrder` references that no longer resolve are
  /// non-fatal and dropped at preset-compose time. They describe UI state,
  /// not authoritative timetable data.
  void runAll(SanitySnapshot snap) {
    if (!enabled) return;

    final sw = Stopwatch()..start();
    final stunden = snap.stunden;

    _checkUniqueTeacherPerCell(stunden);
    _checkKlasseRefsValid(stunden, snap.klasseIds);
    _checkLehrerRefsValid(stunden, snap.lehrerIds);
    _checkFachRefsValid(stunden, snap.fachIds);
    _checkAttributeRefsValid(stunden, snap.attributeIds);
    _checkAttributeCategoryRefsValid(snap.attributes, snap.attributeCategoryIds);
    _checkCouplingConsistency(stunden);
    final settings = snap.settings;
    if (settings != null) {
      _checkDayInRange(stunden, settings);
      _checkSlotInRange(stunden, settings);
    }

    _log.info(
      'runAll: ${stunden.length} stunden — all checks passed '
      '(${sw.elapsedMilliseconds}ms)',
    );
  }

  // ── Checks ────────────────────────────────────────────────────────────────

  /// At most one stunde per `(klasseId, day, slot, teacherId)` — multiple
  /// stunden in one cell is allowed, but each must have a distinct teacher.
  /// Two stunden with the same teacher at the same cell produce a duplicated
  /// Plättchen and corrupt drag/drop semantics.
  void _checkUniqueTeacherPerCell(List<Stunde> stunden) {
    final seen = <String, Stunde>{};
    for (final s in stunden) {
      final key = '${s.klasseId}|${s.day}|${s.slot}|${s.teacherId}';
      final existing = seen[key];
      if (existing != null) {
        _fail(
          'duplicate teacher in cell: stunden ${existing.id} (rev ${existing.rev}) '
          'and ${s.id} (rev ${s.rev}) both at '
          '(klasseId=${s.klasseId}, day=${s.day}, slot=${s.slot}, '
          'teacherId=${s.teacherId})',
        );
      }
      seen[key] = s;
    }
  }

  /// Every stunde must point at an existing Klasse — no orphans pointing at
  /// a deleted klasse.
  void _checkKlasseRefsValid(List<Stunde> stunden, Set<String> klasseIds) {
    for (final s in stunden) {
      if (!klasseIds.contains(s.klasseId)) {
        _fail(
          'stunde ${s.id} references unknown klasseId ${s.klasseId}',
        );
      }
    }
  }

  /// Every stunde must point at an existing Lehrer.
  void _checkLehrerRefsValid(List<Stunde> stunden, Set<String> lehrerIds) {
    for (final s in stunden) {
      if (!lehrerIds.contains(s.teacherId)) {
        _fail(
          'stunde ${s.id} references unknown teacherId ${s.teacherId}',
        );
      }
    }
  }

  /// `fachId` is optional, but when set must point at an existing Fach.
  void _checkFachRefsValid(List<Stunde> stunden, Set<String> fachIds) {
    for (final s in stunden) {
      final fachId = s.fachId;
      if (fachId != null && !fachIds.contains(fachId)) {
        _fail(
          'stunde ${s.id} references unknown fachId $fachId',
        );
      }
    }
  }

  /// Every id in `stunde.attributeIds` must point at an existing Attribute,
  /// and the list itself must not contain duplicates.
  void _checkAttributeRefsValid(
    List<Stunde> stunden,
    Set<String> attributeIds,
  ) {
    for (final s in stunden) {
      final ids = s.attributeIds;
      if (ids.isEmpty) continue;
      final seen = <String>{};
      for (final id in ids) {
        if (!attributeIds.contains(id)) {
          _fail(
            'stunde ${s.id} references unknown attributeId $id',
          );
        }
        if (!seen.add(id)) {
          _fail(
            'stunde ${s.id} has duplicate attributeId $id in attributeIds',
          );
        }
      }
    }
  }

  /// Every `attribute.categoryId` must point at an existing AttributeCategory.
  void _checkAttributeCategoryRefsValid(
    List<Attribute> attributes,
    Set<String> categoryIds,
  ) {
    for (final a in attributes) {
      if (!categoryIds.contains(a.categoryId)) {
        _fail(
          'attribute ${a.id} references unknown categoryId ${a.categoryId}',
        );
      }
    }
  }

  /// A coupling group must be a well-formed cross-class pair: ≥2 members, all
  /// in the same `(day, slot)`, in distinct klassen. See
  /// [couplingGroupViolation] for the rationale behind each rule. A 1-member
  /// group is a half-finished `uncouple`; a slot/klasse mismatch is the
  /// silent corruption that swap/replace onto a coupled Stunde used to cause.
  void _checkCouplingConsistency(List<Stunde> stunden) {
    final members = <String, List<Stunde>>{};
    for (final s in stunden) {
      final groupId = s.couplingGroupId;
      if (groupId == null) continue;
      members.putIfAbsent(groupId, () => []).add(s);
    }
    for (final entry in members.entries) {
      final violation = couplingGroupViolation(entry.value);
      if (violation != null) {
        _fail(
          'coupling group ${entry.key} inconsistent ($violation); '
          'members=${[for (final m in entry.value) m.id]}',
        );
      }
    }
  }

  /// `day` is 1-based and capped at the school week length (5 or 6 depending
  /// on `includeSaturday`).
  void _checkDayInRange(List<Stunde> stunden, ProjectSettings settings) {
    final maxDay = settings.includeSaturday ? 6 : 5;
    for (final s in stunden) {
      if (s.day < 1 || s.day > maxDay) {
        _fail(
          'stunde ${s.id} has day=${s.day} out of range [1..$maxDay] '
          '(includeSaturday=${settings.includeSaturday})',
        );
      }
    }
  }

  /// `slot` is 1-based and capped at `slotsPerDay`.
  void _checkSlotInRange(List<Stunde> stunden, ProjectSettings settings) {
    for (final s in stunden) {
      if (s.slot < 1 || s.slot > settings.slotsPerDay) {
        _fail(
          'stunde ${s.id} has slot=${s.slot} out of range '
          '[1..${settings.slotsPerDay}]',
        );
      }
    }
  }
}
