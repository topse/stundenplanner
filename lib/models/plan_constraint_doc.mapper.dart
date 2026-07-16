// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
// ignore_for_file: type=lint
// ignore_for_file: invalid_use_of_protected_member
// ignore_for_file: unused_element, unnecessary_cast, override_on_non_overriding_member
// ignore_for_file: strict_raw_type, inference_failure_on_untyped_parameter

part of 'plan_constraint_doc.dart';

class PlanConstraintDocMapper extends SubClassMapperBase<PlanConstraintDoc> {
  PlanConstraintDocMapper._();

  static PlanConstraintDocMapper? _instance;
  static PlanConstraintDocMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = PlanConstraintDocMapper._());
      CouchDocumentBaseMapper.ensureInitialized().addSubMapper(_instance!);
      AttachmentInfoMapper.ensureInitialized();
      RevisionsMapper.ensureInitialized();
      RevsInfoMapper.ensureInitialized();
    }
    return _instance!;
  }

  @override
  final String id = 'PlanConstraintDoc';

  static Map<String, dynamic> _$spec(PlanConstraintDoc v) => v.spec;
  static const Field<PlanConstraintDoc, Map<String, dynamic>> _f$spec = Field(
    'spec',
    _$spec,
  );
  static bool _$enabled(PlanConstraintDoc v) => v.enabled;
  static const Field<PlanConstraintDoc, bool> _f$enabled = Field(
    'enabled',
    _$enabled,
    opt: true,
    def: true,
  );
  static String _$origin(PlanConstraintDoc v) => v.origin;
  static const Field<PlanConstraintDoc, String> _f$origin = Field(
    'origin',
    _$origin,
    opt: true,
    def: 'user',
  );
  static String? _$systemKey(PlanConstraintDoc v) => v.systemKey;
  static const Field<PlanConstraintDoc, String> _f$systemKey = Field(
    'systemKey',
    _$systemKey,
    opt: true,
  );
  static String? _$createdBy(PlanConstraintDoc v) => v.createdBy;
  static const Field<PlanConstraintDoc, String> _f$createdBy = Field(
    'createdBy',
    _$createdBy,
    opt: true,
  );
  static String? _$createdAt(PlanConstraintDoc v) => v.createdAt;
  static const Field<PlanConstraintDoc, String> _f$createdAt = Field(
    'createdAt',
    _$createdAt,
    opt: true,
  );
  static String? _$id(PlanConstraintDoc v) => v.id;
  static const Field<PlanConstraintDoc, String> _f$id = Field(
    'id',
    _$id,
    key: r'_id',
    opt: true,
  );
  static String? _$rev(PlanConstraintDoc v) => v.rev;
  static const Field<PlanConstraintDoc, String> _f$rev = Field(
    'rev',
    _$rev,
    key: r'_rev',
    opt: true,
  );
  static Map<String, AttachmentInfo>? _$attachments(PlanConstraintDoc v) =>
      v.attachments;
  static const Field<PlanConstraintDoc, Map<String, AttachmentInfo>>
  _f$attachments = Field(
    'attachments',
    _$attachments,
    key: r'_attachments',
    opt: true,
  );
  static Revisions? _$revisions(PlanConstraintDoc v) => v.revisions;
  static const Field<PlanConstraintDoc, Revisions> _f$revisions = Field(
    'revisions',
    _$revisions,
    key: r'_revisions',
    opt: true,
  );
  static List<RevsInfo>? _$revsInfo(PlanConstraintDoc v) => v.revsInfo;
  static const Field<PlanConstraintDoc, List<RevsInfo>> _f$revsInfo = Field(
    'revsInfo',
    _$revsInfo,
    key: r'_revs_info',
    opt: true,
  );
  static bool _$deleted(PlanConstraintDoc v) => v.deleted;
  static const Field<PlanConstraintDoc, bool> _f$deleted = Field(
    'deleted',
    _$deleted,
    key: r'_deleted',
    opt: true,
    def: false,
  );
  static Map<String, dynamic> _$unmappedProps(PlanConstraintDoc v) =>
      v.unmappedProps;
  static const Field<PlanConstraintDoc, Map<String, dynamic>> _f$unmappedProps =
      Field('unmappedProps', _$unmappedProps, opt: true, def: const {});

  @override
  final MappableFields<PlanConstraintDoc> fields = const {
    #spec: _f$spec,
    #enabled: _f$enabled,
    #origin: _f$origin,
    #systemKey: _f$systemKey,
    #createdBy: _f$createdBy,
    #createdAt: _f$createdAt,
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
  final dynamic discriminatorValue = 'planConstraint';
  @override
  late final ClassMapperBase superMapper =
      CouchDocumentBaseMapper.ensureInitialized();

  @override
  final MappingHook superHook = const ChainedHook([
    CouchDocumentBaseRawHook(),
    UnmappedPropertiesHook('unmappedProps'),
  ]);

  static PlanConstraintDoc _instantiate(DecodingData data) {
    return PlanConstraintDoc(
      spec: data.dec(_f$spec),
      enabled: data.dec(_f$enabled),
      origin: data.dec(_f$origin),
      systemKey: data.dec(_f$systemKey),
      createdBy: data.dec(_f$createdBy),
      createdAt: data.dec(_f$createdAt),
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

  static PlanConstraintDoc fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<PlanConstraintDoc>(map);
  }

  static PlanConstraintDoc fromJson(String json) {
    return ensureInitialized().decodeJson<PlanConstraintDoc>(json);
  }
}

mixin PlanConstraintDocMappable {
  String toJson() {
    return PlanConstraintDocMapper.ensureInitialized()
        .encodeJson<PlanConstraintDoc>(this as PlanConstraintDoc);
  }

  Map<String, dynamic> toMap() {
    return PlanConstraintDocMapper.ensureInitialized()
        .encodeMap<PlanConstraintDoc>(this as PlanConstraintDoc);
  }

  PlanConstraintDocCopyWith<
    PlanConstraintDoc,
    PlanConstraintDoc,
    PlanConstraintDoc
  >
  get copyWith =>
      _PlanConstraintDocCopyWithImpl<PlanConstraintDoc, PlanConstraintDoc>(
        this as PlanConstraintDoc,
        $identity,
        $identity,
      );
  @override
  String toString() {
    return PlanConstraintDocMapper.ensureInitialized().stringifyValue(
      this as PlanConstraintDoc,
    );
  }

  @override
  bool operator ==(Object other) {
    return PlanConstraintDocMapper.ensureInitialized().equalsValue(
      this as PlanConstraintDoc,
      other,
    );
  }

  @override
  int get hashCode {
    return PlanConstraintDocMapper.ensureInitialized().hashValue(
      this as PlanConstraintDoc,
    );
  }
}

extension PlanConstraintDocValueCopy<$R, $Out>
    on ObjectCopyWith<$R, PlanConstraintDoc, $Out> {
  PlanConstraintDocCopyWith<$R, PlanConstraintDoc, $Out>
  get $asPlanConstraintDoc => $base.as(
    (v, t, t2) => _PlanConstraintDocCopyWithImpl<$R, $Out>(v, t, t2),
  );
}

abstract class PlanConstraintDocCopyWith<
  $R,
  $In extends PlanConstraintDoc,
  $Out
>
    implements CouchDocumentBaseCopyWith<$R, $In, $Out> {
  MapCopyWith<$R, String, dynamic, ObjectCopyWith<$R, dynamic, dynamic>?>
  get spec;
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
    Map<String, dynamic>? spec,
    bool? enabled,
    String? origin,
    String? systemKey,
    String? createdBy,
    String? createdAt,
    String? id,
    String? rev,
    Map<String, AttachmentInfo>? attachments,
    Revisions? revisions,
    List<RevsInfo>? revsInfo,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  });
  PlanConstraintDocCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  );
}

