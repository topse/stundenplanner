// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
// ignore_for_file: type=lint
// ignore_for_file: invalid_use_of_protected_member
// ignore_for_file: unused_element, unnecessary_cast, override_on_non_overriding_member
// ignore_for_file: strict_raw_type, inference_failure_on_untyped_parameter

part of 'user_wall_layout.dart';

class AnchorRefMapper extends ClassMapperBase<AnchorRef> {
  AnchorRefMapper._();

  static AnchorRefMapper? _instance;
  static AnchorRefMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = AnchorRefMapper._());
    }
    return _instance!;
  }

  @override
  final String id = 'AnchorRef';

  static String _$kind(AnchorRef v) => v.kind;
  static const Field<AnchorRef, String> _f$kind = Field('kind', _$kind);
  static String _$id(AnchorRef v) => v.id;
  static const Field<AnchorRef, String> _f$id = Field('id', _$id);

  @override
  final MappableFields<AnchorRef> fields = const {#kind: _f$kind, #id: _f$id};

  static AnchorRef _instantiate(DecodingData data) {
    return AnchorRef(kind: data.dec(_f$kind), id: data.dec(_f$id));
  }

  @override
  final Function instantiate = _instantiate;

  static AnchorRef fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<AnchorRef>(map);
  }

  static AnchorRef fromJson(String json) {
    return ensureInitialized().decodeJson<AnchorRef>(json);
  }
}

mixin AnchorRefMappable {
  String toJson() {
    return AnchorRefMapper.ensureInitialized().encodeJson<AnchorRef>(
      this as AnchorRef,
    );
  }

  Map<String, dynamic> toMap() {
    return AnchorRefMapper.ensureInitialized().encodeMap<AnchorRef>(
      this as AnchorRef,
    );
  }

  AnchorRefCopyWith<AnchorRef, AnchorRef, AnchorRef> get copyWith =>
      _AnchorRefCopyWithImpl<AnchorRef, AnchorRef>(
        this as AnchorRef,
        $identity,
        $identity,
      );
  @override
  String toString() {
    return AnchorRefMapper.ensureInitialized().stringifyValue(
      this as AnchorRef,
    );
  }

  @override
  bool operator ==(Object other) {
    return AnchorRefMapper.ensureInitialized().equalsValue(
      this as AnchorRef,
      other,
    );
  }

  @override
  int get hashCode {
    return AnchorRefMapper.ensureInitialized().hashValue(this as AnchorRef);
  }
}

