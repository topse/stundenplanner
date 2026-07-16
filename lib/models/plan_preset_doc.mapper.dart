// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
// ignore_for_file: type=lint
// ignore_for_file: invalid_use_of_protected_member
// ignore_for_file: unused_element, unnecessary_cast, override_on_non_overriding_member
// ignore_for_file: strict_raw_type, inference_failure_on_untyped_parameter

part of 'plan_preset_doc.dart';

class PresetConstraintMapper extends ClassMapperBase<PresetConstraint> {
  PresetConstraintMapper._();

  static PresetConstraintMapper? _instance;
  static PresetConstraintMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = PresetConstraintMapper._());
    }
    return _instance!;
  }

  @override
  final String id = 'PresetConstraint';

  static Map<String, dynamic> _$spec(PresetConstraint v) => v.spec;
  static const Field<PresetConstraint, Map<String, dynamic>> _f$spec = Field(
    'spec',
    _$spec,
  );
  static bool _$enabled(PresetConstraint v) => v.enabled;
  static const Field<PresetConstraint, bool> _f$enabled = Field(
    'enabled',
    _$enabled,
    opt: true,
    def: true,
  );

  @override
  final MappableFields<PresetConstraint> fields = const {
    #spec: _f$spec,
    #enabled: _f$enabled,
  };

  static PresetConstraint _instantiate(DecodingData data) {
    return PresetConstraint(
      spec: data.dec(_f$spec),
      enabled: data.dec(_f$enabled),
    );
  }

  @override
  final Function instantiate = _instantiate;

  static PresetConstraint fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<PresetConstraint>(map);
  }

  static PresetConstraint fromJson(String json) {
    return ensureInitialized().decodeJson<PresetConstraint>(json);
  }
}

mixin PresetConstraintMappable {
  String toJson() {
    return PresetConstraintMapper.ensureInitialized()
        .encodeJson<PresetConstraint>(this as PresetConstraint);
  }

  Map<String, dynamic> toMap() {
    return PresetConstraintMapper.ensureInitialized()
        .encodeMap<PresetConstraint>(this as PresetConstraint);
  }

  PresetConstraintCopyWith<PresetConstraint, PresetConstraint, PresetConstraint>
  get copyWith =>
      _PresetConstraintCopyWithImpl<PresetConstraint, PresetConstraint>(
        this as PresetConstraint,
        $identity,
        $identity,
      );
  @override
  String toString() {
    return PresetConstraintMapper.ensureInitialized().stringifyValue(
      this as PresetConstraint,
    );
  }

  @override
  bool operator ==(Object other) {
    return PresetConstraintMapper.ensureInitialized().equalsValue(
      this as PresetConstraint,
      other,
    );
  }

  @override
  int get hashCode {
    return PresetConstraintMapper.ensureInitialized().hashValue(
      this as PresetConstraint,
    );
  }
}

