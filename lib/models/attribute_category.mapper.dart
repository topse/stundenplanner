// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
// ignore_for_file: type=lint
// ignore_for_file: invalid_use_of_protected_member
// ignore_for_file: unused_element, unnecessary_cast, override_on_non_overriding_member
// ignore_for_file: strict_raw_type, inference_failure_on_untyped_parameter

part of 'attribute_category.dart';

class AttributeCategoryMapper extends SubClassMapperBase<AttributeCategory> {
  AttributeCategoryMapper._();

  static AttributeCategoryMapper? _instance;
  static AttributeCategoryMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = AttributeCategoryMapper._());
      CouchDocumentBaseMapper.ensureInitialized().addSubMapper(_instance!);
      AttachmentInfoMapper.ensureInitialized();
      RevisionsMapper.ensureInitialized();
      RevsInfoMapper.ensureInitialized();
    }
    return _instance!;
  }

  @override
  final String id = 'AttributeCategory';

  static String _$name(AttributeCategory v) => v.name;
  static const Field<AttributeCategory, String> _f$name = Field('name', _$name);
  static double _$order(AttributeCategory v) => v.order;
  static const Field<AttributeCategory, double> _f$order = Field(
    'order',
    _$order,
  );
  static String? _$id(AttributeCategory v) => v.id;
  static const Field<AttributeCategory, String> _f$id = Field(
    'id',
    _$id,
    key: r'_id',
    opt: true,
  );
  static String? _$rev(AttributeCategory v) => v.rev;
  static const Field<AttributeCategory, String> _f$rev = Field(
    'rev',
    _$rev,
    key: r'_rev',
    opt: true,
  );
  static Map<String, AttachmentInfo>? _$attachments(AttributeCategory v) =>
      v.attachments;
  static const Field<AttributeCategory, Map<String, AttachmentInfo>>
  _f$attachments = Field(
    'attachments',
    _$attachments,
    key: r'_attachments',
    opt: true,
  );
  static Revisions? _$revisions(AttributeCategory v) => v.revisions;
  static const Field<AttributeCategory, Revisions> _f$revisions = Field(
    'revisions',
    _$revisions,
    key: r'_revisions',
    opt: true,
  );
  static List<RevsInfo>? _$revsInfo(AttributeCategory v) => v.revsInfo;
  static const Field<AttributeCategory, List<RevsInfo>> _f$revsInfo = Field(
    'revsInfo',
    _$revsInfo,
    key: r'_revs_info',
    opt: true,
  );
  static bool _$deleted(AttributeCategory v) => v.deleted;
  static const Field<AttributeCategory, bool> _f$deleted = Field(
    'deleted',
    _$deleted,
    key: r'_deleted',
    opt: true,
    def: false,
  );
  static Map<String, dynamic> _$unmappedProps(AttributeCategory v) =>
      v.unmappedProps;
  static const Field<AttributeCategory, Map<String, dynamic>> _f$unmappedProps =
      Field('unmappedProps', _$unmappedProps, opt: true, def: const {});

  @override
  final MappableFields<AttributeCategory> fields = const {
    #name: _f$name,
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
  final dynamic discriminatorValue = 'attributeCategory';
  @override
  late final ClassMapperBase superMapper =
      CouchDocumentBaseMapper.ensureInitialized();

  @override
  final MappingHook superHook = const ChainedHook([
    CouchDocumentBaseRawHook(),
    UnmappedPropertiesHook('unmappedProps'),
  ]);

  static AttributeCategory _instantiate(DecodingData data) {
    return AttributeCategory(
      name: data.dec(_f$name),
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

  static AttributeCategory fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<AttributeCategory>(map);
  }

  static AttributeCategory fromJson(String json) {
    return ensureInitialized().decodeJson<AttributeCategory>(json);
  }
}

mixin AttributeCategoryMappable {
  String toJson() {
    return AttributeCategoryMapper.ensureInitialized()
        .encodeJson<AttributeCategory>(this as AttributeCategory);
  }

  Map<String, dynamic> toMap() {
    return AttributeCategoryMapper.ensureInitialized()
        .encodeMap<AttributeCategory>(this as AttributeCategory);
  }

  AttributeCategoryCopyWith<
    AttributeCategory,
    AttributeCategory,
    AttributeCategory
  >
  get copyWith =>
      _AttributeCategoryCopyWithImpl<AttributeCategory, AttributeCategory>(
        this as AttributeCategory,
        $identity,
        $identity,
      );
  @override
  String toString() {
    return AttributeCategoryMapper.ensureInitialized().stringifyValue(
      this as AttributeCategory,
    );
  }

  @override
  bool operator ==(Object other) {
    return AttributeCategoryMapper.ensureInitialized().equalsValue(
      this as AttributeCategory,
      other,
    );
  }

  @override
  int get hashCode {
    return AttributeCategoryMapper.ensureInitialized().hashValue(
      this as AttributeCategory,
    );
  }
}

extension AttributeCategoryValueCopy<$R, $Out>
    on ObjectCopyWith<$R, AttributeCategory, $Out> {
  AttributeCategoryCopyWith<$R, AttributeCategory, $Out>
  get $asAttributeCategory => $base.as(
    (v, t, t2) => _AttributeCategoryCopyWithImpl<$R, $Out>(v, t, t2),
  );
}

abstract class AttributeCategoryCopyWith<
  $R,
  $In extends AttributeCategory,
  $Out
>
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
    String? name,
    double? order,
    String? id,
    String? rev,
    Map<String, AttachmentInfo>? attachments,
    Revisions? revisions,
    List<RevsInfo>? revsInfo,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  });
  AttributeCategoryCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  );
}

class _AttributeCategoryCopyWithImpl<$R, $Out>
    extends ClassCopyWithBase<$R, AttributeCategory, $Out>
    implements AttributeCategoryCopyWith<$R, AttributeCategory, $Out> {
  _AttributeCategoryCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<AttributeCategory> $mapper =
      AttributeCategoryMapper.ensureInitialized();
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
    String? name,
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
      if (name != null) #name: name,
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
  AttributeCategory $make(CopyWithData data) => AttributeCategory(
    name: data.get(#name, or: $value.name),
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
  AttributeCategoryCopyWith<$R2, AttributeCategory, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  ) => _AttributeCategoryCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

