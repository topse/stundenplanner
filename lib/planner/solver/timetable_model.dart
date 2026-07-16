/// Pure, Flutter-free input/output model for the timetabling solver.
///
/// This layer is the load-bearing decision of the "automatic plan" feature
/// (see CLAUDE.md §"Automatic plan generation"): a *solver* decides placements, never an
/// LLM. It is deliberately decoupled from the app's `Stunde`/`PreplanBlueprint`
/// models — the [BlueprintSolverAdapter] translates those into these plain
/// types so the search code stays a small, exhaustively testable library with
/// no DB, widget, or even `dart_mappable` dependency. That also keeps it
/// isolate-/web-worker-friendly (it can run via `compute` off the UI thread).
///
/// Vocabulary:
/// * [PlacementUnit] — one occurrence to place onto the wall (a blueprint with
///   `count = n` yields `n` units). Only its `(day, slot)` is free; everything
///   else (members, teachers, rooms, classes) is fixed.
/// * [FixedAssignment] — an already-placed lesson the solver must work around
///   (e.g. an unselected class's existing stunden — see §3.6). It occupies its
///   resources but is never moved.
library;

/// Practical cost infinity for the solver and every consumer of its
/// heartbeats. **Web-safe plain literal (2^52), deliberately not a bit
/// shift**: dart2js compiles bitwise shifts with JavaScript semantics, so a
/// shift count ≥ 32 truncates to **zero** — `1 << 62` is literally `0` in a
/// JS build. That zeroed the old sentinels and broke incumbent tracking on
/// the deployed web (non-wasm) build: `cost < (1 << 62)` was `cost < 0`,
/// never true, so Anwenden's `cancel(useBest: true)` found no incumbent and
/// aborted with "Berechnung abgebrochen". 2^52 is exactly representable as a
/// double, far above any real plan cost, and identical on VM, dart2wasm and
/// dart2js. Never introduce a shift ≥ 32 in web-compiled code.
const int kCostInfinity = 0x10000000000000;

/// `bestCost` heartbeat threshold: values at or above it mean "no feasible
/// plan found yet" (the solver reports [kCostInfinity] then); below it the
/// heartbeat carries a real incumbent cost. 2^50 — same web-safety rules as
/// [kCostInfinity], and any genuine cost stays far below it.
const int kNoIncumbentCost = 0x4000000000000;

/// A `(day, slot)` coordinate on the wall grid. `day ∈ [0, numDays)`,
/// `slot ∈ [0, numSlots)`. Value type with deterministic ordering so search
/// and tests are reproducible.
class SlotCoord implements Comparable<SlotCoord> {
  const SlotCoord(this.day, this.slot);

  final int day;
  final int slot;

  @override
  int compareTo(SlotCoord o) {
    final d = day.compareTo(o.day);
    return d != 0 ? d : slot.compareTo(o.slot);
  }

  @override
  bool operator ==(Object other) =>
      other is SlotCoord && other.day == day && other.slot == slot;

  @override
  int get hashCode => Object.hash(day, slot);

  @override
  String toString() => '($day,$slot)';
}

/// Attribute footprint of one lesson for **time-disjointness**: attribute
/// category id → the lesson's attribute ids within that category. Mirrors the
/// wall's `TimetableDataModel.attributesTimeDisjoint` rule — attributes within
/// one category are mutually exclusive alternatives in the executed plan
/// (e.g. "1. Halbjahr" vs "2. Halbjahr"), so two lessons whose footprints are
/// disjoint in some shared category never really co-occur and may share a
/// teacher or room in one slot. The category resolution happens in the
/// adapter (the solver stays model-agnostic); an empty footprint means "runs
/// always" and overlaps everything.
typedef AttributeFootprint = Map<String, Set<String>>;

/// True when two footprints can never be active at the same real-world time:
/// some category present in **both** shares no attribute. Pure counterpart of
/// the wall's `attributesTimeDisjoint` — keep the two in sync.
bool footprintsTimeDisjoint(AttributeFootprint a, AttributeFootprint b) {
  if (a.isEmpty || b.isEmpty) return false;
  for (final entry in a.entries) {
    final bSet = b[entry.key];
    if (bSet == null) continue;
    if (!entry.value.any(bSet.contains)) return true;
  }
  return false;
}

