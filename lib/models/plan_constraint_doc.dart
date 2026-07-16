import 'package:dart_mappable/dart_mappable.dart';
import 'package:dart_couch/dart_couch.dart';

part 'plan_constraint_doc.mapper.dart';

/// A persisted, school-wide automatic-plan constraint (CLAUDE.md §"Automatic plan
/// generation"). The planner's constraint set lives in the DB and is **always
/// applied** to every generation run, individually toggleable — so a rule typed
/// once ("Sporthalle nur Di 3./4.") keeps holding without being re-entered.
///
/// [spec] is a [ConstraintSpec.toJson] map (the closed, typed vocabulary), kept
/// as raw JSON so this model carries no dependency on the planner layer; it is
/// reconstructed by `constraintSpecFromJson` at use time, where dangling entity
/// ids (a since-deleted teacher) are caught against the live catalog rather than
/// at load. [origin] is `system` for the seeded defaults (which carry a stable
/// [systemKey]) and `user` for ones the planner added via the chat. Deleting a
/// seeded default sticks — the migration that seeds them runs once.
@MappableClass(discriminatorValue: 'planConstraint')
class PlanConstraintDoc extends CouchDocumentBase with PlanConstraintDocMappable {
  /// Deterministic id for a seeded system default, so re-seeding is idempotent.
  static String systemDocId(String systemKey) => 'planconstraint-sys-$systemKey';

  /// The constraint payload — a `ConstraintSpec.toJson()` map.
  @MappableField()
  final Map<String, dynamic> spec;

  /// Whether this constraint is applied to runs. Toggled in the planner sidebar.
  @MappableField()
  final bool enabled;

  /// `system` (seeded default) or `user` (added via the sidebar chat).
  @MappableField()
  final String origin;

  /// Stable key for a seeded system default (e.g. `noGaps`), else null.
  @MappableField()
  final String? systemKey;

  /// Username of the planner who created this (audit / "wer hat die Regel
  /// angelegt"); null for seeded defaults.
  @MappableField()
  final String? createdBy;

  /// ISO-8601 creation timestamp; null for seeded defaults.
  @MappableField()
  final String? createdAt;

  PlanConstraintDoc({
    required this.spec,
    this.enabled = true,
    this.origin = 'user',
    this.systemKey,
    this.createdBy,
    this.createdAt,
    super.id,
    super.rev,
    super.attachments,
    super.revisions,
    super.revsInfo,
    super.deleted,
    super.unmappedProps,
  });

  static final fromMap = PlanConstraintDocMapper.fromMap;
  static final fromJson = PlanConstraintDocMapper.fromJson;
}
