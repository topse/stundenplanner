import 'package:dart_mappable/dart_mappable.dart';
import 'package:dart_couch/dart_couch.dart';

part 'stunde.mapper.dart';

@MappableClass(discriminatorValue: 'stunde')
class Stunde extends CouchDocumentBase with StundeMappable {
  @MappableField()
  final String klasseId;
  @MappableField()
  final int day;
  @MappableField()
  final int slot;
  @MappableField()
  final String teacherId;
  @MappableField()
  final String? fachId;
  @MappableField()
  final String? couplingGroupId;

  @MappableField()
  final String? raumId;

  @MappableField()
  final List<String> attributeIds;

  /// User "Hervorheben" mark. Persisted on the doc so the highlight replicates
  /// to every device/user, not just the session that toggled it.
  @MappableField()
  final bool highlighted;

  /// "Fixiert": the automatic planner (solver) must plan around this stunde
  /// and never move/replace/delete it — in every generate mode, including
  /// "Ersetzen". Manual editing (drag, context menu, delete) is unaffected;
  /// a fixed stunde behaves like any other on the wall. Persisted on the doc
  /// so the lock replicates to every device/user.
  @MappableField()
  final bool fixed;

  Stunde({
    required this.klasseId,
    required this.day,
    required this.slot,
    required this.teacherId,
    this.fachId,
    this.couplingGroupId,
    this.raumId,
    this.attributeIds = const [],
    this.highlighted = false,
    this.fixed = false,
    super.id,
    super.rev,
    super.attachments,
    super.revisions,
    super.revsInfo,
    super.deleted,
    super.unmappedProps,
  });

  static final fromMap = StundeMapper.fromMap;
  static final fromJson = StundeMapper.fromJson;
}
