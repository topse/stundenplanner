import 'package:dart_mappable/dart_mappable.dart';
import 'package:dart_couch/dart_couch.dart';

part 'lehrer.mapper.dart';

@MappableClass(discriminatorValue: 'lehrer')
class Lehrer extends CouchDocumentBase with LehrerMappable {
  @MappableField()
  final String name;
  @MappableField()
  final String vorname;
  @MappableField()
  final String shortName;
  @MappableField()
  final int color;
  @MappableField()
  final double weeklyHours;
  @MappableField()
  final List<String> fachIds;

  Lehrer({
    required this.name,
    this.vorname = '',
    required this.shortName,
    required this.color,
    required this.weeklyHours,
    this.fachIds = const [],
    super.id,
    super.rev,
    super.attachments,
    super.revisions,
    super.revsInfo,
    super.deleted,
    super.unmappedProps,
  });

  static final fromMap = LehrerMapper.fromMap;
  static final fromJson = LehrerMapper.fromJson;
}
