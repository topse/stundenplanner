// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
// ignore_for_file: type=lint
// ignore_for_file: invalid_use_of_protected_member
// ignore_for_file: unused_element, unnecessary_cast, override_on_non_overriding_member
// ignore_for_file: strict_raw_type, inference_failure_on_untyped_parameter

part of 'user_plan_settings.dart';

class UserPlanSettingsMapper extends SubClassMapperBase<UserPlanSettings> {
  UserPlanSettingsMapper._();

  static UserPlanSettingsMapper? _instance;
  static UserPlanSettingsMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = UserPlanSettingsMapper._());
      CouchDocumentBaseMapper.ensureInitialized().addSubMapper(_instance!);
      AttachmentInfoMapper.ensureInitialized();
      RevisionsMapper.ensureInitialized();
      RevsInfoMapper.ensureInitialized();
    }
    return _instance!;
  }

  @override
  final String id = 'UserPlanSettings';

  static String _$username(UserPlanSettings v) => v.username;
  static const Field<UserPlanSettings, String> _f$username = Field(
    'username',
    _$username,
  );
  static List<String> _$selectedKlasseIds(UserPlanSettings v) =>
      v.selectedKlasseIds;
  static const Field<UserPlanSettings, List<String>> _f$selectedKlasseIds =
      Field('selectedKlasseIds', _$selectedKlasseIds, opt: true, def: const []);
  static String _$nlConstraints(UserPlanSettings v) => v.nlConstraints;
  static const Field<UserPlanSettings, String> _f$nlConstraints = Field(
    'nlConstraints',
    _$nlConstraints,
    opt: true,
    def: '',
  );
  static String? _$activePresetId(UserPlanSettings v) => v.activePresetId;
  static const Field<UserPlanSettings, String> _f$activePresetId = Field(
    'activePresetId',
    _$activePresetId,
    opt: true,
  );
  static bool _$autosave(UserPlanSettings v) => v.autosave;
  static const Field<UserPlanSettings, bool> _f$autosave = Field(
    'autosave',
    _$autosave,
    opt: true,
    def: true,
  );
  static bool _$matrixWeightCells(UserPlanSettings v) => v.matrixWeightCells;
  static const Field<UserPlanSettings, bool> _f$matrixWeightCells = Field(
    'matrixWeightCells',
    _$matrixWeightCells,
    opt: true,
    def: false,
  );
  static bool _$matrixWeightSums(UserPlanSettings v) => v.matrixWeightSums;
  static const Field<UserPlanSettings, bool> _f$matrixWeightSums = Field(
    'matrixWeightSums',
    _$matrixWeightSums,
    opt: true,
    def: true,
  );
  static bool _$matrixIstCells(UserPlanSettings v) => v.matrixIstCells;
  static const Field<UserPlanSettings, bool> _f$matrixIstCells = Field(
    'matrixIstCells',
    _$matrixIstCells,
    opt: true,
    def: true,
  );
  static bool _$matrixIstSums(UserPlanSettings v) => v.matrixIstSums;
  static const Field<UserPlanSettings, bool> _f$matrixIstSums = Field(
    'matrixIstSums',
    _$matrixIstSums,
    opt: true,
    def: true,
  );
  static String? _$id(UserPlanSettings v) => v.id;
  static const Field<UserPlanSettings, String> _f$id = Field(
    'id',
    _$id,
    key: r'_id',
    opt: true,
  );
  static String? _$rev(UserPlanSettings v) => v.rev;
  static const Field<UserPlanSettings, String> _f$rev = Field(
    'rev',
    _$rev,
    key: r'_rev',
    opt: true,
  );
  static Map<String, AttachmentInfo>? _$attachments(UserPlanSettings v) =>
      v.attachments;
  static const Field<UserPlanSettings, Map<String, AttachmentInfo>>
  _f$attachments = Field(
    'attachments',
    _$attachments,
    key: r'_attachments',
    opt: true,
  );
  static Revisions? _$revisions(UserPlanSettings v) => v.revisions;
  static const Field<UserPlanSettings, Revisions> _f$revisions = Field(
    'revisions',
    _$revisions,
    key: r'_revisions',
    opt: true,
  );
  static List<RevsInfo>? _$revsInfo(UserPlanSettings v) => v.revsInfo;
  static const Field<UserPlanSettings, List<RevsInfo>> _f$revsInfo = Field(
    'revsInfo',
    _$revsInfo,
    key: r'_revs_info',
    opt: true,
  );
  static bool _$deleted(UserPlanSettings v) => v.deleted;
  static const Field<UserPlanSettings, bool> _f$deleted = Field(
    'deleted',
    _$deleted,
    key: r'_deleted',
    opt: true,
    def: false,
  );
  static Map<String, dynamic> _$unmappedProps(UserPlanSettings v) =>
      v.unmappedProps;
  static const Field<UserPlanSettings, Map<String, dynamic>> _f$unmappedProps =
      Field('unmappedProps', _$unmappedProps, opt: true, def: const {});

  @override
  final MappableFields<UserPlanSettings> fields = const {
    #username: _f$username,
    #selectedKlasseIds: _f$selectedKlasseIds,
    #nlConstraints: _f$nlConstraints,
    #activePresetId: _f$activePresetId,
    #autosave: _f$autosave,
    #matrixWeightCells: _f$matrixWeightCells,
    #matrixWeightSums: _f$matrixWeightSums,
    #matrixIstCells: _f$matrixIstCells,
    #matrixIstSums: _f$matrixIstSums,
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
  final dynamic discriminatorValue = 'userPlanSettings';
  @override
  late final ClassMapperBase superMapper =
      CouchDocumentBaseMapper.ensureInitialized();

  @override
  final MappingHook superHook = const ChainedHook([
    CouchDocumentBaseRawHook(),
    UnmappedPropertiesHook('unmappedProps'),
  ]);

  static UserPlanSettings _instantiate(DecodingData data) {
    return UserPlanSettings(
      username: data.dec(_f$username),
      selectedKlasseIds: data.dec(_f$selectedKlasseIds),
      nlConstraints: data.dec(_f$nlConstraints),
      activePresetId: data.dec(_f$activePresetId),
      autosave: data.dec(_f$autosave),
      matrixWeightCells: data.dec(_f$matrixWeightCells),
      matrixWeightSums: data.dec(_f$matrixWeightSums),
      matrixIstCells: data.dec(_f$matrixIstCells),
      matrixIstSums: data.dec(_f$matrixIstSums),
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

  static UserPlanSettings fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<UserPlanSettings>(map);
  }

  static UserPlanSettings fromJson(String json) {
    return ensureInitialized().decodeJson<UserPlanSettings>(json);
  }
}

mixin UserPlanSettingsMappable {
  String toJson() {
    return UserPlanSettingsMapper.ensureInitialized()
        .encodeJson<UserPlanSettings>(this as UserPlanSettings);
  }

  Map<String, dynamic> toMap() {
    return UserPlanSettingsMapper.ensureInitialized()
        .encodeMap<UserPlanSettings>(this as UserPlanSettings);
  }

  UserPlanSettingsCopyWith<UserPlanSettings, UserPlanSettings, UserPlanSettings>
  get copyWith =>
      _UserPlanSettingsCopyWithImpl<UserPlanSettings, UserPlanSettings>(
        this as UserPlanSettings,
        $identity,
        $identity,
      );
  @override
  String toString() {
    return UserPlanSettingsMapper.ensureInitialized().stringifyValue(
      this as UserPlanSettings,
    );
  }

  @override
  bool operator ==(Object other) {
    return UserPlanSettingsMapper.ensureInitialized().equalsValue(
      this as UserPlanSettings,
      other,
    );
  }

  @override
  int get hashCode {
    return UserPlanSettingsMapper.ensureInitialized().hashValue(
      this as UserPlanSettings,
    );
  }
}

extension UserPlanSettingsValueCopy<$R, $Out>
    on ObjectCopyWith<$R, UserPlanSettings, $Out> {
  UserPlanSettingsCopyWith<$R, UserPlanSettings, $Out>
  get $asUserPlanSettings =>
      $base.as((v, t, t2) => _UserPlanSettingsCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class UserPlanSettingsCopyWith<$R, $In extends UserPlanSettings, $Out>
    implements CouchDocumentBaseCopyWith<$R, $In, $Out> {
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>>
  get selectedKlasseIds;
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
    String? username,
    List<String>? selectedKlasseIds,
    String? nlConstraints,
    String? activePresetId,
    bool? autosave,
    bool? matrixWeightCells,
    bool? matrixWeightSums,
    bool? matrixIstCells,
    bool? matrixIstSums,
    String? id,
    String? rev,
    Map<String, AttachmentInfo>? attachments,
    Revisions? revisions,
    List<RevsInfo>? revsInfo,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  });
  UserPlanSettingsCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  );
}

