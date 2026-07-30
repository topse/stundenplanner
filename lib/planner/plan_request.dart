import '../models/preplan_blueprint.dart';
import '../models/stunde.dart';
import 'blueprint_solver_adapter.dart';
import 'llm/constraint_compiler.dart';
import 'llm/constraint_spec.dart';
import 'solver/plan_constraints.dart';
import 'solver/soft_constraints.dart';
import 'solver/timetable_model.dart';

/// Weight multiplier for the **weich** form of the "Fixierte Stunden" rule:
/// a weich-fixed lesson's `KeepAtSlot` must clearly outweigh the ordinary
/// weight-1 "bleibt" keep every existing lesson gets in the warm/edit
/// re-solves, or the flag would be a no-op there.
const kFixedSoftKeepWeight = 10;

/// Which existing wall content a generation run may disturb (§5.4).
enum GenerateMode {
  /// "Plan ersetzen": delete the selected classes' existing stunden, then place
  /// every in-scope blueprint occurrence fresh.
  replace,

  /// "Anpassen": a **warm** recalculation — keep the current placement but let
  /// it move under the active constraints (minimal disturbance via `KeepAtSlot`)
  /// and fill any still-unmet occurrences. Runs through
  /// `PlanGenerationService.solveAdjust`, **not** [buildPlanRequest] (which is
  /// blueprint-occurrence based; warm needs the *current* lessons as movable
  /// units). The case below mirrors the gap scoping only so the switch
  /// stays exhaustive.
  adjust,
}

/// The solver problem plus the apply-time bookkeeping for one generation run.
/// Produced purely from data by [buildPlanRequest], so the scoping rules
/// (which blueprints, which obstacles, which stunden get replaced) are unit
/// testable without a model, DB, or widget tree.
class PlanRequest {
  PlanRequest({
    required this.input,
    required this.replacing,
    required this.blueprintsById,
    this.fixedPlacedById = const {},
    int? newUnitCount,
  }) : newUnitCount = newUnitCount ?? input.units.length;

  /// Fed to the solver.
  final SolverInput input;

  /// Existing stunden that [GenerateMode.replace] will delete before applying.
  /// Empty for [GenerateMode.adjust]. Never contains a fixed stunde while
  /// the "Fixierte Stunden" rule is active.
  final List<Stunde> replacing;

  /// Lookup used to map the solver result back to `Stunde` docs.
  final Map<String, PreplanBlueprint> blueprintsById;

  /// Fixed stunden that entered the problem as their own placement units
  /// (the "Fixierte Stunden" rule, replace mode), keyed by unit id. Hard form
  /// pins them (result coord == current coord → no doc emitted); the weich
  /// form may move them, and the solve maps those moves back through
  /// `movedStundenFromResult` with this lookup.
  final Map<String, PlacedUnit> fixedPlacedById;

  /// Number of *blueprint* units to place — excludes the fixed placement
  /// units, which only re-state existing wall content.
  final int newUnitCount;

  /// True when there is nothing to place (no in-scope blueprint) — the caller
  /// should tell the user "nichts zu planen" rather than run the solver. Fixed
  /// placement units don't count as work.
  bool get isEmpty => newUnitCount == 0;
}

/// Per-teacher, per-day (0-based) count of the obstacle [stunden] the solve
/// plans around — fed to the compiler so the `teacherMinPerDay` rule counts a
/// teacher's existing lessons in unselected classes toward their day totals.
Map<String, Map<int, int>> teacherObstacleDayCounts(Iterable<Stunde> stunden) {
  final out = <String, Map<int, int>>{};
  for (final s in stunden) {
    final byDay = out[s.teacherId] ??= {};
    final day = s.day - 1; // Stunde docs are 1-based, the solver 0-based
    byDay[day] = (byDay[day] ?? 0) + 1;
  }
  return out;
}

