// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
// ignore_for_file: type=lint
// ignore_for_file: invalid_use_of_protected_member
// ignore_for_file: unused_element, unnecessary_cast, override_on_non_overriding_member
// ignore_for_file: strict_raw_type, inference_failure_on_untyped_parameter

part of 'project_settings.dart';

class ProjectSettingsMapper extends SubClassMapperBase<ProjectSettings> {
  ProjectSettingsMapper._();

  static ProjectSettingsMapper? _instance;
  static ProjectSettingsMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = ProjectSettingsMapper._());
      CouchDocumentBaseMapper.ensureInitialized().addSubMapper(_instance!);
      AttachmentInfoMapper.ensureInitialized();
      RevisionsMapper.ensureInitialized();
      RevsInfoMapper.ensureInitialized();
    }
    return _instance!;
  }

  @override
  final String id = 'ProjectSettings';

  static String _$schoolYear(ProjectSettings v) => v.schoolYear;
  static const Field<ProjectSettings, String> _f$schoolYear = Field(
    'schoolYear',
    _$schoolYear,
  );
  static bool _$includeSaturday(ProjectSettings v) => v.includeSaturday;
  static const Field<ProjectSettings, bool> _f$includeSaturday = Field(
    'includeSaturday',
    _$includeSaturday,
    opt: true,
    def: false,
  );
  static int _$slotsPerDay(ProjectSettings v) => v.slotsPerDay;
  static const Field<ProjectSettings, int> _f$slotsPerDay = Field(
    'slotsPerDay',
    _$slotsPerDay,
    opt: true,
    def: 8,
  );
  static String? _$id(ProjectSettings v) => v.id;
  static const Field<ProjectSettings, String> _f$id = Field(
    'id',
    _$id,
    key: r'_id',
    opt: true,
    def: ProjectSettings.singletonId,
  );
  static String? _$rev(ProjectSettings v) => v.rev;
  static const Field<ProjectSettings, String> _f$rev = Field(
    'rev',
    _$rev,
    key: r'_rev',
    opt: true,
  );
  static Map<String, AttachmentInfo>? _$attachments(ProjectSettings v) =>
      v.attachments;
  static const Field<ProjectSettings, Map<String, AttachmentInfo>>
  _f$attachments = Field(
    'attachments',
    _$attachments,
    key: r'_attachments',
    opt: true,
  );
  static Revisions? _$revisions(ProjectSettings v) => v.revisions;
  static const Field<ProjectSettings, Revisions> _f$revisions = Field(
    'revisions',
    _$revisions,
    key: r'_revisions',
    opt: true,
  );
  static List<RevsInfo>? _$revsInfo(ProjectSettings v) => v.revsInfo;
  static const Field<ProjectSettings, List<RevsInfo>> _f$revsInfo = Field(
    'revsInfo',
    _$revsInfo,
    key: r'_revs_info',
    opt: true,
  );
  static bool _$deleted(ProjectSettings v) => v.deleted;
  static const Field<ProjectSettings, bool> _f$deleted = Field(
    'deleted',
    _$deleted,
    key: r'_deleted',
    opt: true,
    def: false,
  );
  static Map<String, dynamic> _$unmappedProps(ProjectSettings v) =>
      v.unmappedProps;
  static const Field<ProjectSettings, Map<String, dynamic>> _f$unmappedProps =
      Field('unmappedProps', _$unmappedProps, opt: true, def: const {});

  @override
  final MappableFields<ProjectSettings> fields = const {
    #schoolYear: _f$schoolYear,
    #includeSaturday: _f$includeSaturday,
    #slotsPerDay: _f$slotsPerDay,
    #id: _f$id,
    #rev: _f$rev,
    #attachments: _f$attachments,
    #revisions: _f$revisions,
    #revsInfo: _f$revsInfo,
    #deleted: _f$deleted,
    #unmappedProps: _f$unmappedProps,
  };
  @override
  final bool ignoreNull = true;

  @override
  final String discriminatorKey = '!doc_type';
  @override
  final dynamic discriminatorValue = 'projectSettings';
  @override
  late final ClassMapperBase superMapper =
      CouchDocumentBaseMapper.ensureInitialized();

  @override
  final MappingHook superHook = const ChainedHook([
    CouchDocumentBaseRawHook(),
    UnmappedPropertiesHook('unmappedProps'),
  ]);

  static ProjectSettings _instantiate(DecodingData data) {
    return ProjectSettings(
      schoolYear: data.dec(_f$schoolYear),
      includeSaturday: data.dec(_f$includeSaturday),
      slotsPerDay: data.dec(_f$slotsPerDay),
      id: data.dec(_f$id),
      rev: data.dec(_f$rev),
      attachments: data.dec(_f$attachments),
      revisions: data.dec(_f$revisions),
      revsInfo: data.dec(_f$revsInfo),
      deleted: data.dec(_f$deleted),
      unmappedProps: data.dec(_f$unmappedProps),
    );
  }

  @override
  final Function instantiate = _instantiate;

  static ProjectSettings fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<ProjectSettings>(map);
  }

  static ProjectSettings fromJson(String json) {
    return ensureInitialized().decodeJson<ProjectSettings>(json);
  }
}

