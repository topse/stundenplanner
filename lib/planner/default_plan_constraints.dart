/// The software-defined **default** automatic-plan constraints (THEMENSPEICHER
/// "automatic plan calculation").
///
/// Single source of truth for the built-in **"Standard"** preset (a virtual,
/// read-only entry in the picker, always exactly these rules) and for the
/// sidebar's **"Standardregeln hinzufügen"** button. Pure data (a list of
/// `ConstraintSpec.toJson()` maps) so this file stays free of any Flutter /
/// planner-layer dependency and can be reused from the DB migration too.
///
/// These mirror the six rules the migration historically seeded as
/// `planConstraint` docs (`_seedPlanConstraintDefaults`); with presets replacing
/// the always-on model, those docs are no longer applied — the defaults live
/// here instead.
library;

/// Sentinel [PlanPresetDoc]-id for the virtual built-in "Standard" preset (which
/// is *not* stored as a doc). Persisted in `UserPlanSettings.activePresetId` when
/// the user has the default active, so the picker restores it on re-open. Chosen
/// as a fixed non-UUID string that no real preset doc can collide with.
const String kDefaultPresetId = '__standard__';

/// Display name of the virtual built-in preset.
const String kDefaultPresetName = 'Standard';

const List<Map<String, dynamic>> defaultPlanConstraintSpecMaps = [
  // "Klassen beginnen in der 1. Stunde, wenn nicht ausgenommen."
  {'type': 'startsAtFirstSlot'},
  // "Klassen haben keine Freistunden zwischendurch."
  {'type': 'noGaps'},
  // "Stunden möglichst gleichmäßig über die Tage verteilen." (soft)
  {'type': 'spreadEvenly', 'weight': 1},
  // "Lehrkräfte haben höchstens 2 Freistunden pro Tag."
  {'type': 'maxGapsPerDay', 'maxGaps': 2},
  // "Unterricht in Doppelstunden (Dreierblock bei ungerader Anzahl)."
  {'type': 'doppelstunden'},
  // "Klassen haben an jedem Unterrichtstag mindestens 4 Stunden."
  {'type': 'minPerDay', 'min': 4},
  // "Lehrkräfte haben an jedem Einsatztag möglichst mindestens 4 Stunden."
  // Default weich (a hard form can be unreachable for teachers with few
  // weekly Stunden — the preflight in `capacityInfeasibility` catches that
  // and blocks the calculation when the user flips it to Hart).
  {'type': 'teacherMinPerDay', 'min': 4, 'soft': true, 'weight': 1},
  // "Fixierte Stunden bleiben unverändert" — the solver plans around every
  // stunde the user locked on the wall (even in Ersetzen mode). Migration v11
  // folds this rule into existing saved presets too.
  {'type': 'fixedStunden'},
];

/// The `type` discriminators of the default rules, for the sidebar's
/// "Standardregeln hinzufügen" affordance ("show only when one is missing").
Set<String> get defaultPlanConstraintTypes =>
    {for (final m in defaultPlanConstraintSpecMaps) m['type'] as String};
