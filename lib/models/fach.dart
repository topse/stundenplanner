import 'package:dart_mappable/dart_mappable.dart';
import 'package:dart_couch/dart_couch.dart';

part 'fach.mapper.dart';

@MappableClass(discriminatorValue: 'fach')
class Fach extends CouchDocumentBase with FachMappable {
  @MappableField()
  final String name;
  @MappableField()
  final String shortName;

  Fach({
    required this.name,
    required this.shortName,
    super.id,
    super.rev,
    super.attachments,
    super.revisions,
    super.revsInfo,
    super.deleted,
    super.unmappedProps,
  });

  static final fromMap = FachMapper.fromMap;
  static final fromJson = FachMapper.fromJson;
}
