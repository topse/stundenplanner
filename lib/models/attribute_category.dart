import 'package:dart_mappable/dart_mappable.dart';
import 'package:dart_couch/dart_couch.dart';

part 'attribute_category.mapper.dart';

@MappableClass(discriminatorValue: 'attributeCategory')
class AttributeCategory extends CouchDocumentBase with AttributeCategoryMappable {
  @MappableField()
  final String name;
  @MappableField()
  final double order;

  AttributeCategory({
    required this.name,
    required this.order,
    super.id,
    super.rev,
    super.attachments,
    super.revisions,
    super.revsInfo,
    super.deleted,
    super.unmappedProps,
  });

  static final fromMap = AttributeCategoryMapper.fromMap;
  static final fromJson = AttributeCategoryMapper.fromJson;
}
