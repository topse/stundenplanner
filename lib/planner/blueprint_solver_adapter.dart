import '../models/preplan_blueprint.dart';
import '../models/stunde.dart';
import 'solver/timetable_model.dart';

/// One already-placed cell mapped back to a solver [unit] for chat-to-edit
/// (§7): the [coord] it currently sits at and the exact [stunden] docs it stands
/// for, so a re-solve's new coordinate can be written back to those same docs.
class PlacedUnit {
  PlacedUnit({required this.unit, required this.coord, required this.stunden});

  final PlacementUnit unit;
  final SlotCoord coord;
  final List<Stunde> stunden;
}

/// Translates the app's pre-plan data into the solver's [SolverInput] and maps
/// a [SolverResult] back to placed `Stunde` shapes.
///
/// This is the only file in `lib/planner/` that knows about `PreplanBlueprint`
/// / `Stunde`; the solver itself stays model-agnostic (see
/// [TimetableSolver]). Pure and Flutter-free, so it is unit-testable without a
/// DB or widget tree.
class BlueprintSolverAdapter {
  const BlueprintSolverAdapter();

  /// The planner stack (solver, constraints, edit specs, LLM prompt) is
  /// **0-based**: `day ∈ [0, numDays)`, `slot ∈ [0, numSlots)`. The app's
  /// `Stunde` docs (and the wall grid + `SanityChecker`) are **1-based**:
  /// `day ∈ [1, numDays]`, `slot ∈ [1, numSlots]`. This adapter is the sole
  /// boundary between the two spaces, so every `Stunde`↔solver crossing routes
  /// through [_toSolver] (reading a doc into solver-space) and [_toStunde]
  /// (writing a solver coord back onto a doc). Forgetting the offset placed
  /// generated lessons one row/column off and produced `day=0`/`slot=0` docs
  /// that the 1-based range checks rejected as `SanityViolation`s.
  static SlotCoord _toSolver(int day, int slot) => SlotCoord(day - 1, slot - 1);

  /// Build a solver problem from [blueprints] to (re)place, given the grid size
  /// and the room-inheritance lookup.
  ///
  /// * Each blueprint with `count = n` becomes `n` [PlacementUnit]s, with stable
  ///   ids `"<blueprintId>#<i>"` so results map back unambiguously.
  /// * A member's effective room is `member.raumId ?? klassenRaum[klasseId]`.
  /// * [obstacles] are existing stunden of classes the planner did *not* select
  ///   to (re)plan (§3.6): they pre-occupy their resources but never move. The
  ///   selected classes' own existing stunden are **not** passed here — they are
  ///   being replaced, so they must not block their own re-placement.
  /// * [attributeCategories] (`attributeId → categoryId`) resolves member /
  ///   obstacle `attributeIds` into [AttributeFootprint]s so the solver can
  ///   share a teacher/room slot between time-disjoint lessons (mirrors the
  ///   wall's `attributesTimeDisjoint`). Empty (the default) = attribute-blind.
  SolverInput buildInput({
    required Iterable<PreplanBlueprint> blueprints,
    required Map<String, String?> klassenRaum,
    required int numDays,
    required int numSlots,
    Iterable<Stunde> obstacles = const [],
    List<PlanConstraint> constraints = const [],
    List<SoftConstraint> softConstraints = const [],
    Map<String, String> attributeCategories = const {},
  }) {
    final units = <PlacementUnit>[];
    for (final b in blueprints) {
      final id = b.id;
      if (id == null) continue; // unpersisted; nothing to map a result back to
      for (var i = 0; i < b.count; i++) {
        units.add(PlacementUnit(
          id: '$id#$i',
          members: [
            for (final m in b.members)
              UnitMember(
                klasseId: m.klasseId,
                teacherId: m.teacherId,
                roomId: m.raumId ?? klassenRaum[m.klasseId],
                footprint:
                    attributeFootprintOf(m.attributeIds, attributeCategories),
              ),
          ],
        ));
      }
    }

    final fixed = <FixedAssignment>[
      for (final s in obstacles)
        FixedAssignment(
          klasseId: s.klasseId,
          teacherId: s.teacherId,
          roomId: s.raumId ?? klassenRaum[s.klasseId],
          coord: _toSolver(s.day, s.slot),
          footprint: attributeFootprintOf(s.attributeIds, attributeCategories),
        ),
    ];

    return SolverInput(
      numDays: numDays,
      numSlots: numSlots,
      units: units,
      obstacles: fixed,
      constraints: constraints,
      softConstraints: softConstraints,
    );
  }

