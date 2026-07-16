// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
// ignore_for_file: type=lint
// ignore_for_file: invalid_use_of_protected_member
// ignore_for_file: unused_element, unnecessary_cast, override_on_non_overriding_member
// ignore_for_file: strict_raw_type, inference_failure_on_untyped_parameter

part of 'attribute.dart';

class AttributeMapper extends SubClassMapperBase<Attribute> {
  AttributeMapper._();

  static AttributeMapper? _instance;
  static AttributeMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = AttributeMapper._());
      CouchDocumentBaseMapper.ensureInitialized().addSubMapper(_instance!);
      AttachmentInfoMapper.ensureInitialized();
      RevisionsMapper.ensureInitialized();
      RevsInfoMapper.ensureInitialized();
    }
    return _instance!;
  }

  @override
  final String id = 'Attribute';

  static String _$categoryId(Attribute v) => v.categoryId;
  static const Field<Attribute, String> _f$categoryId = Field(
    'categoryId',
    _$categoryId,
  );
  static String _$name(Attribute v) => v.name;
  static const Field<Attribute, String> _f$name = Field('name', _$name);
  static double _$factor(Attribute v) => v.factor;
  static const Field<Attribute, double> _f$factor = Field('factor', _$factor);
  static double _$order(Attribute v) => v.order;
  static const Field<Attribute, double> _f$order = Field('order', _$order);
  static String? _$id(Attribute v) => v.id;
  static const Field<Attribute, String> _f$id = Field(
    'id',
    _$id,
    key: r'_id',
    opt: true,
  );
  static String? _$rev(Attribute v) => v.rev;
  static const Field<Attribute, String> _f$rev = Field(
    'rev',
    _$rev,
    key: r'_rev',
    opt: true,
  );
  static Map<String, AttachmentInfo>? _$attachments(Attribute v) =>
      v.attachments;
  static const Field<Attribute, Map<String, AttachmentInfo>> _f$attachments =
      Field('attachments', _$attachments, key: r'_attachments', opt: true);
  static Revisions? _$revisions(Attribute v) => v.revisions;
  static const Field<Attribute, Revisions> _f$revisions = Field(
    'revisions',
    _$revisions,
    key: r'_revisions',
    opt: true,
  );
  static List<RevsInfo>? _$revsInfo(Attribute v) => v.revsInfo;
  static const Field<Attribute, List<RevsInfo>> _f$revsInfo = Field(
    'revsInfo',
    _$revsInfo,
    key: r'_revs_info',
    opt: true,
  );
  static bool _$deleted(Attribute v) => v.deleted;
  static const Field<Attribute, bool> _f$deleted = Field(
    'deleted',
    _$deleted,
    key: r'_deleted',
    opt: true,
    def: false,
  );
  static Map<String, dynamic> _$unmappedProps(Attribute v) => v.unmappedProps;
  static const Field<Attribute, Map<String, dynamic>> _f$unmappedProps = Field(
    'unmappedProps',
    _$unmappedProps,
    opt: true,
    def: const {},
  );

  @override
  final MappableFields<Attribute> fields = const {
    #categoryId: _f$categoryId,
    #name: _f$name,
    #factor: _f$factor,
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
  final dynamic discriminatorValue = 'attribute';
  @override
  late final ClassMapperBase superMapper =
      CouchDocumentBaseMapper.ensureInitialized();

  @override
  final MappingHook superHook = const ChainedHook([
    CouchDocumentBaseRawHook(),
    UnmappedPropertiesHook('unmappedProps'),
  ]);

  static Attribute _instantiate(DecodingData data) {
    return Attribute(
      categoryId: data.dec(_f$categoryId),
      name: data.dec(_f$name),
      factor: data.dec(_f$factor),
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

  static Attribute fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<Attribute>(map);
  }

  static Attribute fromJson(String json) {
    return ensureInitialized().decodeJson<Attribute>(json);
  }
}

mixin AttributeMappable {
  String toJson() {
    return AttributeMapper.ensureInitialized().encodeJson<Attribute>(
      this as Attribute,
    );
  }

  Map<String, dynamic> toMap() {
    return AttributeMapper.ensureInitialized().encodeMap<Attribute>(
      this as Attribute,
    );
  }

  AttributeCopyWith<Attribute, Attribute, Attribute> get copyWith =>
      _AttributeCopyWithImpl<Attribute, Attribute>(
        this as Attribute,
        $identity,
        $identity,
      );
  @override
  String toString() {
    return AttributeMapper.ensureInitialized().stringifyValue(
      this as Attribute,
    );
  }

  @override
  bool operator ==(Object other) {
    return AttributeMapper.ensureInitialized().equalsValue(
      this as Attribute,
      other,
    );
  }

  @override
  int get hashCode {
    return AttributeMapper.ensureInitialized().hashValue(this as Attribute);
  }
}

extension AttributeValueCopy<$R, $Out> on ObjectCopyWith<$R, Attribute, $Out> {
  AttributeCopyWith<$R, Attribute, $Out> get $asAttribute =>
      $base.as((v, t, t2) => _AttributeCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class AttributeCopyWith<$R, $In extends Attribute, $Out>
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
    String? categoryId,
    String? name,
    double? factor,
    double? order,
    String? id,
    String? rev,
    Map<String, AttachmentInfo>? attachments,
    Revisions? revisions,
    List<RevsInfo>? revsInfo,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  });
  AttributeCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(Then<$Out2, $R2> t);
}

class _AttributeCopyWithImpl<$R, $Out>
    extends ClassCopyWithBase<$R, Attribute, $Out>
    implements AttributeCopyWith<$R, Attribute, $Out> {
  _AttributeCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<Attribute> $mapper =
      AttributeMapper.ensureInitialized();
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
    String? categoryId,
    String? name,
    double? factor,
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
      if (categoryId != null) #categoryId: categoryId,
      if (name != null) #name: name,
      if (factor != null) #factor: factor,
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
  Attribute $make(CopyWithData data) => Attribute(
    categoryId: data.get(#categoryId, or: $value.categoryId),
    name: data.get(#name, or: $value.name),
    factor: data.get(#factor, or: $value.factor),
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
  AttributeCopyWith<$R2, Attribute, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  ) => _AttributeCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

