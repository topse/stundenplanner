import 'package:dart_mappable/dart_mappable.dart';
import 'package:dart_couch/dart_couch.dart';

part 'plan_preset_doc.mapper.dart';

/// One constraint inside a [PlanPresetDoc]. Embedded (not its own doc): a preset
/// is edited as one unit and is low-contention, so the multi-doc collision
/// argument that drives the wall's per-teacher `Stunde` docs doesn't apply here
/// (same rationale as `BlueprintMember`).
///
/// [spec] is a `ConstraintSpec.toJson()` map (the closed, typed vocabulary),
/// kept as raw JSON so this model carries no dependency on the planner layer; it
/// is reconstructed by `constraintSpecFromJson` at use time (dangling entity ids
/// are caught then against the live catalog). [enabled] mirrors the sidebar's
/// per-rule on/off toggle; a disabled entry is kept in the preset but not fed to
/// the solver.
@MappableClass()
class PresetConstraint with PresetConstraintMappable {
  PresetConstraint({
    required this.spec,
    this.enabled = true,
  });

  @MappableField()
  final Map<String, dynamic> spec;

  @MappableField()
  final bool enabled;

  static final fromMap = PresetConstraintMapper.fromMap;
  static final fromJson = PresetConstraintMapper.fromJson;
}

/// A **named, school-wide** automatic-plan configuration (THEMENSPEICHER
/// "automatic plan calculation"). Presets *replace* the former always-on
/// constraint set: a plan run uses the constraints of the currently **active**
/// preset only. One doc per preset; the active preset is remembered **per user**
/// (`UserPlanSettings.activePresetId`).
///
/// The built-in **"Standard"** preset is *not* stored as a doc — it is a virtual
/// entry added to the picker (always the six software defaults, read-only) and
/// is active whenever the user hasn't selected another. So the doc set holds
/// only user-created presets.
@MappableClass(discriminatorValue: 'planPreset')
class PlanPresetDoc extends CouchDocumentBase with PlanPresetDocMappable {
  PlanPresetDoc({
    required this.name,
    this.constraints = const [],
    this.klasseIds = const [],
    this.mode = 'replace',
    super.id,
    super.rev,
    super.attachments,
    super.revisions,
    super.revsInfo,
    super.deleted,
    super.unmappedProps,
  });

  /// Display name shown in the picker (unique-per-school by convention, not
  /// enforced — two presets may share a name).
  @MappableField()
  final String name;

  /// The saved constraint configuration (each entry a spec + enabled flag).
  @MappableField()
  final List<PresetConstraint> constraints;

  /// The class selection saved with this preset.
  @MappableField()
  final List<String> klasseIds;

  /// The generation policy saved with this preset, as a `GenerateMode` name
  /// (`adjust` / `replace`). Stored as a string so this model carries no
  /// dependency on the planner layer; the sidebar maps it back to the enum and
  /// falls back to `replace` for an unknown/absent value (so a legacy `fillOnly`
  /// preset re-opens in `replace`). The mode
  /// is **per preset** (not per user), so each preset re-opens in its own mode;
  /// the virtual Standard preset uses `replace` (plan from scratch). Absent on
  /// pre-existing docs → decodes to the `replace` default.
  @MappableField()
  final String mode;

  static final fromMap = PlanPresetDocMapper.fromMap;
  static final fromJson = PlanPresetDocMapper.fromJson;
}