extension AnchorRefValueCopy<$R, $Out> on ObjectCopyWith<$R, AnchorRef, $Out> {
  AnchorRefCopyWith<$R, AnchorRef, $Out> get $asAnchorRef =>
      $base.as((v, t, t2) => _AnchorRefCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class AnchorRefCopyWith<$R, $In extends AnchorRef, $Out>
    implements ClassCopyWith<$R, $In, $Out> {
  $R call({String? kind, String? id});
  AnchorRefCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(Then<$Out2, $R2> t);
}

class _AnchorRefCopyWithImpl<$R, $Out>
    extends ClassCopyWithBase<$R, AnchorRef, $Out>
    implements AnchorRefCopyWith<$R, AnchorRef, $Out> {
  _AnchorRefCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<AnchorRef> $mapper =
      AnchorRefMapper.ensureInitialized();
  @override
  $R call({String? kind, String? id}) => $apply(
    FieldCopyWithData({if (kind != null) #kind: kind, if (id != null) #id: id}),
  );
  @override
  AnchorRef $make(CopyWithData data) => AnchorRef(
    kind: data.get(#kind, or: $value.kind),
    id: data.get(#id, or: $value.id),
  );

  @override
  AnchorRefCopyWith<$R2, AnchorRef, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  ) => _AnchorRefCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

class UserWallLayoutMapper extends SubClassMapperBase<UserWallLayout> {
  UserWallLayoutMapper._();

  static UserWallLayoutMapper? _instance;
  static UserWallLayoutMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = UserWallLayoutMapper._());
      CouchDocumentBaseMapper.ensureInitialized().addSubMapper(_instance!);
      AnchorRefMapper.ensureInitialized();
      AttachmentInfoMapper.ensureInitialized();
      RevisionsMapper.ensureInitialized();
      RevsInfoMapper.ensureInitialized();
    }
    return _instance!;
  }

  @override
  final String id = 'UserWallLayout';

  static String _$username(UserWallLayout v) => v.username;
  static const Field<UserWallLayout, String> _f$username = Field(
    'username',
    _$username,
  );
  static List<String> _$klassenOrder(UserWallLayout v) => v.klassenOrder;
  static const Field<UserWallLayout, List<String>> _f$klassenOrder = Field(
    'klassenOrder',
    _$klassenOrder,
    opt: true,
    def: const [],
  );
  static List<String> _$lehrerOrder(UserWallLayout v) => v.lehrerOrder;
  static const Field<UserWallLayout, List<String>> _f$lehrerOrder = Field(
    'lehrerOrder',
    _$lehrerOrder,
    opt: true,
    def: const [],
  );
  static List<String> _$raumOrder(UserWallLayout v) => v.raumOrder;
  static const Field<UserWallLayout, List<String>> _f$raumOrder = Field(
    'raumOrder',
    _$raumOrder,
    opt: true,
    def: const [],
  );
  static List<AnchorRef> _$hybridLayout(UserWallLayout v) => v.hybridLayout;
  static const Field<UserWallLayout, List<AnchorRef>> _f$hybridLayout = Field(
    'hybridLayout',
    _$hybridLayout,
    opt: true,
    def: const [],
  );
  static String? _$id(UserWallLayout v) => v.id;
  static const Field<UserWallLayout, String> _f$id = Field(
    'id',
    _$id,
    key: r'_id',
    opt: true,
  );
  static String? _$rev(UserWallLayout v) => v.rev;
  static const Field<UserWallLayout, String> _f$rev = Field(
    'rev',
    _$rev,
    key: r'_rev',
    opt: true,
  );
  static Map<String, AttachmentInfo>? _$attachments(UserWallLayout v) =>
      v.attachments;
  static const Field<UserWallLayout, Map<String, AttachmentInfo>>
  _f$attachments = Field(
    'attachments',
    _$attachments,
    key: r'_attachments',
    opt: true,
  );
  static Revisions? _$revisions(UserWallLayout v) => v.revisions;
  static const Field<UserWallLayout, Revisions> _f$revisions = Field(
    'revisions',
    _$revisions,
    key: r'_revisions',
    opt: true,
  );
  static List<RevsInfo>? _$revsInfo(UserWallLayout v) => v.revsInfo;
  static const Field<UserWallLayout, List<RevsInfo>> _f$revsInfo = Field(
    'revsInfo',
    _$revsInfo,
    key: r'_revs_info',
    opt: true,
  );
  static bool _$deleted(UserWallLayout v) => v.deleted;
  static const Field<UserWallLayout, bool> _f$deleted = Field(
    'deleted',
    _$deleted,
    key: r'_deleted',
    opt: true,
    def: false,
  );
  static Map<String, dynamic> _$unmappedProps(UserWallLayout v) =>
      v.unmappedProps;
  static const Field<UserWallLayout, Map<String, dynamic>> _f$unmappedProps =
      Field('unmappedProps', _$unmappedProps, opt: true, def: const {});

  @override
  final MappableFields<UserWallLayout> fields = const {
    #username: _f$username,
    #klassenOrder: _f$klassenOrder,
    #lehrerOrder: _f$lehrerOrder,
    #raumOrder: _f$raumOrder,
    #hybridLayout: _f$hybridLayout,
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
  final dynamic discriminatorValue = 'userWallLayout';
  @override
  late final ClassMapperBase superMapper =
      CouchDocumentBaseMapper.ensureInitialized();

  @override
  final MappingHook superHook = const ChainedHook([
    CouchDocumentBaseRawHook(),
    UnmappedPropertiesHook('unmappedProps'),
  ]);

  static UserWallLayout _instantiate(DecodingData data) {
    return UserWallLayout(
      username: data.dec(_f$username),
      klassenOrder: data.dec(_f$klassenOrder),
      lehrerOrder: data.dec(_f$lehrerOrder),
      raumOrder: data.dec(_f$raumOrder),
      hybridLayout: data.dec(_f$hybridLayout),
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

  static UserWallLayout fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<UserWallLayout>(map);
  }

  static UserWallLayout fromJson(String json) {
    return ensureInitialized().decodeJson<UserWallLayout>(json);
  }
}

mixin UserWallLayoutMappable {
  String toJson() {
    return UserWallLayoutMapper.ensureInitialized().encodeJson<UserWallLayout>(
      this as UserWallLayout,
    );
  }

  Map<String, dynamic> toMap() {
    return UserWallLayoutMapper.ensureInitialized().encodeMap<UserWallLayout>(
      this as UserWallLayout,
    );
  }

  UserWallLayoutCopyWith<UserWallLayout, UserWallLayout, UserWallLayout>
  get copyWith => _UserWallLayoutCopyWithImpl<UserWallLayout, UserWallLayout>(
    this as UserWallLayout,
    $identity,
    $identity,
  );
  @override
  String toString() {
    return UserWallLayoutMapper.ensureInitialized().stringifyValue(
      this as UserWallLayout,
    );
  }

  @override
  bool operator ==(Object other) {
    return UserWallLayoutMapper.ensureInitialized().equalsValue(
      this as UserWallLayout,
      other,
    );
  }

  @override
  int get hashCode {
    return UserWallLayoutMapper.ensureInitialized().hashValue(
      this as UserWallLayout,
    );
  }
}

extension UserWallLayoutValueCopy<$R, $Out>
    on ObjectCopyWith<$R, UserWallLayout, $Out> {
  UserWallLayoutCopyWith<$R, UserWallLayout, $Out> get $asUserWallLayout =>
      $base.as((v, t, t2) => _UserWallLayoutCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class UserWallLayoutCopyWith<$R, $In extends UserWallLayout, $Out>
    implements CouchDocumentBaseCopyWith<$R, $In, $Out> {
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>> get klassenOrder;
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>> get lehrerOrder;
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>> get raumOrder;
  ListCopyWith<$R, AnchorRef, AnchorRefCopyWith<$R, AnchorRef, AnchorRef>>
  get hybridLayout;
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
    String? id,
    String? rev,
    Map<String, AttachmentInfo>? attachments,
    Revisions? revisions,
    List<RevsInfo>? revsInfo,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  });
  UserWallLayoutCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  );
}

class _UserWallLayoutCopyWithImpl<$R, $Out>
    extends ClassCopyWithBase<$R, UserWallLayout, $Out>
    implements UserWallLayoutCopyWith<$R, UserWallLayout, $Out> {
  _UserWallLayoutCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<UserWallLayout> $mapper =
      UserWallLayoutMapper.ensureInitialized();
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
  UserWallLayout $make(CopyWithData data) => UserWallLayout(
    username: data.get(#username, or: $value.username),
    klassenOrder: data.get(#klassenOrder, or: $value.klassenOrder),
    lehrerOrder: data.get(#lehrerOrder, or: $value.lehrerOrder),
    raumOrder: data.get(#raumOrder, or: $value.raumOrder),
    hybridLayout: data.get(#hybridLayout, or: $value.hybridLayout),
    id: data.get(#id, or: $value.id),
    rev: data.get(#rev, or: $value.rev),
    attachments: data.get(#attachments, or: $value.attachments),
    revisions: data.get(#revisions, or: $value.revisions),
    revsInfo: data.get(#revsInfo, or: $value.revsInfo),
    deleted: data.get(#deleted, or: $value.deleted),
    unmappedProps: data.get(#unmappedProps, or: $value.unmappedProps),
  );

  @override
  UserWallLayoutCopyWith<$R2, UserWallLayout, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  ) => _UserWallLayoutCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

