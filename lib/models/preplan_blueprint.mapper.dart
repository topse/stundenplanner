// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
// ignore_for_file: type=lint
// ignore_for_file: invalid_use_of_protected_member
// ignore_for_file: unused_element, unnecessary_cast, override_on_non_overriding_member
// ignore_for_file: strict_raw_type, inference_failure_on_untyped_parameter

part of 'preplan_blueprint.dart';

class BlueprintKindMapper extends EnumMapper<BlueprintKind> {
  BlueprintKindMapper._();

  static BlueprintKindMapper? _instance;
  static BlueprintKindMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = BlueprintKindMapper._());
    }
    return _instance!;
  }

  static BlueprintKind fromValue(dynamic value) {
    ensureInitialized();
    return MapperContainer.globals.fromValue(value);
  }

  @override
  BlueprintKind decode(dynamic value) {
    switch (value) {
      case r'single':
        return BlueprintKind.single;
      case r'combined':
        return BlueprintKind.combined;
      case r'paired':
        return BlueprintKind.paired;
      default:
        throw MapperException.unknownEnumValue(value);
    }
  }

  @override
  dynamic encode(BlueprintKind self) {
    switch (self) {
      case BlueprintKind.single:
        return r'single';
      case BlueprintKind.combined:
        return r'combined';
      case BlueprintKind.paired:
        return r'paired';
    }
  }
}

extension BlueprintKindMapperExtension on BlueprintKind {
  String toValue() {
    BlueprintKindMapper.ensureInitialized();
    return MapperContainer.globals.toValue<BlueprintKind>(this) as String;
  }
}

class BlueprintMemberMapper extends ClassMapperBase<BlueprintMember> {
  BlueprintMemberMapper._();

  static BlueprintMemberMapper? _instance;
  static BlueprintMemberMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = BlueprintMemberMapper._());
    }
    return _instance!;
  }

  @override
  final String id = 'BlueprintMember';

  static String _$teacherId(BlueprintMember v) => v.teacherId;
  static const Field<BlueprintMember, String> _f$teacherId = Field(
    'teacherId',
    _$teacherId,
  );
  static String _$klasseId(BlueprintMember v) => v.klasseId;
  static const Field<BlueprintMember, String> _f$klasseId = Field(
    'klasseId',
    _$klasseId,
  );
  static String? _$fachId(BlueprintMember v) => v.fachId;
  static const Field<BlueprintMember, String> _f$fachId = Field(
    'fachId',
    _$fachId,
    opt: true,
  );
  static String? _$raumId(BlueprintMember v) => v.raumId;
  static const Field<BlueprintMember, String> _f$raumId = Field(
    'raumId',
    _$raumId,
    opt: true,
  );
  static List<String> _$attributeIds(BlueprintMember v) => v.attributeIds;
  static const Field<BlueprintMember, List<String>> _f$attributeIds = Field(
    'attributeIds',
    _$attributeIds,
    opt: true,
    def: const [],
  );

  @override
  final MappableFields<BlueprintMember> fields = const {
    #teacherId: _f$teacherId,
    #klasseId: _f$klasseId,
    #fachId: _f$fachId,
    #raumId: _f$raumId,
    #attributeIds: _f$attributeIds,
  };

  static BlueprintMember _instantiate(DecodingData data) {
    return BlueprintMember(
      teacherId: data.dec(_f$teacherId),
      klasseId: data.dec(_f$klasseId),
      fachId: data.dec(_f$fachId),
      raumId: data.dec(_f$raumId),
      attributeIds: data.dec(_f$attributeIds),
    );
  }

  @override
  final Function instantiate = _instantiate;

  static BlueprintMember fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<BlueprintMember>(map);
  }

  static BlueprintMember fromJson(String json) {
    return ensureInitialized().decodeJson<BlueprintMember>(json);
  }
}

