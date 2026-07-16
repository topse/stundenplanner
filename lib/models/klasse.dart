import 'package:dart_mappable/dart_mappable.dart';
import 'package:dart_couch/dart_couch.dart';

part 'klasse.mapper.dart';

@MappableClass(discriminatorValue: 'klasse')
class Klasse extends CouchDocumentBase with KlasseMappable {
  @MappableField()
  final String name;
  @MappableField()
  final int color;

  @MappableField()
  final String? klassenRaumId;

  /// Multiplier applied to every stunde's teacher-weight for this klasse.
  /// Affects `stundeCountByTeacher` only — the klasse's own "Belegte Stunden"
  /// counter (raw slot count) ignores this.
  @MappableField()
  final double lehrerStundenFaktor;

  Klasse({
    required this.name,
    required this.color,
    this.klassenRaumId,
    this.lehrerStundenFaktor = 1.0,
    super.id,
    super.rev,
    super.attachments,
    super.revisions,
    super.revsInfo,
    super.deleted,
    super.unmappedProps,
  });

  static final fromMap = KlasseMapper.fromMap;
  static final fromJson = KlasseMapper.fromJson;
}
