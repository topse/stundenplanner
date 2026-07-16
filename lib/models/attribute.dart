import 'package:dart_mappable/dart_mappable.dart';
import 'package:dart_couch/dart_couch.dart';

part 'attribute.mapper.dart';

@MappableClass(discriminatorValue: 'attribute')
class Attribute extends CouchDocumentBase with AttributeMappable {
  @MappableField()
  final String categoryId;
  @MappableField()
  final String name;
  @MappableField()
  final double factor;
  @MappableField()
  final double order;

  Attribute({
    required this.categoryId,
    required this.name,
    required this.factor,
    required this.order,
    super.id,
    super.rev,
    super.attachments,
    super.revisions,
    super.revsInfo,
    super.deleted,
    super.unmappedProps,
  });

  static final fromMap = AttributeMapper.fromMap;
  static final fromJson = AttributeMapper.fromJson;
}