class _UserPlanSettingsCopyWithImpl<$R, $Out>
    extends ClassCopyWithBase<$R, UserPlanSettings, $Out>
    implements UserPlanSettingsCopyWith<$R, UserPlanSettings, $Out> {
  _UserPlanSettingsCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<UserPlanSettings> $mapper =
      UserPlanSettingsMapper.ensureInitialized();
  @override
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>>
  get selectedKlasseIds => ListCopyWith(
    $value.selectedKlasseIds,
    (v, t) => ObjectCopyWith(v, $identity, t),
    (v) => call(selectedKlasseIds: v),
  );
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
    String? username,
    List<String>? selectedKlasseIds,
    String? nlConstraints,
    Object? activePresetId = $none,
    bool? autosave,
    bool? matrixWeightCells,
    bool? matrixWeightSums,
    bool? matrixIstCells,
    bool? matrixIstSums,
    Object? id = $none,
    Object? rev = $none,
    Object? attachments = $none,
    Object? revisions = $none,
    Object? revsInfo = $none,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  }) => $apply(
    FieldCopyWithData({
      if (username != null) #username: username,
      if (selectedKlasseIds != null) #selectedKlasseIds: selectedKlasseIds,
      if (nlConstraints != null) #nlConstraints: nlConstraints,
      if (activePresetId != $none) #activePresetId: activePresetId,
      if (autosave != null) #autosave: autosave,
      if (matrixWeightCells != null) #matrixWeightCells: matrixWeightCells,
      if (matrixWeightSums != null) #matrixWeightSums: matrixWeightSums,
      if (matrixIstCells != null) #matrixIstCells: matrixIstCells,
      if (matrixIstSums != null) #matrixIstSums: matrixIstSums,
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
  UserPlanSettings $make(CopyWithData data) => UserPlanSettings(
    username: data.get(#username, or: $value.username),
    selectedKlasseIds: data.get(
      #selectedKlasseIds,
      or: $value.selectedKlasseIds,
    ),
    nlConstraints: data.get(#nlConstraints, or: $value.nlConstraints),
    activePresetId: data.get(#activePresetId, or: $value.activePresetId),
    autosave: data.get(#autosave, or: $value.autosave),
    matrixWeightCells: data.get(
      #matrixWeightCells,
      or: $value.matrixWeightCells,
    ),
    matrixWeightSums: data.get(#matrixWeightSums, or: $value.matrixWeightSums),
    matrixIstCells: data.get(#matrixIstCells, or: $value.matrixIstCells),
    matrixIstSums: data.get(#matrixIstSums, or: $value.matrixIstSums),
    id: data.get(#id, or: $value.id),
    rev: data.get(#rev, or: $value.rev),
    attachments: data.get(#attachments, or: $value.attachments),
    revisions: data.get(#revisions, or: $value.revisions),
    revsInfo: data.get(#revsInfo, or: $value.revsInfo),
    deleted: data.get(#deleted, or: $value.deleted),
    unmappedProps: data.get(#unmappedProps, or: $value.unmappedProps),
  );

  @override
  UserPlanSettingsCopyWith<$R2, UserPlanSettings, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  ) => _UserPlanSettingsCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