/// Build an [AttributeFootprint] from raw attribute ids given the
/// `attributeId → categoryId` lookup. Ids without a known category are
/// skipped (same tolerance as the wall's `weightFor`).
AttributeFootprint attributeFootprintOf(
  Iterable<String> attributeIds,
  Map<String, String> categoryByAttributeId,
) {
  AttributeFootprint? out;
  for (final id in attributeIds) {
    final category = categoryByAttributeId[id];
    if (category == null) continue;
    ((out ??= {}).putIfAbsent(category, () => {})).add(id);
  }
  return out ?? const {};
}

/// One member of a [PlacementUnit]: a single teacher teaching a single class,
/// optionally in a specific room. Mirrors a `BlueprintMember`, but with the
/// **effective** room already resolved (`member.raumId ?? klassenRaumId`) — the
/// solver only knows resource ids, not inheritance rules.
class UnitMember {
  const UnitMember({
    required this.klasseId,
    required this.teacherId,
    this.roomId,
    this.footprint = const {},
  });

  final String klasseId;
  final String teacherId;

  /// Effective room id, or `null` when the lesson imposes no room constraint
  /// (the class has no `klassenRaumId` and the member set none).
  final String? roomId;

  /// Attribute footprint for time-disjointness — see [AttributeFootprint].
  /// Empty (the default) = the lesson runs always.
  final AttributeFootprint footprint;

  @override
  String toString() => '$klasseId/$teacherId/${roomId ?? '-'}';
}

/// One occurrence the solver must place at exactly one `(day, slot)`.
///
/// * `single`   → one member.
/// * `combined` → ≥2 members, same class, distinct teachers (multi-teacher slot).
/// * `paired`   → ≥2 members in distinct classes (becomes a coupling group).
///
/// The kind is implicit in the member set and need not be stored: the solver
/// treats every unit uniformly — it occupies its members' resources at one
/// slot. [id] is opaque to the solver (used to map results back to blueprints).
class PlacementUnit {
  PlacementUnit({required this.id, required this.members})
      : assert(members.isNotEmpty, 'a unit must have at least one member'),
        teacherIds = {for (final m in members) m.teacherId},
        klasseIds = {for (final m in members) m.klasseId},
        roomIds = {
          for (final m in members)
            if (m.roomId != null) m.roomId!,
        },
        hasAttributeFootprints = members.any((m) => m.footprint.isNotEmpty);

  final String id;
  final List<UnitMember> members;

  /// Pre-computed resource sets — every distinct resource this unit occupies at
  /// whatever slot it lands on. Used for the all-different conflict checks and
  /// the forward-checking "do these two units share a resource?" test.
  final Set<String> teacherIds;
  final Set<String> klasseIds;
  final Set<String> roomIds;

  /// True when any member carries an attribute footprint — the fast-path gate
  /// for the disjointness refinement in [conflictsWith] (footprint-free inputs
  /// keep the original pure set-intersection cost).
  final bool hasAttributeFootprints;

  /// Whether placing this unit at the same slot as [other] would violate any
  /// hard constraint (§3.2): a shared class, or a shared teacher / room whose
  /// member pair is not **time-disjoint by attributes** (mutually exclusive
  /// attributes from one category — see [footprintsTimeDisjoint]). A shared
  /// class stays a conflict regardless of attributes: one unit per class-slot
  /// is the wall's cell model, and relaxing it would break every per-class
  /// counting constraint (NoGaps / MinPerDay / …).
  ///
  /// Note rooms are cross-class by construction here — two members in the *same*
  /// class never end up in different units (a multi-teacher slot is one
  /// `combined` unit), so a shared room across two distinct units always means
  /// distinct classes, matching the wall's cross-class-only room rule.
  bool conflictsWith(PlacementUnit other) {
    if (klasseIds.any(other.klasseIds.contains)) return true;
    final sharedTeacher = teacherIds.any(other.teacherIds.contains);
    final sharedRoom = roomIds.any(other.roomIds.contains);
    if (!sharedTeacher && !sharedRoom) return false;
    if (!hasAttributeFootprints || !other.hasAttributeFootprints) return true;
    // Member-pairwise: the shared teacher/room only conflicts when the
    // sharing pair is not time-disjoint by attributes.
    for (final m in members) {
      for (final o in other.members) {
        final hit = m.teacherId == o.teacherId ||
            (m.roomId != null && m.roomId == o.roomId);
        if (hit && !footprintsTimeDisjoint(m.footprint, o.footprint)) {
          return true;
        }
      }
    }
    return false;
  }

