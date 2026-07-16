// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
// ignore_for_file: type=lint
// ignore_for_file: invalid_use_of_protected_member
// ignore_for_file: unused_element, unnecessary_cast, override_on_non_overriding_member
// ignore_for_file: strict_raw_type, inference_failure_on_untyped_parameter

part of 'stunde.dart';

class StundeMapper extends SubClassMapperBase<Stunde> {
  StundeMapper._();

  static StundeMapper? _instance;
  static StundeMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = StundeMapper._());
      CouchDocumentBaseMapper.ensureInitialized().addSubMapper(_instance!);
      AttachmentInfoMapper.ensureInitialized();
      RevisionsMapper.ensureInitialized();
      RevsInfoMapper.ensureInitialized();
    }
    return _instance!;
  }

  @override
  final String id = 'Stunde';

  static String _$klasseId(Stunde v) => v.klasseId;
  static const Field<Stunde, String> _f$klasseId = Field(
    'klasseId',
    _$klasseId,
  );
  static int _$day(Stunde v) => v.day;
  static const Field<Stunde, int> _f$day = Field('day', _$day);
  static int _$slot(Stunde v) => v.slot;
  static const Field<Stunde, int> _f$slot = Field('slot', _$slot);
  static String _$teacherId(Stunde v) => v.teacherId;
  static const Field<Stunde, String> _f$teacherId = Field(
    'teacherId',
    _$teacherId,
  );
  static String? _$fachId(Stunde v) => v.fachId;
  static const Field<Stunde, String> _f$fachId = Field(
    'fachId',
    _$fachId,
    opt: true,
  );
  static String? _$couplingGroupId(Stunde v) => v.couplingGroupId;
  static const Field<Stunde, String> _f$couplingGroupId = Field(
    'couplingGroupId',
    _$couplingGroupId,
    opt: true,
  );
  static String? _$raumId(Stunde v) => v.raumId;
  static const Field<Stunde, String> _f$raumId = Field(
    'raumId',
    _$raumId,
    opt: true,
  );
  static List<String> _$attributeIds(Stunde v) => v.attributeIds;
  static const Field<Stunde, List<String>> _f$attributeIds = Field(
    'attributeIds',
    _$attributeIds,
    opt: true,
    def: const [],
  );
  static bool _$highlighted(Stunde v) => v.highlighted;
  static const Field<Stunde, bool> _f$highlighted = Field(
    'highlighted',
    _$highlighted,
    opt: true,
    def: false,
  );
  static bool _$fixed(Stunde v) => v.fixed;
  static const Field<Stunde, bool> _f$fixed = Field(
    'fixed',
    _$fixed,
    opt: true,
    def: false,
  );
  static String? _$id(Stunde v) => v.id;
  static const Field<Stunde, String> _f$id = Field(
    'id',
    _$id,
    key: r'_id',
    opt: true,
  );
  static String? _$rev(Stunde v) => v.rev;
  static const Field<Stunde, String> _f$rev = Field(
    'rev',
    _$rev,
    key: r'_rev',
    opt: true,
  );
  static Map<String, AttachmentInfo>? _$attachments(Stunde v) => v.attachments;
  static const Field<Stunde, Map<String, AttachmentInfo>> _f$attachments =
      Field('attachments', _$attachments, key: r'_attachments', opt: true);
  static Revisions? _$revisions(Stunde v) => v.revisions;
  static const Field<Stunde, Revisions> _f$revisions = Field(
    'revisions',
    _$revisions,
    key: r'_revisions',
    opt: true,
  );
  static List<RevsInfo>? _$revsInfo(Stunde v) => v.revsInfo;
  static const Field<Stunde, List<RevsInfo>> _f$revsInfo = Field(
    'revsInfo',
    _$revsInfo,
    key: r'_revs_info',
    opt: true,
  );
  static bool _$deleted(Stunde v) => v.deleted;
  static const Field<Stunde, bool> _f$deleted = Field(
    'deleted',
    _$deleted,
    key: r'_deleted',
    opt: true,
    def: false,
  );
  static Map<String, dynamic> _$unmappedProps(Stunde v) => v.unmappedProps;
  static const Field<Stunde, Map<String, dynamic>> _f$unmappedProps = Field(
    'unmappedProps',
    _$unmappedProps,
    opt: true,
    def: const {},
  );

  @override
  final MappableFields<Stunde> fields = const {
    #klasseId: _f$klasseId,
    #day: _f$day,
    #slot: _f$slot,
    #teacherId: _f$teacherId,
    #fachId: _f$fachId,
    #couplingGroupId: _f$couplingGroupId,
    #raumId: _f$raumId,
    #attributeIds: _f$attributeIds,
    #highlighted: _f$highlighted,
    #fixed: _f$fixed,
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
  final dynamic discriminatorValue = 'stunde';
  @override
  late final ClassMapperBase superMapper =
      CouchDocumentBaseMapper.ensureInitialized();

  @override
  final MappingHook superHook = const ChainedHook([
    CouchDocumentBaseRawHook(),
    UnmappedPropertiesHook('unmappedProps'),
  ]);

  static Stunde _instantiate(DecodingData data) {
    return Stunde(
      klasseId: data.dec(_f$klasseId),
      day: data.dec(_f$day),
      slot: data.dec(_f$slot),
      teacherId: data.dec(_f$teacherId),
      fachId: data.dec(_f$fachId),
      couplingGroupId: data.dec(_f$couplingGroupId),
      raumId: data.dec(_f$raumId),
      attributeIds: data.dec(_f$attributeIds),
      highlighted: data.dec(_f$highlighted),
      fixed: data.dec(_f$fixed),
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

  static Stunde fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<Stunde>(map);
  }

  static Stunde fromJson(String json) {
    return ensureInitialized().decodeJson<Stunde>(json);
  }
}

mixin StundeMappable {
  String toJson() {
    return StundeMapper.ensureInitialized().encodeJson<Stunde>(this as Stunde);
  }

  Map<String, dynamic> toMap() {
    return StundeMapper.ensureInitialized().encodeMap<Stunde>(this as Stunde);
  }

  StundeCopyWith<Stunde, Stunde, Stunde> get copyWith =>
      _StundeCopyWithImpl<Stunde, Stunde>(this as Stunde, $identity, $identity);
  @override
  String toString() {
    return StundeMapper.ensureInitialized().stringifyValue(this as Stunde);
  }

  @override
  bool operator ==(Object other) {
    return StundeMapper.ensureInitialized().equalsValue(this as Stunde, other);
  }

  @override
  int get hashCode {
    return StundeMapper.ensureInitialized().hashValue(this as Stunde);
  }
}

extension StundeValueCopy<$R, $Out> on ObjectCopyWith<$R, Stunde, $Out> {
  StundeCopyWith<$R, Stunde, $Out> get $asStunde =>
      $base.as((v, t, t2) => _StundeCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class StundeCopyWith<$R, $In extends Stunde, $Out>
    implements CouchDocumentBaseCopyWith<$R, $In, $Out> {
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>> get attributeIds;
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
    int? day,
    int? slot,
    String? teacherId,
    String? fachId,
    String? couplingGroupId,
    String? raumId,
    List<String>? attributeIds,
    bool? highlighted,
    bool? fixed,
    String? id,
    String? rev,
    Map<String, AttachmentInfo>? attachments,
    Revisions? revisions,
    List<RevsInfo>? revsInfo,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  });
  StundeCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(Then<$Out2, $R2> t);
}

class _StundeCopyWithImpl<$R, $Out> extends ClassCopyWithBase<$R, Stunde, $Out>
    implements StundeCopyWith<$R, Stunde, $Out> {
  _StundeCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<Stunde> $mapper = StundeMapper.ensureInitialized();
  @override
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>>
  get attributeIds => ListCopyWith(
    $value.attributeIds,
    (v, t) => ObjectCopyWith(v, $identity, t),
    (v) => call(attributeIds: v),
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
    int? day,
    int? slot,
    String? teacherId,
    Object? fachId = $none,
    Object? couplingGroupId = $none,
    Object? raumId = $none,
    List<String>? attributeIds,
    bool? highlighted,
    bool? fixed,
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
      if (day != null) #day: day,
      if (slot != null) #slot: slot,
      if (teacherId != null) #teacherId: teacherId,
      if (fachId != $none) #fachId: fachId,
      if (couplingGroupId != $none) #couplingGroupId: couplingGroupId,
      if (raumId != $none) #raumId: raumId,
      if (attributeIds != null) #attributeIds: attributeIds,
      if (highlighted != null) #highlighted: highlighted,
      if (fixed != null) #fixed: fixed,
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
  Stunde $make(CopyWithData data) => Stunde(
    klasseId: data.get(#klasseId, or: $value.klasseId),
    day: data.get(#day, or: $value.day),
    slot: data.get(#slot, or: $value.slot),
    teacherId: data.get(#teacherId, or: $value.teacherId),
    fachId: data.get(#fachId, or: $value.fachId),
    couplingGroupId: data.get(#couplingGroupId, or: $value.couplingGroupId),
    raumId: data.get(#raumId, or: $value.raumId),
    attributeIds: data.get(#attributeIds, or: $value.attributeIds),
    highlighted: data.get(#highlighted, or: $value.highlighted),
    fixed: data.get(#fixed, or: $value.fixed),
    id: data.get(#id, or: $value.id),
    rev: data.get(#rev, or: $value.rev),
    attachments: data.get(#attachments, or: $value.attachments),
    revisions: data.get(#revisions, or: $value.revisions),
    revsInfo: data.get(#revsInfo, or: $value.revsInfo),
    deleted: data.get(#deleted, or: $value.deleted),
    unmappedProps: data.get(#unmappedProps, or: $value.unmappedProps),
  );

  @override
  StundeCopyWith<$R2, Stunde, $Out2> $chain<$R2, $Out2>(Then<$Out2, $R2> t) =>
      _StundeCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

