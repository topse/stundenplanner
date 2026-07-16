import 'package:dart_mappable/dart_mappable.dart';
import 'package:dart_couch/dart_couch.dart';

part 'preplan_blueprint.mapper.dart';

/// The three blueprint shapes. Mirrors the wall's slot semantics:
/// `single` = one teacher; `combined` = multi-teacher-in-slot (≥2 distinct
/// teachers, one class); `paired` = cross-class coupling (≥2 members in
/// distinct classes). `combined` and `paired` are mutually exclusive — the
/// same XOR the wall enforces per slot — so a blueprint is never both.
@MappableEnum()
enum BlueprintKind { single, combined, paired }

/// One planned teacher-assignment inside a [PreplanBlueprint]. Embedded
/// (not its own doc): a blueprint is edited as one unit and is
/// low-contention, so the multi-doc collision argument that drives the
/// wall's per-teacher `Stunde` docs doesn't apply here.
@MappableClass()
class BlueprintMember with BlueprintMemberMappable {
  BlueprintMember({
    required this.teacherId,
    required this.klasseId,
    this.fachId,
    this.raumId,
    this.attributeIds = const [],
  });

  @MappableField()
  final String teacherId;

  /// The class this member is planned for. Equals the owning blueprint's
  /// `klasseId` for `single` / `combined`; differs per member for `paired`.
  @MappableField()
  final String klasseId;

  /// `null` = unspecified. Matching against wall stunden is by
  /// `(teacherId, fachId)`; a null fach matches that teacher's fach-less
  /// wall stunden.
  @MappableField()
  final String? fachId;

  /// `null` = inherit the class room (same rule as `Stunde.raumId`).
  @MappableField()
  final String? raumId;

  /// Stunde-Attribute ids planned for this member (Halbjahr / Woche / …).
  /// Mirrors `Stunde.attributeIds`: empty = no attributes (weight 1.0). When
  /// the blueprint is placed on the wall the created stunde inherits these,
  /// and they feed the weighted-planned total (sum of factors × class faktor).
  @MappableField()
  final List<String> attributeIds;

  static final fromMap = BlueprintMemberMapper.fromMap;
  static final fromJson = BlueprintMemberMapper.fromJson;
}

/// A *planned* assignment used by the Pre-Plan (Vorplanung) feature.
///
/// Blueprints are deliberately **decoupled** from wall `stunde` docs:
/// dragging a blueprint onto the wall creates independent stunden, and
/// deleting a blueprint never touches placed stunden. The only link is a
/// read-only match by `(teacherId, fachId)` per class (see
/// `PreplanMatcher`), which drives the sidebar's "real count" column and
/// the synthetic virtual entries for wall content with no blueprint.
///
/// **Paired storage:** one doc with `kind == paired` and members in ≥2
/// distinct classes. `klasseId` (the owner) is the alphabetically-first
/// member's class so the value is deterministic, but the
/// `blueprintsByKlasse` view emits one row per *member* class so the
/// blueprint surfaces in every involved class's sidebar.
@MappableClass(discriminatorValue: 'preplanBlueprint')
class PreplanBlueprint extends CouchDocumentBase with PreplanBlueprintMappable {
  PreplanBlueprint({
    required this.klasseId,
    required this.kind,
    required this.members,
    this.count = 1,
    this.order = 0,
    super.id,
    super.rev,
    super.attachments,
    super.revisions,
    super.revsInfo,
    super.deleted,
    super.unmappedProps,
  });

  /// Owning class (= alphabetically-first member's class for `paired`).
  @MappableField()
  final String klasseId;

  /// Planned occurrences of this blueprint (≥ 1 for a real blueprint).
  @MappableField()
  final int count;

  @MappableField()
  final BlueprintKind kind;

  /// Length 1 for `single`; ≥2 for `combined` / `paired`.
  @MappableField()
  final List<BlueprintMember> members;

  /// Sort key for the per-class sidebar row order.
  @MappableField()
  final double order;

  static final fromMap = PreplanBlueprintMapper.fromMap;
  static final fromJson = PreplanBlueprintMapper.fromJson;
}