  @override
  String toString() => 'Unit($id: ${members.join(' + ')})';
}

/// A lesson that is already placed and must not move — its resources are
/// occupied at its [coord] for the duration of the solve. Built from the
/// existing stunden of classes the user did *not* select to (re)plan (§3.6).
class FixedAssignment {
  const FixedAssignment({
    required this.klasseId,
    required this.teacherId,
    required this.coord,
    this.roomId,
    this.footprint = const {},
  });

  final String klasseId;
  final String teacherId;
  final String? roomId;
  final SlotCoord coord;

  /// Attribute footprint for time-disjointness — a unit whose sharing member
  /// is disjoint from this obstacle may still use the slot (teacher/room only;
  /// the obstacle's class blocks its slot regardless).
  final AttributeFootprint footprint;
}

/// A prompt-derived constraint (CLAUDE.md §"Automatic plan generation") — the closed, typed
/// vocabulary the NL layer compiles natural-language rules into. The solver
/// applies every constraint through two hooks; each concrete constraint
/// overrides only the one(s) it needs:
///
/// * [allowedFor] — a **unary** domain filter applied once at setup (e.g.
///   "Lehrer X nicht Mo 1.–2."). The default keeps the whole domain.
/// * [permits] — a **relational** check run after each tentative placement
///   during search. Returns `false` as soon as the (possibly partial)
///   assignment definitively violates the constraint, so the search backtracks.
///   Completion-only constraints (e.g. "keine Freistunden") permit every partial
///   state and judge once their scope is fully assigned. The default permits all.
///
/// [label] is the German text reused by the confirmation UI and the
/// infeasibility report (§3.3). Concrete implementations live in
/// `plan_constraints.dart`.
abstract class PlanConstraint {
  const PlanConstraint();

  Iterable<SlotCoord> allowedFor(PlacementUnit unit, Iterable<SlotCoord> domain) =>
      domain;

  bool permits(
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
  ) =>
      true;

  /// **Forward propagation** hook: unit ids whose placement should trigger
  /// [propagate] on their still-unassigned co-members. Empty (the default) means
  /// the constraint does no propagation — it is checked lazily via [permits]
  /// only. A relational constraint that tightly couples specific units (e.g.
  /// [Consecutive] = a Doppelstunde) overrides this so the solver prunes the
  /// partner's domain *immediately* instead of discovering the conflict deep in
  /// the search — without it the coupled partner "wanders" and the search
  /// thrashes near the root (measured: doppelstunden collapse the solve rate).
  Set<String> get propagatesFor => const {};

  /// Given [placedId] was just assigned [coord], return the subset of [domain]
  /// still valid for the co-member [targetId]. Must be **sound**: never drop a
  /// slot that could appear in a valid completion (an over-eager filter would
  /// make the solver miss real solutions). Default: unchanged.
  Iterable<SlotCoord> propagate(
    String placedId,
    SlotCoord coord,
    String targetId,
    Iterable<SlotCoord> domain,
  ) =>
      domain;

  String get label;
}

/// A **soft** constraint (CLAUDE.md §"Automatic plan generation"): a preference the solver
/// minimises rather than a rule it must satisfy. It never makes a problem
/// infeasible — it only makes some valid plans cost more than others.
///
/// The objective is **additive over placements**: a plan's total cost is the
/// sum of [costFor] across every placed unit. That additivity is load-bearing —
/// it makes a partial assignment's cost a *sound lower bound* on any completion,
/// which is what lets [TimetableSolver] branch-and-bound prune.
///
/// [costFor] receives the *partial* [assignment] (the units placed **before**
/// [unit], by id → coord) and [unitsById], so a cost may be a **marginal** that
/// depends on where earlier units landed — e.g. a convex per-day load penalty
/// (`SpreadAcrossDays`). The lower bound stays sound as long as the marginal is
/// **non-negative and monotone non-decreasing**: a later placement may only
/// *add* cost, never reduce an already-counted one. That admits convex
/// spreading but still rules out a preference a later placement could *lower*
/// (e.g. minimise teacher gap-hours). Most constraints ignore the assignment
/// and depend only on `(unit, coord)`. Concrete encoders live in
/// `soft_constraints.dart`.
abstract class SoftConstraint {
  const SoftConstraint();

