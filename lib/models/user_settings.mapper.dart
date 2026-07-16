// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
// ignore_for_file: type=lint
// ignore_for_file: invalid_use_of_protected_member
// ignore_for_file: unused_element, unnecessary_cast, override_on_non_overriding_member
// ignore_for_file: strict_raw_type, inference_failure_on_untyped_parameter

part of 'user_settings.dart';

class UserSettingsMapper extends SubClassMapperBase<UserSettings> {
  UserSettingsMapper._();

  static UserSettingsMapper? _instance;
  static UserSettingsMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = UserSettingsMapper._());
      CouchDocumentBaseMapper.ensureInitialized().addSubMapper(_instance!);
      AnchorRefMapper.ensureInitialized();
      AttachmentInfoMapper.ensureInitialized();
      RevisionsMapper.ensureInitialized();
      RevsInfoMapper.ensureInitialized();
    }
    return _instance!;
  }

  @override
  final String id = 'UserSettings';

  static String _$username(UserSettings v) => v.username;
  static const Field<UserSettings, String> _f$username = Field(
    'username',
    _$username,
  );
  static List<String> _$klassenOrder(UserSettings v) => v.klassenOrder;
  static const Field<UserSettings, List<String>> _f$klassenOrder = Field(
    'klassenOrder',
    _$klassenOrder,
    opt: true,
    def: const [],
  );
  static List<String> _$lehrerOrder(UserSettings v) => v.lehrerOrder;
  static const Field<UserSettings, List<String>> _f$lehrerOrder = Field(
    'lehrerOrder',
    _$lehrerOrder,
    opt: true,
    def: const [],
  );
  static List<String> _$raumOrder(UserSettings v) => v.raumOrder;
  static const Field<UserSettings, List<String>> _f$raumOrder = Field(
    'raumOrder',
    _$raumOrder,
    opt: true,
    def: const [],
  );
  static List<AnchorRef> _$hybridLayout(UserSettings v) => v.hybridLayout;
  static const Field<UserSettings, List<AnchorRef>> _f$hybridLayout = Field(
    'hybridLayout',
    _$hybridLayout,
    opt: true,
    def: const [],
  );
  static String? _$activePresetId(UserSettings v) => v.activePresetId;
  static const Field<UserSettings, String> _f$activePresetId = Field(
    'activePresetId',
    _$activePresetId,
    opt: true,
  );
  static bool _$autosave(UserSettings v) => v.autosave;
  static const Field<UserSettings, bool> _f$autosave = Field(
    'autosave',
    _$autosave,
    opt: true,
    def: true,
  );
  static List<String> _$selectedKlasseIds(UserSettings v) =>
      v.selectedKlasseIds;
  static const Field<UserSettings, List<String>> _f$selectedKlasseIds = Field(
    'selectedKlasseIds',
    _$selectedKlasseIds,
    opt: true,
    def: const [],
  );
  static String _$nlConstraints(UserSettings v) => v.nlConstraints;
  static const Field<UserSettings, String> _f$nlConstraints = Field(
    'nlConstraints',
    _$nlConstraints,
    opt: true,
    def: '',
  );
  static bool _$matrixWeightCells(UserSettings v) => v.matrixWeightCells;
  static const Field<UserSettings, bool> _f$matrixWeightCells = Field(
    'matrixWeightCells',
    _$matrixWeightCells,
    opt: true,
    def: false,
  );
  static bool _$matrixWeightSums(UserSettings v) => v.matrixWeightSums;
  static const Field<UserSettings, bool> _f$matrixWeightSums = Field(
    'matrixWeightSums',
    _$matrixWeightSums,
    opt: true,
    def: true,
  );
  static bool _$matrixIstCells(UserSettings v) => v.matrixIstCells;
  static const Field<UserSettings, bool> _f$matrixIstCells = Field(
    'matrixIstCells',
    _$matrixIstCells,
    opt: true,
    def: true,
  );
  static bool _$matrixIstSums(UserSettings v) => v.matrixIstSums;
  static const Field<UserSettings, bool> _f$matrixIstSums = Field(
    'matrixIstSums',
    _$matrixIstSums,
    opt: true,
    def: true,
  );
  static String? _$id(UserSettings v) => v.id;
  static const Field<UserSettings, String> _f$id = Field(
    'id',
    _$id,
    key: r'_id',
    opt: true,
  );
  static String? _$rev(UserSettings v) => v.rev;
  static const Field<UserSettings, String> _f$rev = Field(
    'rev',
    _$rev,
    key: r'_rev',
    opt: true,
  );
  static Map<String, AttachmentInfo>? _$attachments(UserSettings v) =>
      v.attachments;
  static const Field<UserSettings, Map<String, AttachmentInfo>> _f$attachments =
      Field('attachments', _$attachments, key: r'_attachments', opt: true);
  static Revisions? _$revisions(UserSettings v) => v.revisions;
  static const Field<UserSettings, Revisions> _f$revisions = Field(
    'revisions',
    _$revisions,
    key: r'_revisions',
    opt: true,
  );
  static List<RevsInfo>? _$revsInfo(UserSettings v) => v.revsInfo;
  static const Field<UserSettings, List<RevsInfo>> _f$revsInfo = Field(
    'revsInfo',
    _$revsInfo,
    key: r'_revs_info',
    opt: true,
  );
  static bool _$deleted(UserSettings v) => v.deleted;
  static const Field<UserSettings, bool> _f$deleted = Field(
    'deleted',
    _$deleted,
    key: r'_deleted',
    opt: true,
    def: false,
  );
  static Map<String, dynamic> _$unmappedProps(UserSettings v) =>
      v.unmappedProps;
  static const Field<UserSettings, Map<String, dynamic>> _f$unmappedProps =
      Field('unmappedProps', _$unmappedProps, opt: true, def: const {});

  @override
  final MappableFields<UserSettings> fields = const {
    #username: _f$username,
    #klassenOrder: _f$klassenOrder,
    #lehrerOrder: _f$lehrerOrder,
    #raumOrder: _f$raumOrder,
    #hybridLayout: _f$hybridLayout,
    #activePresetId: _f$activePresetId,
    #autosave: _f$autosave,
    #selectedKlasseIds: _f$selectedKlasseIds,
    #nlConstraints: _f$nlConstraints,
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
  final dynamic discriminatorValue = 'userSettings';
  @override
  late final ClassMapperBase superMapper =
      CouchDocumentBaseMapper.ensureInitialized();

  @override
  final MappingHook superHook = const ChainedHook([
    CouchDocumentBaseRawHook(),
    UnmappedPropertiesHook('unmappedProps'),
  ]);

  static UserSettings _instantiate(DecodingData data) {
    return UserSettings(
      username: data.dec(_f$username),
      klassenOrder: data.dec(_f$klassenOrder),
      lehrerOrder: data.dec(_f$lehrerOrder),
      raumOrder: data.dec(_f$raumOrder),
      hybridLayout: data.dec(_f$hybridLayout),
      activePresetId: data.dec(_f$activePresetId),
      autosave: data.dec(_f$autosave),
      selectedKlasseIds: data.dec(_f$selectedKlasseIds),
      nlConstraints: data.dec(_f$nlConstraints),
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

  static UserSettings fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<UserSettings>(map);
  }

  static UserSettings fromJson(String json) {
    return ensureInitialized().decodeJson<UserSettings>(json);
  }
}

mixin UserSettingsMappable {
  String toJson() {
    return UserSettingsMapper.ensureInitialized().encodeJson<UserSettings>(
      this as UserSettings,
    );
  }

  Map<String, dynamic> toMap() {
    return UserSettingsMapper.ensureInitialized().encodeMap<UserSettings>(
      this as UserSettings,
    );
  }

  UserSettingsCopyWith<UserSettings, UserSettings, UserSettings> get copyWith =>
      _UserSettingsCopyWithImpl<UserSettings, UserSettings>(
        this as UserSettings,
        $identity,
        $identity,
      );
  @override
  String toString() {
    return UserSettingsMapper.ensureInitialized().stringifyValue(
      this as UserSettings,
    );
  }

  @override
  bool operator ==(Object other) {
    return UserSettingsMapper.ensureInitialized().equalsValue(
      this as UserSettings,
      other,
    );
  }

  @override
  int get hashCode {
    return UserSettingsMapper.ensureInitialized().hashValue(
      this as UserSettings,
    );
  }
}

extension UserSettingsValueCopy<$R, $Out>
    on ObjectCopyWith<$R, UserSettings, $Out> {
  UserSettingsCopyWith<$R, UserSettings, $Out> get $asUserSettings =>
      $base.as((v, t, t2) => _UserSettingsCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class UserSettingsCopyWith<$R, $In extends UserSettings, $Out>
    implements CouchDocumentBaseCopyWith<$R, $In, $Out> {
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>> get klassenOrder;
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>> get lehrerOrder;
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>> get raumOrder;
  ListCopyWith<$R, AnchorRef, AnchorRefCopyWith<$R, AnchorRef, AnchorRef>>
  get hybridLayout;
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
    List<String>? klassenOrder,
    List<String>? lehrerOrder,
    List<String>? raumOrder,
    List<AnchorRef>? hybridLayout,
    String? activePresetId,
    bool? autosave,
    List<String>? selectedKlasseIds,
    String? nlConstraints,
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
  UserSettingsCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(Then<$Out2, $R2> t);
}

class _UserSettingsCopyWithImpl<$R, $Out>
    extends ClassCopyWithBase<$R, UserSettings, $Out>
    implements UserSettingsCopyWith<$R, UserSettings, $Out> {
  _UserSettingsCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<UserSettings> $mapper =
      UserSettingsMapper.ensureInitialized();
  @override
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>>
  get klassenOrder => ListCopyWith(
    $value.klassenOrder,
    (v, t) => ObjectCopyWith(v, $identity, t),
    (v) => call(klassenOrder: v),
  );
  @override
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>>
  get lehrerOrder => ListCopyWith(
    $value.lehrerOrder,
    (v, t) => ObjectCopyWith(v, $identity, t),
    (v) => call(lehrerOrder: v),
  );
  @override
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>> get raumOrder =>
      ListCopyWith(
        $value.raumOrder,
        (v, t) => ObjectCopyWith(v, $identity, t),
        (v) => call(raumOrder: v),
      );
  @override
  ListCopyWith<$R, AnchorRef, AnchorRefCopyWith<$R, AnchorRef, AnchorRef>>
  get hybridLayout => ListCopyWith(
    $value.hybridLayout,
    (v, t) => v.copyWith.$chain(t),
    (v) => call(hybridLayout: v),
  );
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
    List<String>? klassenOrder,
    List<String>? lehrerOrder,
    List<String>? raumOrder,
    List<AnchorRef>? hybridLayout,
    Object? activePresetId = $none,
    bool? autosave,
    List<String>? selectedKlasseIds,
    String? nlConstraints,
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
      if (klassenOrder != null) #klassenOrder: klassenOrder,
      if (lehrerOrder != null) #lehrerOrder: lehrerOrder,
      if (raumOrder != null) #raumOrder: raumOrder,
      if (hybridLayout != null) #hybridLayout: hybridLayout,
      if (activePresetId != $none) #activePresetId: activePresetId,
      if (autosave != null) #autosave: autosave,
      if (selectedKlasseIds != null) #selectedKlasseIds: selectedKlasseIds,
      if (nlConstraints != null) #nlConstraints: nlConstraints,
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
  UserSettings $make(CopyWithData data) => UserSettings(
    username: data.get(#username, or: $value.username),
    klassenOrder: data.get(#klassenOrder, or: $value.klassenOrder),
    lehrerOrder: data.get(#lehrerOrder, or: $value.lehrerOrder),
    raumOrder: data.get(#raumOrder, or: $value.raumOrder),
    hybridLayout: data.get(#hybridLayout, or: $value.hybridLayout),
    activePresetId: data.get(#activePresetId, or: $value.activePresetId),
    autosave: data.get(#autosave, or: $value.autosave),
    selectedKlasseIds: data.get(
      #selectedKlasseIds,
      or: $value.selectedKlasseIds,
    ),
    nlConstraints: data.get(#nlConstraints, or: $value.nlConstraints),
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
  UserSettingsCopyWith<$R2, UserSettings, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  ) => _UserSettingsCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

