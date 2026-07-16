import 'package:dart_mappable/dart_mappable.dart';
import 'package:dart_couch/dart_couch.dart';

part 'raum.mapper.dart';

@MappableClass(discriminatorValue: 'raum')
class Raum extends CouchDocumentBase with RaumMappable {
  @MappableField()
  final String name;

  Raum({
    required this.name,
    super.id,
    super.rev,
    super.attachments,
    super.revisions,
    super.revsInfo,
    super.deleted,
    super.unmappedProps,
  });

  static final fromMap = RaumMapper.fromMap;
  static final fromJson = RaumMapper.fromJson;
}
