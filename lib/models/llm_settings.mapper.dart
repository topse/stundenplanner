// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
// ignore_for_file: type=lint
// ignore_for_file: invalid_use_of_protected_member
// ignore_for_file: unused_element, unnecessary_cast, override_on_non_overriding_member
// ignore_for_file: strict_raw_type, inference_failure_on_untyped_parameter

part of 'llm_settings.dart';

class LlmSettingsMapper extends SubClassMapperBase<LlmSettings> {
  LlmSettingsMapper._();

  static LlmSettingsMapper? _instance;
  static LlmSettingsMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = LlmSettingsMapper._());
      CouchDocumentBaseMapper.ensureInitialized().addSubMapper(_instance!);
      AttachmentInfoMapper.ensureInitialized();
      RevisionsMapper.ensureInitialized();
      RevsInfoMapper.ensureInitialized();
    }
    return _instance!;
  }

  @override
  final String id = 'LlmSettings';

  static String _$providerKind(LlmSettings v) => v.providerKind;
  static const Field<LlmSettings, String> _f$providerKind = Field(
    'providerKind',
    _$providerKind,
    opt: true,
    def: 'claude',
  );
  static String _$model(LlmSettings v) => v.model;
  static const Field<LlmSettings, String> _f$model = Field(
    'model',
    _$model,
    opt: true,
    def: '',
  );
  static String? _$baseUrl(LlmSettings v) => v.baseUrl;
  static const Field<LlmSettings, String> _f$baseUrl = Field(
    'baseUrl',
    _$baseUrl,
    opt: true,
  );
  static String _$keyScope(LlmSettings v) => v.keyScope;
  static const Field<LlmSettings, String> _f$keyScope = Field(
    'keyScope',
    _$keyScope,
    opt: true,
    def: 'none',
  );
  static String? _$globalApiKey(LlmSettings v) => v.globalApiKey;
  static const Field<LlmSettings, String> _f$globalApiKey = Field(
    'globalApiKey',
    _$globalApiKey,
    opt: true,
  );
  static String? _$id(LlmSettings v) => v.id;
  static const Field<LlmSettings, String> _f$id = Field(
    'id',
    _$id,
    key: r'_id',
    opt: true,
    def: LlmSettings.singletonId,
  );
  static String? _$rev(LlmSettings v) => v.rev;
  static const Field<LlmSettings, String> _f$rev = Field(
    'rev',
    _$rev,
    key: r'_rev',
    opt: true,
  );
  static Map<String, AttachmentInfo>? _$attachments(LlmSettings v) =>
      v.attachments;
  static const Field<LlmSettings, Map<String, AttachmentInfo>> _f$attachments =
      Field('attachments', _$attachments, key: r'_attachments', opt: true);
  static Revisions? _$revisions(LlmSettings v) => v.revisions;
  static const Field<LlmSettings, Revisions> _f$revisions = Field(
    'revisions',
    _$revisions,
    key: r'_revisions',
    opt: true,
  );
  static List<RevsInfo>? _$revsInfo(LlmSettings v) => v.revsInfo;
  static const Field<LlmSettings, List<RevsInfo>> _f$revsInfo = Field(
    'revsInfo',
    _$revsInfo,
    key: r'_revs_info',
    opt: true,
  );
  static bool _$deleted(LlmSettings v) => v.deleted;
  static const Field<LlmSettings, bool> _f$deleted = Field(
    'deleted',
    _$deleted,
    key: r'_deleted',
    opt: true,
    def: false,
  );
  static Map<String, dynamic> _$unmappedProps(LlmSettings v) => v.unmappedProps;
  static const Field<LlmSettings, Map<String, dynamic>> _f$unmappedProps =
      Field('unmappedProps', _$unmappedProps, opt: true, def: const {});

  @override
  final MappableFields<LlmSettings> fields = const {
    #providerKind: _f$providerKind,
    #model: _f$model,
    #baseUrl: _f$baseUrl,
    #keyScope: _f$keyScope,
    #globalApiKey: _f$globalApiKey,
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
  final dynamic discriminatorValue = 'llmSettings';
  @override
  late final ClassMapperBase superMapper =
      CouchDocumentBaseMapper.ensureInitialized();

  @override
  final MappingHook superHook = const ChainedHook([
    CouchDocumentBaseRawHook(),
    UnmappedPropertiesHook('unmappedProps'),
  ]);

  static LlmSettings _instantiate(DecodingData data) {
    return LlmSettings(
      providerKind: data.dec(_f$providerKind),
      model: data.dec(_f$model),
      baseUrl: data.dec(_f$baseUrl),
      keyScope: data.dec(_f$keyScope),
      globalApiKey: data.dec(_f$globalApiKey),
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

  static LlmSettings fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<LlmSettings>(map);
  }

  static LlmSettings fromJson(String json) {
    return ensureInitialized().decodeJson<LlmSettings>(json);
  }
}

mixin LlmSettingsMappable {
  String toJson() {
    return LlmSettingsMapper.ensureInitialized().encodeJson<LlmSettings>(
      this as LlmSettings,
    );
  }

  Map<String, dynamic> toMap() {
    return LlmSettingsMapper.ensureInitialized().encodeMap<LlmSettings>(
      this as LlmSettings,
    );
  }

  LlmSettingsCopyWith<LlmSettings, LlmSettings, LlmSettings> get copyWith =>
      _LlmSettingsCopyWithImpl<LlmSettings, LlmSettings>(
        this as LlmSettings,
        $identity,
        $identity,
      );
  @override
  String toString() {
    return LlmSettingsMapper.ensureInitialized().stringifyValue(
      this as LlmSettings,
    );
  }

  @override
  bool operator ==(Object other) {
    return LlmSettingsMapper.ensureInitialized().equalsValue(
      this as LlmSettings,
      other,
    );
  }

  @override
  int get hashCode {
    return LlmSettingsMapper.ensureInitialized().hashValue(this as LlmSettings);
  }
}

extension LlmSettingsValueCopy<$R, $Out>
    on ObjectCopyWith<$R, LlmSettings, $Out> {
  LlmSettingsCopyWith<$R, LlmSettings, $Out> get $asLlmSettings =>
      $base.as((v, t, t2) => _LlmSettingsCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class LlmSettingsCopyWith<$R, $In extends LlmSettings, $Out>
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
    String? providerKind,
    String? model,
    String? baseUrl,
    String? keyScope,
    String? globalApiKey,
    String? id,
    String? rev,
    Map<String, AttachmentInfo>? attachments,
    Revisions? revisions,
    List<RevsInfo>? revsInfo,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  });
  LlmSettingsCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(Then<$Out2, $R2> t);
}