  /// Non-negative penalty for placing [unit] at [coord], given the units already
  /// placed ([assignment] = id → coord, [unitsById] = id → unit). Must be `>= 0`
  /// and, when it reads [assignment], a monotone non-decreasing marginal (see
  /// the class doc) so the branch-and-bound bound stays valid.
  int costFor(
    PlacementUnit unit,
    SlotCoord coord,
    Map<String, SlotCoord> assignment,
    Map<String, PlacementUnit> unitsById,
  );

  /// A **sound floor** on this constraint's total contribution to *any*
  /// complete assignment of [unitsById] on a `numDays × numSlots` grid: every
  /// feasible plan costs at least this much here, no matter the other rules
  /// (extra constraints can only raise the true optimum, never undercut a
  /// sound floor). Summed across the active soft constraints
  /// ([softObjectiveLowerBound]) it certifies optimality — a plan whose total
  /// cost *reaches* the summed floor is provably "Besser geht's nicht".
  /// **May be loose** (0 is always sound), so an unreached floor proves
  /// nothing; never return a value a valid plan could beat.
  int lowerBound(
    int numDays,
    int numSlots,
    Map<String, PlacementUnit> unitsById,
  ) =>
      0;

  /// A **ceiling** on this constraint's total contribution to any complete
  /// assignment — the worst any plan can plausibly cost here. Together with
  /// [lowerBound] it anchors the solution **score** (`10` = at the floor,
  /// `0` = at the ceiling, see `solutionScore`). Direction of error: a *loose*
  /// ceiling makes scores read optimistic; an undercut ceiling only clamps a
  /// score to 0 — neither breaks anything hard, so a pragmatic tight-ish bound
  /// beats an unattainably huge sound one. The default claims **no headroom**
  /// (ceiling = floor): any excess scores 0 — override with a real ceiling on
  /// every concrete constraint.
  int upperBound(
    int numDays,
    int numSlots,
    Map<String, PlacementUnit> unitsById,
  ) =>
      lowerBound(numDays, numSlots, unitsById);

  /// German text for any future objective/explanation UI; mirrors [label] on
  /// [PlanConstraint].
  String get label;
}

/// The complete, self-contained problem fed to [TimetableSolver].
class SolverInput {
  SolverInput({
    required this.numDays,
    required this.numSlots,
    required this.units,
    this.obstacles = const [],
    this.constraints = const [],
    this.softConstraints = const [],
  })  : assert(numDays > 0),
        assert(numSlots > 0);

  /// `includeSaturday ? 6 : 5` from `ProjectSettings`.
  final int numDays;

  /// `ProjectSettings.slotsPerDay`.
  final int numSlots;

  final List<PlacementUnit> units;
  final List<FixedAssignment> obstacles;

  /// Prompt-derived constraints (§3.3); empty for a hard-constraints-only solve.
  final List<PlanConstraint> constraints;

  /// Soft preferences (§3.4) the solver minimises as an additive objective.
  /// Empty → the solver returns the first feasible plan (no optimisation pass).
  final List<SoftConstraint> softConstraints;

  /// Every grid coordinate, in deterministic order (day-major).
  List<SlotCoord> allSlots() => [
        for (var d = 0; d < numDays; d++)
          for (var s = 0; s < numSlots; s++) SlotCoord(d, s),
      ];
}

/// The solver's verdict. [feasible] solutions carry a complete
/// `unitId → SlotCoord` map covering every unit in the input.
class SolverResult {
  const SolverResult.feasible(this.placements) : feasible = true;

  const SolverResult.infeasible()
      : feasible = false,
        placements = const {};

  final bool feasible;
  final Map<String, SlotCoord> placements;

  @override
  String toString() =>
      feasible ? 'SolverResult.feasible(${placements.length})' : 'SolverResult.infeasible';
}