  /// Reverse of [buildInput] for chat-to-edit (§7): map the *current* wall
  /// [stunden] back into solver units so a re-solve can keep them in place
  /// (`KeepAtSlot`) while honouring a pinned move. Grouping mirrors the wall's
  /// cell model and is the inverse of [resultToStunden]:
  ///
  /// * coupled stunden → one unit per `couplingGroupId` (a cross-class pair);
  /// * everything else → one unit per `(klasseId, day, slot)` cell, so a
  ///   multi-teacher slot becomes a single multi-member unit.
  ///
  /// Each unit's id is stable and namespaced (`coupling:<g>` / `cell:<k>|<d>|<s>`)
  /// so a [SolverResult] maps unambiguously back through [movedStundenFromResult].
  /// Member rooms are resolved the same way as obstacles
  /// (`stunde.raumId ?? klassenRaum[klasseId]`).
  List<PlacedUnit> unitsFromStunden(
    Iterable<Stunde> stunden,
    Map<String, String?> klassenRaum, {
    Map<String, String> attributeCategories = const {},
  }) {
    final coupled = <String, List<Stunde>>{};
    final cells = <String, List<Stunde>>{};
    for (final s in stunden) {
      final group = s.couplingGroupId;
      if (group != null) {
        (coupled[group] ??= []).add(s);
      } else {
        (cells['${s.klasseId}|${s.day}|${s.slot}'] ??= []).add(s);
      }
    }

    UnitMember member(Stunde s) => UnitMember(
          klasseId: s.klasseId,
          teacherId: s.teacherId,
          roomId: s.raumId ?? klassenRaum[s.klasseId],
          footprint: attributeFootprintOf(s.attributeIds, attributeCategories),
        );

    final out = <PlacedUnit>[];
    coupled.forEach((group, list) {
      final first = list.first;
      out.add(PlacedUnit(
        unit: PlacementUnit(
          id: 'coupling:$group',
          members: [for (final s in list) member(s)],
        ),
        coord: _toSolver(first.day, first.slot),
        stunden: list,
      ));
    });
    cells.forEach((key, list) {
      final first = list.first;
      out.add(PlacedUnit(
        unit: PlacementUnit(
          id: 'cell:$key',
          members: [for (final s in list) member(s)],
        ),
        coord: _toSolver(first.day, first.slot),
        stunden: list,
      ));
    });
    out.sort((a, b) => a.unit.id.compareTo(b.unit.id)); // deterministic
    return out;
  }

  /// Map a chat-to-edit re-solve back to the `Stunde` docs that actually moved:
  /// for every unit whose [SolverResult] coordinate differs from its current
  /// [PlacedUnit.coord], emit each of its stunden with the new `day`/`slot`
  /// (everything else — teacher, fach, room, coupling — preserved). Unchanged
  /// units are omitted, so the caller writes the minimal set through the wall's
  /// optimistic path as one undo entry.
  List<Stunde> movedStundenFromResult({
    required SolverResult result,
    required Map<String, PlacedUnit> placedById,
  }) {
    final out = <Stunde>[];
    final unitIds = result.placements.keys.toList()..sort(); // deterministic
    for (final unitId in unitIds) {
      final coord = result.placements[unitId]!;
      final placed = placedById[unitId];
      if (placed == null || placed.coord == coord) continue;
      for (final s in placed.stunden) {
        out.add(s.copyWith(day: coord.day + 1, slot: coord.slot + 1));
      }
    }
    return out;
  }

  /// Recover `(blueprint, occurrenceIndex)` from a [PlacementUnit] id minted by
  /// [buildInput]. Returns null for ids not in that format.
  ({String blueprintId, int occurrence})? parseUnitId(String unitId) {
    final hash = unitId.lastIndexOf('#');
    if (hash < 0) return null;
    final occ = int.tryParse(unitId.substring(hash + 1));
    if (occ == null) return null;
    return (blueprintId: unitId.substring(0, hash), occurrence: occ);
  }

  /// Map a feasible [SolverResult] back to concrete `Stunde` docs ready to be
  /// written through the wall's optimistic path (§5.1).
  ///
  /// * One `Stunde` per blueprint *member* per placed unit, carrying the
  ///   blueprint's `teacherId` / `fachId` / `attributeIds`.
  /// * **Room is stored as the member's explicit `raumId` only** — `null` when
  ///   the member inherits the class room. We deliberately do *not* bake the
  ///   solver's resolved effective room into the doc, so the placed stunde keeps
  ///   tracking `klassenRaumId` exactly like a hand-placed one.
  /// * A `paired` unit's members get one shared, freshly-minted
  ///   [newCouplingGroupId] per occurrence → a valid same-slot coupling group.
  ///
  /// Ids are injected so this stays pure and deterministically testable. Units
  /// whose blueprint is missing from [blueprintsById] are skipped (a solver bug
  /// would surface as a SanityChecker violation downstream, not here).
  List<Stunde> resultToStunden({
    required SolverResult result,
    required Map<String, PreplanBlueprint> blueprintsById,
    required String Function() newStundeId,
    required String Function() newCouplingGroupId,
  }) {
    final out = <Stunde>[];
    // Deterministic order so output (and thus undo journaling) is stable.
    final unitIds = result.placements.keys.toList()..sort();
    for (final unitId in unitIds) {
      final coord = result.placements[unitId]!;
      final parsed = parseUnitId(unitId);
      if (parsed == null) continue;
      final bp = blueprintsById[parsed.blueprintId];
      if (bp == null) continue;

      final couplingGroupId =
          bp.kind == BlueprintKind.paired ? newCouplingGroupId() : null;
      for (final m in bp.members) {
        out.add(Stunde(
          id: newStundeId(),
          klasseId: m.klasseId,
          day: coord.day + 1,
          slot: coord.slot + 1,
          teacherId: m.teacherId,
          fachId: m.fachId,
          raumId: m.raumId,
          attributeIds: m.attributeIds,
          couplingGroupId: couplingGroupId,
        ));
      }
    }
    return out;
  }
}