class _LlmSettingsCopyWithImpl<$R, $Out>
    extends ClassCopyWithBase<$R, LlmSettings, $Out>
    implements LlmSettingsCopyWith<$R, LlmSettings, $Out> {
  _LlmSettingsCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<LlmSettings> $mapper =
      LlmSettingsMapper.ensureInitialized();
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
    String? providerKind,
    String? model,
    Object? baseUrl = $none,
    String? keyScope,
    Object? globalApiKey = $none,
    Object? id = $none,
    Object? rev = $none,
    Object? attachments = $none,
    Object? revisions = $none,
    Object? revsInfo = $none,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  }) => $apply(
    FieldCopyWithData({
      if (providerKind != null) #providerKind: providerKind,
      if (model != null) #model: model,
      if (baseUrl != $none) #baseUrl: baseUrl,
      if (keyScope != null) #keyScope: keyScope,
      if (globalApiKey != $none) #globalApiKey: globalApiKey,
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
  LlmSettings $make(CopyWithData data) => LlmSettings(
    providerKind: data.get(#providerKind, or: $value.providerKind),
    model: data.get(#model, or: $value.model),
    baseUrl: data.get(#baseUrl, or: $value.baseUrl),
    keyScope: data.get(#keyScope, or: $value.keyScope),
    globalApiKey: data.get(#globalApiKey, or: $value.globalApiKey),
    id: data.get(#id, or: $value.id),
    rev: data.get(#rev, or: $value.rev),
    attachments: data.get(#attachments, or: $value.attachments),
    revisions: data.get(#revisions, or: $value.revisions),
    revsInfo: data.get(#revsInfo, or: $value.revsInfo),
    deleted: data.get(#deleted, or: $value.deleted),
    unmappedProps: data.get(#unmappedProps, or: $value.unmappedProps),
  );

  @override
  LlmSettingsCopyWith<$R2, LlmSettings, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  ) => _LlmSettingsCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

