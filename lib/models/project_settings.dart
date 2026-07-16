import 'package:dart_mappable/dart_mappable.dart';
import 'package:dart_couch/dart_couch.dart';

part 'project_settings.mapper.dart';

@MappableClass(discriminatorValue: 'projectSettings')
class ProjectSettings extends CouchDocumentBase with ProjectSettingsMappable {
  static const singletonId = 'projectSettings';

  @MappableField()
  final String schoolYear;
  @MappableField()
  final bool includeSaturday;
  @MappableField()
  final int slotsPerDay;

  ProjectSettings({
    required this.schoolYear,
    this.includeSaturday = false,
    this.slotsPerDay = 8,
    super.id = singletonId,
    super.rev,
    super.attachments,
    super.revisions,
    super.revsInfo,
    super.deleted,
    super.unmappedProps,
  });

  static final fromMap = ProjectSettingsMapper.fromMap;
  static final fromJson = ProjectSettingsMapper.fromJson;
}