/// Build the solver problem + apply bookkeeping for placing the [selectedKlasseIds]'
/// blueprints, honouring the [mode] policy (§3.6, §5.4).
///
/// **Scoping rules:**
/// * A blueprint is *in scope* only when **every** member class is selected.
///   A `paired` blueprint spanning a selected and an unselected class is skipped
///   — placing it would touch the unselected class, which the planner did not
///   ask to (re)plan.
/// * Obstacles (resources the solver must avoid but never moves):
///   - `replace`  → only **unselected** classes' existing stunden. The selected
///     classes' stunden are being deleted, so they don't block their own replan.
/// * Units to place:
///   - `replace`  → `blueprint.count` occurrences each.
///
/// **Fixed stunden** (`Stunde.fixed`, the wall's per-stunde lock): governed by
/// the active preset's [FixedStundenSpec] rule. When present in
/// [constraintSpecs], replace mode keeps the selected classes' fixed stunden —
/// they leave `replacing`, become their own placement units (grouped by
/// cell/coupling like the warm path) pinned to their coord (`PinSlot`; weich →
/// heavy `KeepAtSlot`), and each blueprint's fresh count shrinks by its
/// already-fixed matches ([fixedRealRaw]) so kept lessons aren't placed twice.
/// Encoding the rule as per-unit `PinSlot`s (not obstacles) keeps the whole
/// infeasibility machinery working: the deletion search / capacity check can
/// name "Fixierte Stunden…" and the relax dialog can disable it. A fixed
/// coupling group reaching an **unselected** class can never be replanned
/// (that would touch the unselected class), so it stays a plain obstacle —
/// but still leaves `replacing`. Without the rule (disabled / old preset
/// without migration), fixed stunden are treated like any other.
PlanRequest buildPlanRequest({
  required Iterable<PreplanBlueprint> allBlueprints,
  required Map<String, int> realRaw,
  required Map<String, String?> klassenRaum,
  required Iterable<Stunde> allStunden,
  required Set<String> selectedKlasseIds,
  required GenerateMode mode,
  required int numDays,
  required int numSlots,
  Map<String, int> fixedRealRaw = const {},
  Iterable<ConstraintSpec> constraintSpecs = const [],
  EntityCatalog catalog = const EntityCatalog(),
  BlueprintSolverAdapter adapter = const BlueprintSolverAdapter(),
  Map<String, String> attributeCategories = const {},
}) {
  final fixedSpec = constraintSpecs.whereType<FixedStundenSpec>().firstOrNull;
  final respectFixed = fixedSpec != null && mode == GenerateMode.replace;

  // A coupling group locks as one unit (the UI fans the flag out); treat
  // any-fixed as all-fixed defensively so a partially-flagged group is never
  // half-deleted (which would orphan the group).
  final fixedGroups = <String>{
    for (final s in allStunden)
      if (s.fixed && s.couplingGroupId != null) s.couplingGroupId!,
  };
  final klassenByGroup = <String, Set<String>>{};
  for (final s in allStunden) {
    final g = s.couplingGroupId;
    if (g != null) (klassenByGroup[g] ??= {}).add(s.klasseId);
  }
  bool effectivelyFixed(Stunde s) =>
      s.fixed ||
      (s.couplingGroupId != null && fixedGroups.contains(s.couplingGroupId));
  bool groupCrossesSelection(Stunde s) {
    final g = s.couplingGroupId;
    if (g == null) return false;
    final klassen = klassenByGroup[g] ?? const <String>{};
    return klassen.any((k) => !selectedKlasseIds.contains(k));
  }

  // In-scope blueprints, scaled to the number of occurrences to place.
  final toPlace = <PreplanBlueprint>[];
  final blueprintsById = <String, PreplanBlueprint>{};
  for (final b in allBlueprints) {
    final id = b.id;
    if (id == null) continue;
    final allSelected = b.members.every((m) => selectedKlasseIds.contains(m.klasseId));
    if (!allSelected) continue;

    final occurrences = switch (mode) {
      // Kept fixed matches already stand on the wall — don't place them again.
      GenerateMode.replace =>
        b.count - (respectFixed ? (fixedRealRaw[id] ?? 0) : 0),
      // adjust isn't routed here (solveAdjust owns the warm path), but map it to
      // the gap count for completeness so the switch stays exhaustive.
      GenerateMode.adjust => b.count - (realRaw[id] ?? 0),
    };
    if (occurrences <= 0) continue;

    blueprintsById[id] = b;
    // Re-emit a blueprint carrying just the occurrences we still need, so the
    // adapter's `count → n units` expansion produces the right amount.
    toPlace.add(occurrences == b.count ? b : b.copyWith(count: occurrences));
  }

  // Fixed selected stunden the solver must plan around as pinned/kept units.
  // Those in a coupling group crossing the selection stay obstacles instead.
  final fixedUnitStunden = <Stunde>[
    if (respectFixed)
      for (final s in allStunden)
        if (selectedKlasseIds.contains(s.klasseId) &&
            effectivelyFixed(s) &&
            !groupCrossesSelection(s))
          s,
  ];

  final obstacles = <Stunde>[
    for (final s in allStunden)
      if (!selectedKlasseIds.contains(s.klasseId) ||
          (respectFixed && effectivelyFixed(s) && groupCrossesSelection(s)))
        s,
  ];

  final replacing = <Stunde>[
    if (mode == GenerateMode.replace)
      for (final s in allStunden)
        if (selectedKlasseIds.contains(s.klasseId) &&
            !(respectFixed && effectivelyFixed(s)))
          s,
  ];

  // The adapter mints unit ids `"<blueprintId>#<i>"` over each blueprint's
  // (occurrence-scaled) count; mirror that here so `consecutive` specs bind to
  // the right units before the solver runs.
  final unitIdsByBlueprint = <String, List<String>>{
    for (final b in toPlace)
      b.id!: [for (var i = 0; i < b.count; i++) '${b.id}#$i'],
  };
  // Per-blueprint scope so a `block` spec's domain scope (class/teacher/fach)
  // can be resolved to these units by the compiler.
  final blueprintScopes = <String, BlueprintScope>{
    for (final b in toPlace)
      b.id!: (
        klasseIds: {for (final m in b.members) m.klasseId},
        teacherIds: {for (final m in b.members) m.teacherId},
        fachIds: {
          for (final m in b.members)
            if (m.fachId != null) m.fachId!,
        },
      ),
  };
  final compiled = compileConstraintSpecs(
    constraintSpecs,
    unitIdsByBlueprint: unitIdsByBlueprint,
    catalog: catalog,
    teacherObstacleDayCounts: teacherObstacleDayCounts(obstacles),
    blueprintScopes: blueprintScopes,
  );

  final input = adapter.buildInput(
    blueprints: toPlace,
    klassenRaum: klassenRaum,
    numDays: numDays,
    numSlots: numSlots,
    obstacles: obstacles,
    constraints: compiled.hard,
    softConstraints: compiled.soft,
    attributeCategories: attributeCategories,
  );
  final newUnitCount = input.units.length;

  if (fixedUnitStunden.isEmpty) {
    return PlanRequest(
      input: input,
      replacing: replacing,
      blueprintsById: blueprintsById,
      newUnitCount: newUnitCount,
    );
  }

  // Re-state the kept fixed stunden as placement units, one per cell /
  // coupling group (same grouping as the warm path). Hard rule → PinSlot
  // (domain collapses to the current coord; relaxable + blamable by label);
  // weich → heavy KeepAtSlot (may move if the rules force it — those moves
  // map back through [PlanRequest.fixedPlacedById]).
  final fixedPlaced = adapter.unitsFromStunden(fixedUnitStunden, klassenRaum,
      attributeCategories: attributeCategories);
  final fixedLabel = fixedSpec!.label(catalog);
  final inputWithFixed = SolverInput(
    numDays: numDays,
    numSlots: numSlots,
    units: [...input.units, for (final p in fixedPlaced) p.unit],
    obstacles: input.obstacles,
    constraints: [
      ...input.constraints,
      if (!fixedSpec.soft)
        for (final p in fixedPlaced)
          PinSlot(unitId: p.unit.id, coord: p.coord, label: fixedLabel),
    ],
    softConstraints: [
      ...input.softConstraints,
      if (fixedSpec.soft)
        for (final p in fixedPlaced)
          KeepAtSlot(
            unitId: p.unit.id,
            coord: p.coord,
            weight: fixedSpec.weight * kFixedSoftKeepWeight,
            label: fixedLabel,
          ),
    ],
  );

  return PlanRequest(
    input: inputWithFixed,
    replacing: replacing,
    blueprintsById: blueprintsById,
    fixedPlacedById: {for (final p in fixedPlaced) p.unit.id: p},
    newUnitCount: newUnitCount,
  );
}