class _PlanConstraintDocCopyWithImpl<$R, $Out>
    extends ClassCopyWithBase<$R, PlanConstraintDoc, $Out>
    implements PlanConstraintDocCopyWith<$R, PlanConstraintDoc, $Out> {
  _PlanConstraintDocCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<PlanConstraintDoc> $mapper =
      PlanConstraintDocMapper.ensureInitialized();
  @override
  MapCopyWith<$R, String, dynamic, ObjectCopyWith<$R, dynamic, dynamic>?>
  get spec => MapCopyWith(
    $value.spec,
    (v, t) => ObjectCopyWith(v, $identity, t),
    (v) => call(spec: v),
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
    Map<String, dynamic>? spec,
    bool? enabled,
    String? origin,
    Object? systemKey = $none,
    Object? createdBy = $none,
    Object? createdAt = $none,
    Object? id = $none,
    Object? rev = $none,
    Object? attachments = $none,
    Object? revisions = $none,
    Object? revsInfo = $none,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  }) => $apply(
    FieldCopyWithData({
      if (spec != null) #spec: spec,
      if (enabled != null) #enabled: enabled,
      if (origin != null) #origin: origin,
      if (systemKey != $none) #systemKey: systemKey,
      if (createdBy != $none) #createdBy: createdBy,
      if (createdAt != $none) #createdAt: createdAt,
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
  PlanConstraintDoc $make(CopyWithData data) => PlanConstraintDoc(
    spec: data.get(#spec, or: $value.spec),
    enabled: data.get(#enabled, or: $value.enabled),
    origin: data.get(#origin, or: $value.origin),
    systemKey: data.get(#systemKey, or: $value.systemKey),
    createdBy: data.get(#createdBy, or: $value.createdBy),
    createdAt: data.get(#createdAt, or: $value.createdAt),
    id: data.get(#id, or: $value.id),
    rev: data.get(#rev, or: $value.rev),
    attachments: data.get(#attachments, or: $value.attachments),
    revisions: data.get(#revisions, or: $value.revisions),
    revsInfo: data.get(#revsInfo, or: $value.revsInfo),
    deleted: data.get(#deleted, or: $value.deleted),
    unmappedProps: data.get(#unmappedProps, or: $value.unmappedProps),
  );

  @override
  PlanConstraintDocCopyWith<$R2, PlanConstraintDoc, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  ) => _PlanConstraintDocCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

