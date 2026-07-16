// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
// ignore_for_file: type=lint
// ignore_for_file: invalid_use_of_protected_member
// ignore_for_file: unused_element, unnecessary_cast, override_on_non_overriding_member
// ignore_for_file: strict_raw_type, inference_failure_on_untyped_parameter

part of 'lehrer.dart';

class LehrerMapper extends SubClassMapperBase<Lehrer> {
  LehrerMapper._();

  static LehrerMapper? _instance;
  static LehrerMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = LehrerMapper._());
      CouchDocumentBaseMapper.ensureInitialized().addSubMapper(_instance!);
      AttachmentInfoMapper.ensureInitialized();
      RevisionsMapper.ensureInitialized();
      RevsInfoMapper.ensureInitialized();
    }
    return _instance!;
  }

  @override
  final String id = 'Lehrer';

  static String _$name(Lehrer v) => v.name;
  static const Field<Lehrer, String> _f$name = Field('name', _$name);
  static String _$vorname(Lehrer v) => v.vorname;
  static const Field<Lehrer, String> _f$vorname = Field(
    'vorname',
    _$vorname,
    opt: true,
    def: '',
  );
  static String _$shortName(Lehrer v) => v.shortName;
  static const Field<Lehrer, String> _f$shortName = Field(
    'shortName',
    _$shortName,
  );
  static int _$color(Lehrer v) => v.color;
  static const Field<Lehrer, int> _f$color = Field('color', _$color);
  static double _$weeklyHours(Lehrer v) => v.weeklyHours;
  static const Field<Lehrer, double> _f$weeklyHours = Field(
    'weeklyHours',
    _$weeklyHours,
  );
  static List<String> _$fachIds(Lehrer v) => v.fachIds;
  static const Field<Lehrer, List<String>> _f$fachIds = Field(
    'fachIds',
    _$fachIds,
    opt: true,
    def: const [],
  );
  static String? _$id(Lehrer v) => v.id;
  static const Field<Lehrer, String> _f$id = Field(
    'id',
    _$id,
    key: r'_id',
    opt: true,
  );
  static String? _$rev(Lehrer v) => v.rev;
  static const Field<Lehrer, String> _f$rev = Field(
    'rev',
    _$rev,
    key: r'_rev',
    opt: true,
  );
  static Map<String, AttachmentInfo>? _$attachments(Lehrer v) => v.attachments;
  static const Field<Lehrer, Map<String, AttachmentInfo>> _f$attachments =
      Field('attachments', _$attachments, key: r'_attachments', opt: true);
  static Revisions? _$revisions(Lehrer v) => v.revisions;
  static const Field<Lehrer, Revisions> _f$revisions = Field(
    'revisions',
    _$revisions,
    key: r'_revisions',
    opt: true,
  );
  static List<RevsInfo>? _$revsInfo(Lehrer v) => v.revsInfo;
  static const Field<Lehrer, List<RevsInfo>> _f$revsInfo = Field(
    'revsInfo',
    _$revsInfo,
    key: r'_revs_info',
    opt: true,
  );
  static bool _$deleted(Lehrer v) => v.deleted;
  static const Field<Lehrer, bool> _f$deleted = Field(
    'deleted',
    _$deleted,
    key: r'_deleted',
    opt: true,
    def: false,
  );
  static Map<String, dynamic> _$unmappedProps(Lehrer v) => v.unmappedProps;
  static const Field<Lehrer, Map<String, dynamic>> _f$unmappedProps = Field(
    'unmappedProps',
    _$unmappedProps,
    opt: true,
    def: const {},
  );

  @override
  final MappableFields<Lehrer> fields = const {
    #name: _f$name,
    #vorname: _f$vorname,
    #shortName: _f$shortName,
    #color: _f$color,
    #weeklyHours: _f$weeklyHours,
    #fachIds: _f$fachIds,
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
  final dynamic discriminatorValue = 'lehrer';
  @override
  late final ClassMapperBase superMapper =
      CouchDocumentBaseMapper.ensureInitialized();

  @override
  final MappingHook superHook = const ChainedHook([
    CouchDocumentBaseRawHook(),
    UnmappedPropertiesHook('unmappedProps'),
  ]);

  static Lehrer _instantiate(DecodingData data) {
    return Lehrer(
      name: data.dec(_f$name),
      vorname: data.dec(_f$vorname),
      shortName: data.dec(_f$shortName),
      color: data.dec(_f$color),
      weeklyHours: data.dec(_f$weeklyHours),
      fachIds: data.dec(_f$fachIds),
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

  static Lehrer fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<Lehrer>(map);
  }

  static Lehrer fromJson(String json) {
    return ensureInitialized().decodeJson<Lehrer>(json);
  }
}

mixin LehrerMappable {
  String toJson() {
    return LehrerMapper.ensureInitialized().encodeJson<Lehrer>(this as Lehrer);
  }

  Map<String, dynamic> toMap() {
    return LehrerMapper.ensureInitialized().encodeMap<Lehrer>(this as Lehrer);
  }

  LehrerCopyWith<Lehrer, Lehrer, Lehrer> get copyWith =>
      _LehrerCopyWithImpl<Lehrer, Lehrer>(this as Lehrer, $identity, $identity);
  @override
  String toString() {
    return LehrerMapper.ensureInitialized().stringifyValue(this as Lehrer);
  }

  @override
  bool operator ==(Object other) {
    return LehrerMapper.ensureInitialized().equalsValue(this as Lehrer, other);
  }

  @override
  int get hashCode {
    return LehrerMapper.ensureInitialized().hashValue(this as Lehrer);
  }
}

extension LehrerValueCopy<$R, $Out> on ObjectCopyWith<$R, Lehrer, $Out> {
  LehrerCopyWith<$R, Lehrer, $Out> get $asLehrer =>
      $base.as((v, t, t2) => _LehrerCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class LehrerCopyWith<$R, $In extends Lehrer, $Out>
    implements CouchDocumentBaseCopyWith<$R, $In, $Out> {
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>> get fachIds;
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
    String? vorname,
    String? shortName,
    int? color,
    double? weeklyHours,
    List<String>? fachIds,
    String? id,
    String? rev,
    Map<String, AttachmentInfo>? attachments,
    Revisions? revisions,
    List<RevsInfo>? revsInfo,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  });
  LehrerCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(Then<$Out2, $R2> t);
}

class _LehrerCopyWithImpl<$R, $Out> extends ClassCopyWithBase<$R, Lehrer, $Out>
    implements LehrerCopyWith<$R, Lehrer, $Out> {
  _LehrerCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<Lehrer> $mapper = LehrerMapper.ensureInitialized();
  @override
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>> get fachIds =>
      ListCopyWith(
        $value.fachIds,
        (v, t) => ObjectCopyWith(v, $identity, t),
        (v) => call(fachIds: v),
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
    String? name,
    String? vorname,
    String? shortName,
    int? color,
    double? weeklyHours,
    List<String>? fachIds,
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
      if (vorname != null) #vorname: vorname,
      if (shortName != null) #shortName: shortName,
      if (color != null) #color: color,
      if (weeklyHours != null) #weeklyHours: weeklyHours,
      if (fachIds != null) #fachIds: fachIds,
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
  Lehrer $make(CopyWithData data) => Lehrer(
    name: data.get(#name, or: $value.name),
    vorname: data.get(#vorname, or: $value.vorname),
    shortName: data.get(#shortName, or: $value.shortName),
    color: data.get(#color, or: $value.color),
    weeklyHours: data.get(#weeklyHours, or: $value.weeklyHours),
    fachIds: data.get(#fachIds, or: $value.fachIds),
    id: data.get(#id, or: $value.id),
    rev: data.get(#rev, or: $value.rev),
    attachments: data.get(#attachments, or: $value.attachments),
    revisions: data.get(#revisions, or: $value.revisions),
    revsInfo: data.get(#revsInfo, or: $value.revsInfo),
    deleted: data.get(#deleted, or: $value.deleted),
    unmappedProps: data.get(#unmappedProps, or: $value.unmappedProps),
  );

  @override
  LehrerCopyWith<$R2, Lehrer, $Out2> $chain<$R2, $Out2>(Then<$Out2, $R2> t) =>
      _LehrerCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