extension PresetConstraintValueCopy<$R, $Out>
    on ObjectCopyWith<$R, PresetConstraint, $Out> {
  PresetConstraintCopyWith<$R, PresetConstraint, $Out>
  get $asPresetConstraint =>
      $base.as((v, t, t2) => _PresetConstraintCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class PresetConstraintCopyWith<$R, $In extends PresetConstraint, $Out>
    implements ClassCopyWith<$R, $In, $Out> {
  MapCopyWith<$R, String, dynamic, ObjectCopyWith<$R, dynamic, dynamic>?>
  get spec;
  $R call({Map<String, dynamic>? spec, bool? enabled});
  PresetConstraintCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  );
}

class _PresetConstraintCopyWithImpl<$R, $Out>
    extends ClassCopyWithBase<$R, PresetConstraint, $Out>
    implements PresetConstraintCopyWith<$R, PresetConstraint, $Out> {
  _PresetConstraintCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<PresetConstraint> $mapper =
      PresetConstraintMapper.ensureInitialized();
  @override
  MapCopyWith<$R, String, dynamic, ObjectCopyWith<$R, dynamic, dynamic>?>
  get spec => MapCopyWith(
    $value.spec,
    (v, t) => ObjectCopyWith(v, $identity, t),
    (v) => call(spec: v),
  );
  @override
  $R call({Map<String, dynamic>? spec, bool? enabled}) => $apply(
    FieldCopyWithData({
      if (spec != null) #spec: spec,
      if (enabled != null) #enabled: enabled,
    }),
  );
  @override
  PresetConstraint $make(CopyWithData data) => PresetConstraint(
    spec: data.get(#spec, or: $value.spec),
    enabled: data.get(#enabled, or: $value.enabled),
  );

  @override
  PresetConstraintCopyWith<$R2, PresetConstraint, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  ) => _PresetConstraintCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

class PlanPresetDocMapper extends SubClassMapperBase<PlanPresetDoc> {
  PlanPresetDocMapper._();

  static PlanPresetDocMapper? _instance;
  static PlanPresetDocMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = PlanPresetDocMapper._());
      CouchDocumentBaseMapper.ensureInitialized().addSubMapper(_instance!);
      PresetConstraintMapper.ensureInitialized();
      AttachmentInfoMapper.ensureInitialized();
      RevisionsMapper.ensureInitialized();
      RevsInfoMapper.ensureInitialized();
    }
    return _instance!;
  }

  @override
  final String id = 'PlanPresetDoc';

  static String _$name(PlanPresetDoc v) => v.name;
  static const Field<PlanPresetDoc, String> _f$name = Field('name', _$name);
  static List<PresetConstraint> _$constraints(PlanPresetDoc v) => v.constraints;
  static const Field<PlanPresetDoc, List<PresetConstraint>> _f$constraints =
      Field('constraints', _$constraints, opt: true, def: const []);
  static List<String> _$klasseIds(PlanPresetDoc v) => v.klasseIds;
  static const Field<PlanPresetDoc, List<String>> _f$klasseIds = Field(
    'klasseIds',
    _$klasseIds,
    opt: true,
    def: const [],
  );
  static String _$mode(PlanPresetDoc v) => v.mode;
  static const Field<PlanPresetDoc, String> _f$mode = Field(
    'mode',
    _$mode,
    opt: true,
    def: 'replace',
  );
  static String? _$id(PlanPresetDoc v) => v.id;
  static const Field<PlanPresetDoc, String> _f$id = Field(
    'id',
    _$id,
    key: r'_id',
    opt: true,
  );
  static String? _$rev(PlanPresetDoc v) => v.rev;
  static const Field<PlanPresetDoc, String> _f$rev = Field(
    'rev',
    _$rev,
    key: r'_rev',
    opt: true,
  );
  static Map<String, AttachmentInfo>? _$attachments(PlanPresetDoc v) =>
      v.attachments;
  static const Field<PlanPresetDoc, Map<String, AttachmentInfo>>
  _f$attachments = Field(
    'attachments',
    _$attachments,
    key: r'_attachments',
    opt: true,
  );
  static Revisions? _$revisions(PlanPresetDoc v) => v.revisions;
  static const Field<PlanPresetDoc, Revisions> _f$revisions = Field(
    'revisions',
    _$revisions,
    key: r'_revisions',
    opt: true,
  );
  static List<RevsInfo>? _$revsInfo(PlanPresetDoc v) => v.revsInfo;
  static const Field<PlanPresetDoc, List<RevsInfo>> _f$revsInfo = Field(
    'revsInfo',
    _$revsInfo,
    key: r'_revs_info',
    opt: true,
  );
  static bool _$deleted(PlanPresetDoc v) => v.deleted;
  static const Field<PlanPresetDoc, bool> _f$deleted = Field(
    'deleted',
    _$deleted,
    key: r'_deleted',
    opt: true,
    def: false,
  );
  static Map<String, dynamic> _$unmappedProps(PlanPresetDoc v) =>
      v.unmappedProps;
  static const Field<PlanPresetDoc, Map<String, dynamic>> _f$unmappedProps =
      Field('unmappedProps', _$unmappedProps, opt: true, def: const {});

  @override
  final MappableFields<PlanPresetDoc> fields = const {
    #name: _f$name,
    #constraints: _f$constraints,
    #klasseIds: _f$klasseIds,
    #mode: _f$mode,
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
  final dynamic discriminatorValue = 'planPreset';
  @override
  late final ClassMapperBase superMapper =
      CouchDocumentBaseMapper.ensureInitialized();

  @override
  final MappingHook superHook = const ChainedHook([
    CouchDocumentBaseRawHook(),
    UnmappedPropertiesHook('unmappedProps'),
  ]);

  static PlanPresetDoc _instantiate(DecodingData data) {
    return PlanPresetDoc(
      name: data.dec(_f$name),
      constraints: data.dec(_f$constraints),
      klasseIds: data.dec(_f$klasseIds),
      mode: data.dec(_f$mode),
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

  static PlanPresetDoc fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<PlanPresetDoc>(map);
  }

  static PlanPresetDoc fromJson(String json) {
    return ensureInitialized().decodeJson<PlanPresetDoc>(json);
  }
}

mixin PlanPresetDocMappable {
  String toJson() {
    return PlanPresetDocMapper.ensureInitialized().encodeJson<PlanPresetDoc>(
      this as PlanPresetDoc,
    );
  }

  Map<String, dynamic> toMap() {
    return PlanPresetDocMapper.ensureInitialized().encodeMap<PlanPresetDoc>(
      this as PlanPresetDoc,
    );
  }

  PlanPresetDocCopyWith<PlanPresetDoc, PlanPresetDoc, PlanPresetDoc>
  get copyWith => _PlanPresetDocCopyWithImpl<PlanPresetDoc, PlanPresetDoc>(
    this as PlanPresetDoc,
    $identity,
    $identity,
  );
  @override
  String toString() {
    return PlanPresetDocMapper.ensureInitialized().stringifyValue(
      this as PlanPresetDoc,
    );
  }

  @override
  bool operator ==(Object other) {
    return PlanPresetDocMapper.ensureInitialized().equalsValue(
      this as PlanPresetDoc,
      other,
    );
  }

  @override
  int get hashCode {
    return PlanPresetDocMapper.ensureInitialized().hashValue(
      this as PlanPresetDoc,
    );
  }
}

extension PlanPresetDocValueCopy<$R, $Out>
    on ObjectCopyWith<$R, PlanPresetDoc, $Out> {
  PlanPresetDocCopyWith<$R, PlanPresetDoc, $Out> get $asPlanPresetDoc =>
      $base.as((v, t, t2) => _PlanPresetDocCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class PlanPresetDocCopyWith<$R, $In extends PlanPresetDoc, $Out>
    implements CouchDocumentBaseCopyWith<$R, $In, $Out> {
  ListCopyWith<
    $R,
    PresetConstraint,
    PresetConstraintCopyWith<$R, PresetConstraint, PresetConstraint>
  >
  get constraints;
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>> get klasseIds;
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
    List<PresetConstraint>? constraints,
    List<String>? klasseIds,
    String? mode,
    String? id,
    String? rev,
    Map<String, AttachmentInfo>? attachments,
    Revisions? revisions,
    List<RevsInfo>? revsInfo,
    bool? deleted,
    Map<String, dynamic>? unmappedProps,
  });
  PlanPresetDocCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(Then<$Out2, $R2> t);
}

class _PlanPresetDocCopyWithImpl<$R, $Out>
    extends ClassCopyWithBase<$R, PlanPresetDoc, $Out>
    implements PlanPresetDocCopyWith<$R, PlanPresetDoc, $Out> {
  _PlanPresetDocCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<PlanPresetDoc> $mapper =
      PlanPresetDocMapper.ensureInitialized();
  @override
  ListCopyWith<
    $R,
    PresetConstraint,
    PresetConstraintCopyWith<$R, PresetConstraint, PresetConstraint>
  >
  get constraints => ListCopyWith(
    $value.constraints,
    (v, t) => v.copyWith.$chain(t),
    (v) => call(constraints: v),
  );
  @override
  ListCopyWith<$R, String, ObjectCopyWith<$R, String, String>> get klasseIds =>
      ListCopyWith(
        $value.klasseIds,
        (v, t) => ObjectCopyWith(v, $identity, t),
        (v) => call(klasseIds: v),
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
    List<PresetConstraint>? constraints,
    List<String>? klasseIds,
    String? mode,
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
      if (constraints != null) #constraints: constraints,
      if (klasseIds != null) #klasseIds: klasseIds,
      if (mode != null) #mode: mode,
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
  PlanPresetDoc $make(CopyWithData data) => PlanPresetDoc(
    name: data.get(#name, or: $value.name),
    constraints: data.get(#constraints, or: $value.constraints),
    klasseIds: data.get(#klasseIds, or: $value.klasseIds),
    mode: data.get(#mode, or: $value.mode),
    id: data.get(#id, or: $value.id),
    rev: data.get(#rev, or: $value.rev),
    attachments: data.get(#attachments, or: $value.attachments),
    revisions: data.get(#revisions, or: $value.revisions),
    revsInfo: data.get(#revsInfo, or: $value.revsInfo),
    deleted: data.get(#deleted, or: $value.deleted),
    unmappedProps: data.get(#unmappedProps, or: $value.unmappedProps),
  );

  @override
  PlanPresetDocCopyWith<$R2, PlanPresetDoc, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  ) => _PlanPresetDocCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