mixin ProjectSettingsMappable {
  String toJson() {
    return ProjectSettingsMapper.ensureInitialized()
        .encodeJson<ProjectSettings>(this as ProjectSettings);
  }

  Map<String, dynamic> toMap() {
    return ProjectSettingsMapper.ensureInitialized().encodeMap<ProjectSettings>(
      this as ProjectSettings,
    );
  }

  ProjectSettingsCopyWith<ProjectSettings, ProjectSettings, ProjectSettings>
  get copyWith =>
      _ProjectSettingsCopyWithImpl<ProjectSettings, ProjectSettings>(
        this as ProjectSettings,
        $identity,
        $identity,
      );
  @override
  String toString() {
    return ProjectSettingsMapper.ensureInitialized().stringifyValue(
      this as ProjectSettings,
    );
  }

  @override
  bool operator ==(Object other) {
    return ProjectSettingsMapper.ensureInitialized().equalsValue(
      this as ProjectSettings,
      other,
    );
  }

  @override
  int get hashCode {
    return ProjectSettingsMapper.ensureInitialized().hashValue(
      this as ProjectSettings,
    );
  }
}

extension ProjectSettingsValueCopy<$R, $Out>
    on ObjectCopyWith<$R, ProjectSettings, $Out> {
  ProjectSettingsCopyWith<$R, ProjectSettings, $Out> get $asProjectSettings =>
      $base.as((v, t, t2) => _ProjectSettingsCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class ProjectSettingsCopyWith<$R, $In extends ProjectSettings, $Out>
    implements CouchDocumentBaseCopyWith<$R, $In, $Out> {
  @override
  MapCopyWith<
    $R,
    String,
    AttachmentInfo,
    AttachmentInfoCopyWith<$R, AttachmentInfo, AttachmentInfo>
  >?
  get attachments;
  @override
  RevisionsCopyWith<$R, Revisions, Revisions>? get revisions;
  @override
  ListCopyWith<$R, RevsInfo, RevsInfoCopyWith<$R, RevsInfo, RevsInfo>>?
  get revsInfo;
  @override
  MapCopyWith<$R, String, dynamic, ObjectCopyWith<$R, dynamic, dynamic>?>
  get unmappedProps;
  @override
  $R call({
    String? schoolYear,
    bool? includeSaturday,
    int? slotsPerDay,
    String? id,
    String? rev,
    Map<String, AttachmentInfo>? attachments,
    Revisions? revisions,
    List<RevsInfo>? revsInfo,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  });
  ProjectSettingsCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  );
}

class _ProjectSettingsCopyWithImpl<$R, $Out>
    extends ClassCopyWithBase<$R, ProjectSettings, $Out>
    implements ProjectSettingsCopyWith<$R, ProjectSettings, $Out> {
  _ProjectSettingsCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<ProjectSettings> $mapper =
      ProjectSettingsMapper.ensureInitialized();
  @override
  MapCopyWith<
    $R,
    String,
    AttachmentInfo,
    AttachmentInfoCopyWith<$R, AttachmentInfo, AttachmentInfo>
  >?
  get attachments => $value.attachments != null
      ? MapCopyWith(
          $value.attachments!,
          (v, t) => v.copyWith.$chain(t),
          (v) => call(attachments: v),
        )
      : null;
  @override
  RevisionsCopyWith<$R, Revisions, Revisions>? get revisions =>
      $value.revisions?.copyWith.$chain((v) => call(revisions: v));
  @override
  ListCopyWith<$R, RevsInfo, RevsInfoCopyWith<$R, RevsInfo, RevsInfo>>?
  get revsInfo => $value.revsInfo != null
      ? ListCopyWith(
          $value.revsInfo!,
          (v, t) => v.copyWith.$chain(t),
          (v) => call(revsInfo: v),
        )
      : null;
  @override
  MapCopyWith<$R, String, dynamic, ObjectCopyWith<$R, dynamic, dynamic>?>
  get unmappedProps => MapCopyWith(
    $value.unmappedProps,
    (v, t) => ObjectCopyWith(v, $identity, t),
    (v) => call(unmappedProps: v),
  );
  @override
  $R call({
    String? schoolYear,
    bool? includeSaturday,
    int? slotsPerDay,
    Object? id = $none,
    Object? rev = $none,
    Object? attachments = $none,
    Object? revisions = $none,
    Object? revsInfo = $none,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  }) => $apply(
    FieldCopyWithData({
      if (schoolYear != null) #schoolYear: schoolYear,
      if (includeSaturday != null) #includeSaturday: includeSaturday,
      if (slotsPerDay != null) #slotsPerDay: slotsPerDay,
      if (id != $none) #id: id,
      if (rev != $none) #rev: rev,
      if (attachments != $none) #attachments: attachments,
      if (revisions != $none) #revisions: revisions,
      if (revsInfo != $none) #revsInfo: revsInfo,
      if (deleted != null) #deleted: deleted,
      if (unmappedProps != null) #unmappedProps: unmappedProps,
    }),
  );
  @override
  ProjectSettings $make(CopyWithData data) => ProjectSettings(
    schoolYear: data.get(#schoolYear, or: $value.schoolYear),
    includeSaturday: data.get(#includeSaturday, or: $value.includeSaturday),
    slotsPerDay: data.get(#slotsPerDay, or: $value.slotsPerDay),
    id: data.get(#id, or: $value.id),
    rev: data.get(#rev, or: $value.rev),
    attachments: data.get(#attachments, or: $value.attachments),
    revisions: data.get(#revisions, or: $value.revisions),
    revsInfo: data.get(#revsInfo, or: $value.revsInfo),
    deleted: data.get(#deleted, or: $value.deleted),
    unmappedProps: data.get(#unmappedProps, or: $value.unmappedProps),
  );

  @override
  ProjectSettingsCopyWith<$R2, ProjectSettings, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  ) => _ProjectSettingsCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

