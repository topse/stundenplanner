// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
// ignore_for_file: type=lint
// ignore_for_file: invalid_use_of_protected_member
// ignore_for_file: unused_element, unnecessary_cast, override_on_non_overriding_member
// ignore_for_file: strict_raw_type, inference_failure_on_untyped_parameter

part of 'raum.dart';

class RaumMapper extends SubClassMapperBase<Raum> {
  RaumMapper._();

  static RaumMapper? _instance;
  static RaumMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = RaumMapper._());
      CouchDocumentBaseMapper.ensureInitialized().addSubMapper(_instance!);
      AttachmentInfoMapper.ensureInitialized();
      RevisionsMapper.ensureInitialized();
      RevsInfoMapper.ensureInitialized();
    }
    return _instance!;
  }

  @override
  final String id = 'Raum';

  static String _$name(Raum v) => v.name;
  static const Field<Raum, String> _f$name = Field('name', _$name);
  static String? _$id(Raum v) => v.id;
  static const Field<Raum, String> _f$id = Field(
    'id',
    _$id,
    key: r'_id',
    opt: true,
  );
  static String? _$rev(Raum v) => v.rev;
  static const Field<Raum, String> _f$rev = Field(
    'rev',
    _$rev,
    key: r'_rev',
    opt: true,
  );
  static Map<String, AttachmentInfo>? _$attachments(Raum v) => v.attachments;
  static const Field<Raum, Map<String, AttachmentInfo>> _f$attachments = Field(
    'attachments',
    _$attachments,
    key: r'_attachments',
    opt: true,
  );
  static Revisions? _$revisions(Raum v) => v.revisions;
  static const Field<Raum, Revisions> _f$revisions = Field(
    'revisions',
    _$revisions,
    key: r'_revisions',
    opt: true,
  );
  static List<RevsInfo>? _$revsInfo(Raum v) => v.revsInfo;
  static const Field<Raum, List<RevsInfo>> _f$revsInfo = Field(
    'revsInfo',
    _$revsInfo,
    key: r'_revs_info',
    opt: true,
  );
  static bool _$deleted(Raum v) => v.deleted;
  static const Field<Raum, bool> _f$deleted = Field(
    'deleted',
    _$deleted,
    key: r'_deleted',
    opt: true,
    def: false,
  );
  static Map<String, dynamic> _$unmappedProps(Raum v) => v.unmappedProps;
  static const Field<Raum, Map<String, dynamic>> _f$unmappedProps = Field(
    'unmappedProps',
    _$unmappedProps,
    opt: true,
    def: const {},
  );

  @override
  final MappableFields<Raum> fields = const {
    #name: _f$name,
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
  final dynamic discriminatorValue = 'raum';
  @override
  late final ClassMapperBase superMapper =
      CouchDocumentBaseMapper.ensureInitialized();

  @override
  final MappingHook superHook = const ChainedHook([
    CouchDocumentBaseRawHook(),
    UnmappedPropertiesHook('unmappedProps'),
  ]);

  static Raum _instantiate(DecodingData data) {
    return Raum(
      name: data.dec(_f$name),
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

  static Raum fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<Raum>(map);
  }

  static Raum fromJson(String json) {
    return ensureInitialized().decodeJson<Raum>(json);
  }
}

mixin RaumMappable {
  String toJson() {
    return RaumMapper.ensureInitialized().encodeJson<Raum>(this as Raum);
  }

  Map<String, dynamic> toMap() {
    return RaumMapper.ensureInitialized().encodeMap<Raum>(this as Raum);
  }

  RaumCopyWith<Raum, Raum, Raum> get copyWith =>
      _RaumCopyWithImpl<Raum, Raum>(this as Raum, $identity, $identity);
  @override
  String toString() {
    return RaumMapper.ensureInitialized().stringifyValue(this as Raum);
  }

  @override
  bool operator ==(Object other) {
    return RaumMapper.ensureInitialized().equalsValue(this as Raum, other);
  }

  @override
  int get hashCode {
    return RaumMapper.ensureInitialized().hashValue(this as Raum);
  }
}

extension RaumValueCopy<$R, $Out> on ObjectCopyWith<$R, Raum, $Out> {
  RaumCopyWith<$R, Raum, $Out> get $asRaum =>
      $base.as((v, t, t2) => _RaumCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class RaumCopyWith<$R, $In extends Raum, $Out>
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
    String? id,
    String? rev,
    Map<String, AttachmentInfo>? attachments,
    Revisions? revisions,
    List<RevsInfo>? revsInfo,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  });
  RaumCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(Then<$Out2, $R2> t);
}

class _RaumCopyWithImpl<$R, $Out> extends ClassCopyWithBase<$R, Raum, $Out>
    implements RaumCopyWith<$R, Raum, $Out> {
  _RaumCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<Raum> $mapper = RaumMapper.ensureInitialized();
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
  Raum $make(CopyWithData data) => Raum(
    name: data.get(#name, or: $value.name),
    id: data.get(#id, or: $value.id),
    rev: data.get(#rev, or: $value.rev),
    attachments: data.get(#attachments, or: $value.attachments),
    revisions: data.get(#revisions, or: $value.revisions),
    revsInfo: data.get(#revsInfo, or: $value.revsInfo),
    deleted: data.get(#deleted, or: $value.deleted),
    unmappedProps: data.get(#unmappedProps, or: $value.unmappedProps),
  );

  @override
  RaumCopyWith<$R2, Raum, $Out2> $chain<$R2, $Out2>(Then<$Out2, $R2> t) =>
      _RaumCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

