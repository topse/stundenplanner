// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
// ignore_for_file: type=lint
// ignore_for_file: invalid_use_of_protected_member
// ignore_for_file: unused_element, unnecessary_cast, override_on_non_overriding_member
// ignore_for_file: strict_raw_type, inference_failure_on_untyped_parameter

part of 'fach.dart';

class FachMapper extends SubClassMapperBase<Fach> {
  FachMapper._();

  static FachMapper? _instance;
  static FachMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = FachMapper._());
      CouchDocumentBaseMapper.ensureInitialized().addSubMapper(_instance!);
      AttachmentInfoMapper.ensureInitialized();
      RevisionsMapper.ensureInitialized();
      RevsInfoMapper.ensureInitialized();
    }
    return _instance!;
  }

  @override
  final String id = 'Fach';

  static String _$name(Fach v) => v.name;
  static const Field<Fach, String> _f$name = Field('name', _$name);
  static String _$shortName(Fach v) => v.shortName;
  static const Field<Fach, String> _f$shortName = Field(
    'shortName',
    _$shortName,
  );
  static String? _$id(Fach v) => v.id;
  static const Field<Fach, String> _f$id = Field(
    'id',
    _$id,
    key: r'_id',
    opt: true,
  );
  static String? _$rev(Fach v) => v.rev;
  static const Field<Fach, String> _f$rev = Field(
    'rev',
    _$rev,
    key: r'_rev',
    opt: true,
  );
  static Map<String, AttachmentInfo>? _$attachments(Fach v) => v.attachments;
  static const Field<Fach, Map<String, AttachmentInfo>> _f$attachments = Field(
    'attachments',
    _$attachments,
    key: r'_attachments',
    opt: true,
  );
  static Revisions? _$revisions(Fach v) => v.revisions;
  static const Field<Fach, Revisions> _f$revisions = Field(
    'revisions',
    _$revisions,
    key: r'_revisions',
    opt: true,
  );
  static List<RevsInfo>? _$revsInfo(Fach v) => v.revsInfo;
  static const Field<Fach, List<RevsInfo>> _f$revsInfo = Field(
    'revsInfo',
    _$revsInfo,
    key: r'_revs_info',
    opt: true,
  );
  static bool _$deleted(Fach v) => v.deleted;
  static const Field<Fach, bool> _f$deleted = Field(
    'deleted',
    _$deleted,
    key: r'_deleted',
    opt: true,
    def: false,
  );
  static Map<String, dynamic> _$unmappedProps(Fach v) => v.unmappedProps;
  static const Field<Fach, Map<String, dynamic>> _f$unmappedProps = Field(
    'unmappedProps',
    _$unmappedProps,
    opt: true,
    def: const {},
  );

  @override
  final MappableFields<Fach> fields = const {
    #name: _f$name,
    #shortName: _f$shortName,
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
  final dynamic discriminatorValue = 'fach';
  @override
  late final ClassMapperBase superMapper =
      CouchDocumentBaseMapper.ensureInitialized();

  @override
  final MappingHook superHook = const ChainedHook([
    CouchDocumentBaseRawHook(),
    UnmappedPropertiesHook('unmappedProps'),
  ]);

  static Fach _instantiate(DecodingData data) {
    return Fach(
      name: data.dec(_f$name),
      shortName: data.dec(_f$shortName),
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

  static Fach fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<Fach>(map);
  }

  static Fach fromJson(String json) {
    return ensureInitialized().decodeJson<Fach>(json);
  }
}

mixin FachMappable {
  String toJson() {
    return FachMapper.ensureInitialized().encodeJson<Fach>(this as Fach);
  }

  Map<String, dynamic> toMap() {
    return FachMapper.ensureInitialized().encodeMap<Fach>(this as Fach);
  }

  FachCopyWith<Fach, Fach, Fach> get copyWith =>
      _FachCopyWithImpl<Fach, Fach>(this as Fach, $identity, $identity);
  @override
  String toString() {
    return FachMapper.ensureInitialized().stringifyValue(this as Fach);
  }

  @override
  bool operator ==(Object other) {
    return FachMapper.ensureInitialized().equalsValue(this as Fach, other);
  }

  @override
  int get hashCode {
    return FachMapper.ensureInitialized().hashValue(this as Fach);
  }
}

extension FachValueCopy<$R, $Out> on ObjectCopyWith<$R, Fach, $Out> {
  FachCopyWith<$R, Fach, $Out> get $asFach =>
      $base.as((v, t, t2) => _FachCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class FachCopyWith<$R, $In extends Fach, $Out>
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
    String? shortName,
    String? id,
    String? rev,
    Map<String, AttachmentInfo>? attachments,
    Revisions? revisions,
    List<RevsInfo>? revsInfo,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  });
  FachCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(Then<$Out2, $R2> t);
}

class _FachCopyWithImpl<$R, $Out> extends ClassCopyWithBase<$R, Fach, $Out>
    implements FachCopyWith<$R, Fach, $Out> {
  _FachCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<Fach> $mapper = FachMapper.ensureInitialized();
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
    String? shortName,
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
      if (shortName != null) #shortName: shortName,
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
  Fach $make(CopyWithData data) => Fach(
    name: data.get(#name, or: $value.name),
    shortName: data.get(#shortName, or: $value.shortName),
    id: data.get(#id, or: $value.id),
    rev: data.get(#rev, or: $value.rev),
    attachments: data.get(#attachments, or: $value.attachments),
    revisions: data.get(#revisions, or: $value.revisions),
    revsInfo: data.get(#revsInfo, or: $value.revsInfo),
    deleted: data.get(#deleted, or: $value.deleted),
    unmappedProps: data.get(#unmappedProps, or: $value.unmappedProps),
  );

  @override
  FachCopyWith<$R2, Fach, $Out2> $chain<$R2, $Out2>(Then<$Out2, $R2> t) =>
      _FachCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

