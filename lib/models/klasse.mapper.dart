// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
// ignore_for_file: type=lint
// ignore_for_file: invalid_use_of_protected_member
// ignore_for_file: unused_element, unnecessary_cast, override_on_non_overriding_member
// ignore_for_file: strict_raw_type, inference_failure_on_untyped_parameter

part of 'klasse.dart';

class KlasseMapper extends SubClassMapperBase<Klasse> {
  KlasseMapper._();

  static KlasseMapper? _instance;
  static KlasseMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = KlasseMapper._());
      CouchDocumentBaseMapper.ensureInitialized().addSubMapper(_instance!);
      AttachmentInfoMapper.ensureInitialized();
      RevisionsMapper.ensureInitialized();
      RevsInfoMapper.ensureInitialized();
    }
    return _instance!;
  }

  @override
  final String id = 'Klasse';

  static String _$name(Klasse v) => v.name;
  static const Field<Klasse, String> _f$name = Field('name', _$name);
  static int _$color(Klasse v) => v.color;
  static const Field<Klasse, int> _f$color = Field('color', _$color);
  static String? _$klassenRaumId(Klasse v) => v.klassenRaumId;
  static const Field<Klasse, String> _f$klassenRaumId = Field(
    'klassenRaumId',
    _$klassenRaumId,
    opt: true,
  );
  static double _$lehrerStundenFaktor(Klasse v) => v.lehrerStundenFaktor;
  static const Field<Klasse, double> _f$lehrerStundenFaktor = Field(
    'lehrerStundenFaktor',
    _$lehrerStundenFaktor,
    opt: true,
    def: 1.0,
  );
  static String? _$id(Klasse v) => v.id;
  static const Field<Klasse, String> _f$id = Field(
    'id',
    _$id,
    key: r'_id',
    opt: true,
  );
  static String? _$rev(Klasse v) => v.rev;
  static const Field<Klasse, String> _f$rev = Field(
    'rev',
    _$rev,
    key: r'_rev',
    opt: true,
  );
  static Map<String, AttachmentInfo>? _$attachments(Klasse v) => v.attachments;
  static const Field<Klasse, Map<String, AttachmentInfo>> _f$attachments =
      Field('attachments', _$attachments, key: r'_attachments', opt: true);
  static Revisions? _$revisions(Klasse v) => v.revisions;
  static const Field<Klasse, Revisions> _f$revisions = Field(
    'revisions',
    _$revisions,
    key: r'_revisions',
    opt: true,
  );
  static List<RevsInfo>? _$revsInfo(Klasse v) => v.revsInfo;
  static const Field<Klasse, List<RevsInfo>> _f$revsInfo = Field(
    'revsInfo',
    _$revsInfo,
    key: r'_revs_info',
    opt: true,
  );
  static bool _$deleted(Klasse v) => v.deleted;
  static const Field<Klasse, bool> _f$deleted = Field(
    'deleted',
    _$deleted,
    key: r'_deleted',
    opt: true,
    def: false,
  );
  static Map<String, dynamic> _$unmappedProps(Klasse v) => v.unmappedProps;
  static const Field<Klasse, Map<String, dynamic>> _f$unmappedProps = Field(
    'unmappedProps',
    _$unmappedProps,
    opt: true,
    def: const {},
  );

  @override
  final MappableFields<Klasse> fields = const {
    #name: _f$name,
    #color: _f$color,
    #klassenRaumId: _f$klassenRaumId,
    #lehrerStundenFaktor: _f$lehrerStundenFaktor,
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
  final dynamic discriminatorValue = 'klasse';
  @override
  late final ClassMapperBase superMapper =
      CouchDocumentBaseMapper.ensureInitialized();

  @override
  final MappingHook superHook = const ChainedHook([
    CouchDocumentBaseRawHook(),
    UnmappedPropertiesHook('unmappedProps'),
  ]);

  static Klasse _instantiate(DecodingData data) {
    return Klasse(
      name: data.dec(_f$name),
      color: data.dec(_f$color),
      klassenRaumId: data.dec(_f$klassenRaumId),
      lehrerStundenFaktor: data.dec(_f$lehrerStundenFaktor),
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

  static Klasse fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<Klasse>(map);
  }

  static Klasse fromJson(String json) {
    return ensureInitialized().decodeJson<Klasse>(json);
  }
}

mixin KlasseMappable {
  String toJson() {
    return KlasseMapper.ensureInitialized().encodeJson<Klasse>(this as Klasse);
  }

  Map<String, dynamic> toMap() {
    return KlasseMapper.ensureInitialized().encodeMap<Klasse>(this as Klasse);
  }

  KlasseCopyWith<Klasse, Klasse, Klasse> get copyWith =>
      _KlasseCopyWithImpl<Klasse, Klasse>(this as Klasse, $identity, $identity);
  @override
  String toString() {
    return KlasseMapper.ensureInitialized().stringifyValue(this as Klasse);
  }

  @override
  bool operator ==(Object other) {
    return KlasseMapper.ensureInitialized().equalsValue(this as Klasse, other);
  }

  @override
  int get hashCode {
    return KlasseMapper.ensureInitialized().hashValue(this as Klasse);
  }
}

extension KlasseValueCopy<$R, $Out> on ObjectCopyWith<$R, Klasse, $Out> {
  KlasseCopyWith<$R, Klasse, $Out> get $asKlasse =>
      $base.as((v, t, t2) => _KlasseCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class KlasseCopyWith<$R, $In extends Klasse, $Out>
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
    int? color,
    String? klassenRaumId,
    double? lehrerStundenFaktor,
    String? id,
    String? rev,
    Map<String, AttachmentInfo>? attachments,
    Revisions? revisions,
    List<RevsInfo>? revsInfo,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  });
  KlasseCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(Then<$Out2, $R2> t);
}

class _KlasseCopyWithImpl<$R, $Out> extends ClassCopyWithBase<$R, Klasse, $Out>
    implements KlasseCopyWith<$R, Klasse, $Out> {
  _KlasseCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<Klasse> $mapper = KlasseMapper.ensureInitialized();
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
    int? color,
    Object? klassenRaumId = $none,
    double? lehrerStundenFaktor,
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
      if (color != null) #color: color,
      if (klassenRaumId != $none) #klassenRaumId: klassenRaumId,
      if (lehrerStundenFaktor != null)
        #lehrerStundenFaktor: lehrerStundenFaktor,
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
  Klasse $make(CopyWithData data) => Klasse(
    name: data.get(#name, or: $value.name),
    color: data.get(#color, or: $value.color),
    klassenRaumId: data.get(#klassenRaumId, or: $value.klassenRaumId),
    lehrerStundenFaktor: data.get(
      #lehrerStundenFaktor,
      or: $value.lehrerStundenFaktor,
    ),
    id: data.get(#id, or: $value.id),
    rev: data.get(#rev, or: $value.rev),
    attachments: data.get(#attachments, or: $value.attachments),
    revisions: data.get(#revisions, or: $value.revisions),
    revsInfo: data.get(#revsInfo, or: $value.revsInfo),
    deleted: data.get(#deleted, or: $value.deleted),
    unmappedProps: data.get(#unmappedProps, or: $value.unmappedProps),
  );

  @override
  KlasseCopyWith<$R2, Klasse, $Out2> $chain<$R2, $Out2>(Then<$Out2, $R2> t) =>
      _KlasseCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