mixin BlueprintMemberMappable {
  String toJson() {
    return BlueprintMemberMapper.ensureInitialized()
        .encodeJson<BlueprintMember>(this as BlueprintMember);
  }

  Map<String, dynamic> toMap() {
    return BlueprintMemberMapper.ensureInitialized().encodeMap<BlueprintMember>(
      this as BlueprintMember,
    );
  }

  BlueprintMemberCopyWith<BlueprintMember, BlueprintMember, BlueprintMember>
  get copyWith =>
      _BlueprintMemberCopyWithImpl<BlueprintMember, BlueprintMember>(
        this as BlueprintMember,
        $identity,
        $identity,
      );
  @override
  String toString() {
    return BlueprintMemberMapper.ensureInitialized().stringifyValue(
      this as BlueprintMember,
    );
  }

  @override
  bool operator ==(Object other) {
    return BlueprintMemberMapper.ensureInitialized().equalsValue(
      this as BlueprintMember,
      other,
    );
  }

  @override
  int get hashCode {
    return BlueprintMemberMapper.ensureInitialized().hashValue(
      this as BlueprintMember,
    );
  }
}

extension BlueprintMemberValueCopy<$R, $Out>
    on ObjectCopyWith<$R, BlueprintMember, $Out> {
  BlueprintMemberCopyWith<$R, BlueprintMember, $Out> get $asBlueprintMember =>
      $base.as((v, t, t2) => _BlueprintMemberCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class BlueprintMemberCopyWith<$R, $In extends BlueprintMember, $Out>
    implements ClassCopyWith<$R, $In, $Out> {
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>> get attributeIds;
  $R call({
    String? teacherId,
    String? klasseId,
    String? fachId,
    String? raumId,
    List<String>? attributeIds,
  });
  BlueprintMemberCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  );
}

class _BlueprintMemberCopyWithImpl<$R, $Out>
    extends ClassCopyWithBase<$R, BlueprintMember, $Out>
    implements BlueprintMemberCopyWith<$R, BlueprintMember, $Out> {
  _BlueprintMemberCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<BlueprintMember> $mapper =
      BlueprintMemberMapper.ensureInitialized();
  @override
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>>
  get attributeIds => ListCopyWith(
    $value.attributeIds,
    (v, t) => ObjectCopyWith(v, $identity, t),
    (v) => call(attributeIds: v),
  );
  @override
  $R call({
    String? teacherId,
    String? klasseId,
    Object? fachId = $none,
    Object? raumId = $none,
    List<String>? attributeIds,
  }) => $apply(
    FieldCopyWithData({
      if (teacherId != null) #teacherId: teacherId,
      if (klasseId != null) #klasseId: klasseId,
      if (fachId != $none) #fachId: fachId,
      if (raumId != $none) #raumId: raumId,
      if (attributeIds != null) #attributeIds: attributeIds,
    }),
  );
  @override
  BlueprintMember $make(CopyWithData data) => BlueprintMember(
    teacherId: data.get(#teacherId, or: $value.teacherId),
    klasseId: data.get(#klasseId, or: $value.klasseId),
    fachId: data.get(#fachId, or: $value.fachId),
    raumId: data.get(#raumId, or: $value.raumId),
    attributeIds: data.get(#attributeIds, or: $value.attributeIds),
  );

  @override
  BlueprintMemberCopyWith<$R2, BlueprintMember, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  ) => _BlueprintMemberCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

class PreplanBlueprintMapper extends SubClassMapperBase<PreplanBlueprint> {
  PreplanBlueprintMapper._();

  static PreplanBlueprintMapper? _instance;
  static PreplanBlueprintMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = PreplanBlueprintMapper._());
      CouchDocumentBaseMapper.ensureInitialized().addSubMapper(_instance!);
      BlueprintKindMapper.ensureInitialized();
      BlueprintMemberMapper.ensureInitialized();
      AttachmentInfoMapper.ensureInitialized();
      RevisionsMapper.ensureInitialized();
      RevsInfoMapper.ensureInitialized();
    }
    return _instance!;
  }

  @override
  final String id = 'PreplanBlueprint';

  static String _$klasseId(PreplanBlueprint v) => v.klasseId;
  static const Field<PreplanBlueprint, String> _f$klasseId = Field(
    'klasseId',
    _$klasseId,
  );
  static BlueprintKind _$kind(PreplanBlueprint v) => v.kind;
  static const Field<PreplanBlueprint, BlueprintKind> _f$kind = Field(
    'kind',
    _$kind,
  );
  static List<BlueprintMember> _$members(PreplanBlueprint v) => v.members;
  static const Field<PreplanBlueprint, List<BlueprintMember>> _f$members =
      Field('members', _$members);
  static int _$count(PreplanBlueprint v) => v.count;
  static const Field<PreplanBlueprint, int> _f$count = Field(
    'count',
    _$count,
    opt: true,
    def: 1,
  );
  static double _$order(PreplanBlueprint v) => v.order;
  static const Field<PreplanBlueprint, double> _f$order = Field(
    'order',
    _$order,
    opt: true,
    def: 0,
  );
  static String? _$id(PreplanBlueprint v) => v.id;
  static const Field<PreplanBlueprint, String> _f$id = Field(
    'id',
    _$id,
    key: r'_id',
    opt: true,
  );
  static String? _$rev(PreplanBlueprint v) => v.rev;
  static const Field<PreplanBlueprint, String> _f$rev = Field(
    'rev',
    _$rev,
    key: r'_rev',
    opt: true,
  );
  static Map<String, AttachmentInfo>? _$attachments(PreplanBlueprint v) =>
      v.attachments;
  static const Field<PreplanBlueprint, Map<String, AttachmentInfo>>
  _f$attachments = Field(
    'attachments',
    _$attachments,
    key: r'_attachments',
    opt: true,
  );
  static Revisions? _$revisions(PreplanBlueprint v) => v.revisions;
  static const Field<PreplanBlueprint, Revisions> _f$revisions = Field(
    'revisions',
    _$revisions,
    key: r'_revisions',
    opt: true,
  );
  static List<RevsInfo>? _$revsInfo(PreplanBlueprint v) => v.revsInfo;
  static const Field<PreplanBlueprint, List<RevsInfo>> _f$revsInfo = Field(
    'revsInfo',
    _$revsInfo,
    key: r'_revs_info',
    opt: true,
  );
  static bool _$deleted(PreplanBlueprint v) => v.deleted;
  static const Field<PreplanBlueprint, bool> _f$deleted = Field(
    'deleted',
    _$deleted,
    key: r'_deleted',
    opt: true,
    def: false,
  );
  static Map<String, dynamic> _$unmappedProps(PreplanBlueprint v) =>
      v.unmappedProps;
  static const Field<PreplanBlueprint, Map<String, dynamic>> _f$unmappedProps =
      Field('unmappedProps', _$unmappedProps, opt: true, def: const {});

  @override
  final MappableFields<PreplanBlueprint> fields = const {
    #klasseId: _f$klasseId,
    #kind: _f$kind,
    #members: _f$members,
    #count: _f$count,
    #order: _f$order,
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
  final dynamic discriminatorValue = 'preplanBlueprint';
  @override
  late final ClassMapperBase superMapper =
      CouchDocumentBaseMapper.ensureInitialized();

  @override
  final MappingHook superHook = const ChainedHook([
    CouchDocumentBaseRawHook(),
    UnmappedPropertiesHook('unmappedProps'),
  ]);

  static PreplanBlueprint _instantiate(DecodingData data) {
    return PreplanBlueprint(
      klasseId: data.dec(_f$klasseId),
      kind: data.dec(_f$kind),
      members: data.dec(_f$members),
      count: data.dec(_f$count),
      order: data.dec(_f$order),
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

  static PreplanBlueprint fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<PreplanBlueprint>(map);
  }

  static PreplanBlueprint fromJson(String json) {
    return ensureInitialized().decodeJson<PreplanBlueprint>(json);
  }
}

mixin PreplanBlueprintMappable {
  String toJson() {
    return PreplanBlueprintMapper.ensureInitialized()
        .encodeJson<PreplanBlueprint>(this as PreplanBlueprint);
  }

  Map<String, dynamic> toMap() {
    return PreplanBlueprintMapper.ensureInitialized()
        .encodeMap<PreplanBlueprint>(this as PreplanBlueprint);
  }

  PreplanBlueprintCopyWith<PreplanBlueprint, PreplanBlueprint, PreplanBlueprint>
  get copyWith =>
      _PreplanBlueprintCopyWithImpl<PreplanBlueprint, PreplanBlueprint>(
        this as PreplanBlueprint,
        $identity,
        $identity,
      );
  @override
  String toString() {
    return PreplanBlueprintMapper.ensureInitialized().stringifyValue(
      this as PreplanBlueprint,
    );
  }

  @override
  bool operator ==(Object other) {
    return PreplanBlueprintMapper.ensureInitialized().equalsValue(
      this as PreplanBlueprint,
      other,
    );
  }

  @override
  int get hashCode {
    return PreplanBlueprintMapper.ensureInitialized().hashValue(
      this as PreplanBlueprint,
    );
  }
}

extension PreplanBlueprintValueCopy<$R, $Out>
    on ObjectCopyWith<$R, PreplanBlueprint, $Out> {
  PreplanBlueprintCopyWith<$R, PreplanBlueprint, $Out>
  get $asPreplanBlueprint =>
      $base.as((v, t, t2) => _PreplanBlueprintCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class PreplanBlueprintCopyWith<$R, $In extends PreplanBlueprint, $Out>
    implements CouchDocumentBaseCopyWith<$R, $In, $Out> {
  ListCopyWith<
    $R,
    BlueprintMember,
    BlueprintMemberCopyWith<$R, BlueprintMember, BlueprintMember>
  >
  get members;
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
    String? klasseId,
    BlueprintKind? kind,
    List<BlueprintMember>? members,
    int? count,
    double? order,
    String? id,
    String? rev,
    Map<String, AttachmentInfo>? attachments,
    Revisions? revisions,
    List<RevsInfo>? revsInfo,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  });
  PreplanBlueprintCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  );
}

class _PreplanBlueprintCopyWithImpl<$R, $Out>
    extends ClassCopyWithBase<$R, PreplanBlueprint, $Out>
    implements PreplanBlueprintCopyWith<$R, PreplanBlueprint, $Out> {
  _PreplanBlueprintCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<PreplanBlueprint> $mapper =
      PreplanBlueprintMapper.ensureInitialized();
  @override
  ListCopyWith<
    $R,
    BlueprintMember,
    BlueprintMemberCopyWith<$R, BlueprintMember, BlueprintMember>
  >
  get members => ListCopyWith(
    $value.members,
    (v, t) => v.copyWith.$chain(t),
    (v) => call(members: v),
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
    String? klasseId,
    BlueprintKind? kind,
    List<BlueprintMember>? members,
    int? count,
    double? order,
    Object? id = $none,
    Object? rev = $none,
    Object? attachments = $none,
    Object? revisions = $none,
    Object? revsInfo = $none,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  }) => $apply(
    FieldCopyWithData({
      if (klasseId != null) #klasseId: klasseId,
      if (kind != null) #kind: kind,
      if (members != null) #members: members,
      if (count != null) #count: count,
      if (order != null) #order: order,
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
  PreplanBlueprint $make(CopyWithData data) => PreplanBlueprint(
    klasseId: data.get(#klasseId, or: $value.klasseId),
    kind: data.get(#kind, or: $value.kind),
    members: data.get(#members, or: $value.members),
    count: data.get(#count, or: $value.count),
    order: data.get(#order, or: $value.order),
    id: data.get(#id, or: $value.id),
    rev: data.get(#rev, or: $value.rev),
    attachments: data.get(#attachments, or: $value.attachments),
    revisions: data.get(#revisions, or: $value.revisions),
    revsInfo: data.get(#revsInfo, or: $value.revsInfo),
    deleted: data.get(#deleted, or: $value.deleted),
    unmappedProps: data.get(#unmappedProps, or: $value.unmappedProps),
  );

  @override
  PreplanBlueprintCopyWith<$R2, PreplanBlueprint, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  ) => _PreplanBlueprintCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

