import 'package:dart_mappable/dart_mappable.dart';
import 'package:dart_couch/dart_couch.dart';

import '../wall/column_anchor.dart';

part 'user_wall_layout.mapper.dart';

/// One entry of the per-user wall column order. The wall renders columns
/// in the order these refs appear in [UserWallLayout.anchorOrder]; anchors
/// missing from the list (a newly-created Klasse, a newly-imported Lehrer)
/// are appended in their alphabetic default position.
@MappableClass()
class AnchorRef with AnchorRefMappable {
  AnchorRef({required this.kind, required this.id});

  /// One of `klasse` / `lehrer` / `raum`. Matches `ColumnAnchor.kind`; the
  /// repository round-trips through [toAnchor] / [fromAnchor].
  @MappableField()
  final String kind;

  @MappableField()
  final String id;

  /// Decode this ref to a typed [ColumnAnchor]. Returns `null` when [kind]
  /// is unknown so the caller can drop stale entries instead of crashing.
  ColumnAnchor? toAnchor() => switch (kind) {
        'klasse' => KlasseAnchor(id),
        'lehrer' => LehrerAnchor(id),
        'raum' => RaumAnchor(id),
        _ => null,
      };

  /// Build an `AnchorRef` from any [ColumnAnchor]. Inverse of [toAnchor].
  static AnchorRef fromAnchor(ColumnAnchor anchor) =>
      AnchorRef(kind: anchor.kind, id: anchor.id);

  static final fromMap = AnchorRefMapper.fromMap;
  static final fromJson = AnchorRefMapper.fromJson;
}

/// Per-user wall layout — one named, ordered list per toolbar preset.
///
/// Each kind-preset stores *just the ordering* of every anchor of that
/// kind. Empty list → fall back to alphabetic default. Newly created
/// anchors of that kind are auto-appended at the end of the visible list
/// at render time (saved-ids first, unsaved-known ids appended
/// alphabetic). The user never has to manually "add" a new klasse to the
/// Klassen preset — Phase 5's Custom preset is where curation lives.
///
/// One doc per user (id pattern `userWallLayout-<sanitized-username>`).
/// Lookup via the `userWallLayoutByUsername` view (migration v5). Created
/// lazily on the user's first reorder; an absent doc is equivalent to
/// every preset being empty (= alphabetic default everywhere).
///
/// **Schema history.** Phase 2 shipped with a single flat
/// `anchorOrder: List<AnchorRef>` and derived each preset by kind-filter.
/// Phase 4 split that into named lists so Phase 5's curated mixed-kind
/// preset (`hybridLayout`, not in this file yet) can co-exist without
/// fighting the kind-presets over a shared ordering. Legacy `anchorOrder`
/// data is migrated on first load by [TimetableDataModel.init].
@MappableClass(discriminatorValue: 'userWallLayout')
class UserWallLayout extends CouchDocumentBase with UserWallLayoutMappable {
  @MappableField()
  final String username;

  /// Klasse ids in user-defined column order for the Klassen preset.
  /// Empty → fall back to alphabetic default and append newly created
  /// klassen at the end.
  @MappableField()
  final List<String> klassenOrder;

  /// Lehrer ids in user-defined column order for the Lehrer preset.
  @MappableField()
  final List<String> lehrerOrder;

  /// Raum ids in user-defined column order for the Räume preset.
  @MappableField()
  final List<String> raumOrder;

  /// Curated mixed-kind list for the Custom preset (Phase 5). Unlike the
  /// three kind-presets above, this **does not** auto-append newly
  /// created anchors — the user picks which columns are visible via the
  /// header menu's Insert / Replace / Remove actions. Empty list →
  /// empty wall + "Spalte hinzufügen" CTA.
  @MappableField()
  final List<AnchorRef> hybridLayout;

  UserWallLayout({
    required this.username,
    this.klassenOrder = const [],
    this.lehrerOrder = const [],
    this.raumOrder = const [],
    this.hybridLayout = const [],
    super.id,
    super.rev,
    super.attachments,
    super.revisions,
    super.revsInfo,
    super.deleted,
    super.unmappedProps,
  });

  static final fromMap = UserWallLayoutMapper.fromMap;
  static final fromJson = UserWallLayoutMapper.fromJson;
}
