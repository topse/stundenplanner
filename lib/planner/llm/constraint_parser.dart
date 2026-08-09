import 'constraint_spec.dart';

/// Outcome of validating a model's emitted constraint list against the closed
/// vocabulary (CLAUDE.md §"Automatic plan generation" call-site 1, §4.3 point 4).
///
/// Nothing is silently dropped: an item the model emitted is either a valid
/// [ConstraintSpec], or it lands in [unsupported] (off-vocabulary / malformed)
/// or [unresolved] (well-formed but references an unknown entity id). The
/// confirmation UI surfaces both lists as "couldn't interpret: …" so the planner
/// always sees what was ignored.
class ConstraintParseResult {
  ConstraintParseResult({
    required this.specs,
    required this.unsupported,
    required this.unresolved,
    this.ambiguous = const [],
  });

  final List<ConstraintSpec> specs;
  final List<String> unsupported;
  final List<String> unresolved;

  /// Names that matched **more than one** entity (e.g. two teachers "SA") — the
  /// pipeline never guesses; the confirmation UI asks the user which one. Empty
  /// for the parser itself (it collapses ambiguity to `unresolved`); only the
  /// [ConstraintTranslator] pipeline populates it.
  final List<AmbiguousName> ambiguous;

  bool get hasRejections =>
      unsupported.isNotEmpty || unresolved.isNotEmpty || ambiguous.isNotEmpty;
}

/// A model-emitted name that resolves to several catalog entities — surfaced so
/// the user can disambiguate instead of the system silently picking one.
class AmbiguousName {
  const AmbiguousName({required this.name, required this.candidateIds});

  /// What the planner wrote, e.g. "SA" or "Müller".
  final String name;

  /// The entity ids it could mean (≥2).
  final List<String> candidateIds;
}

/// Parse + validate a model's `constraints` array into typed [ConstraintSpec]s.
///
/// [json] is the decoded list the model returned. Each entry must be a JSON
/// object with a `type` from [ConstraintSpec.allTypes] and the parameters that
/// type requires; ids are checked against [catalog]. This is the trusted gate
/// that makes even a weak local model safe — an off-vocabulary or hallucinated
/// constraint cannot reach the solver.
ConstraintParseResult parseConstraintSpecs(
  List<dynamic> json,
  EntityCatalog catalog,
) {
  final specs = <ConstraintSpec>[];
  final unsupported = <String>[];
  final unresolved = <String>[];

  void resourceOrUnresolved(String id, void Function() ok) {
    if (catalog.hasResource(id)) {
      ok();
    } else {
      unresolved.add('Unbekannte Lehrkraft/Klasse: $id');
    }
  }

  // Entity fields accept an id or a unique display name (weak local models
  // emit the name despite the prompt — see EntityCatalog.resolveResource).
  // An unresolvable value passes through unchanged so the unresolved message
  // names what the model actually said.
  //
  // Weak models also express "for all" by *filling* the field with a wildcard
  // ("*", "all", "alle") instead of omitting it. Normalise those to absent so
  // the "field absent = every teacher/class" default applies. Sound in both
  // directions: for an optional-scope field absent → all (intended); for a
  // required field absent → the per-type guard rejects it as unsupported, so a
  // wildcard can never silently broaden a hard per-resource rule.
  const allSentinels = {'*', 'all', 'alle', 'any'};
  String? entity(Object? v, String? Function(String) resolve) {
    final s = _str(v);
    if (s == null || allSentinels.contains(s.trim().toLowerCase())) return null;
    return resolve(s) ?? s;
  }

  String? resourceOf(Object? v) => entity(v, catalog.resolveResource);
  String? classOf(Object? v) => entity(v, catalog.resolveClass);
  String? blueprintOf(Object? v) => entity(v, catalog.resolveBlueprint);
  String? roomOf(Object? v) => entity(v, catalog.resolveRoom);
  String? fachOf(Object? v) => entity(v, catalog.resolveFach);

  // Day/slot coordinates are checked against the grid the catalog carries
  // (no-ops when the dims are unknown) — a rule naming slot 12 on a 10-slot
  // grid is a model error, not a valid-but-idle filter.
  bool daysOk(Iterable<int> days) => days.every(catalog.dayInRange);
  bool slotsOk(Iterable<int> slots) => slots.every(catalog.slotInRange);
  void outOfRange(Object type, Map map) =>
      unsupported.add('Tag oder Stunde außerhalb des Zeitrasters bei $type: $map');

  // Resources that appear in a slots-bearing forbidSlot anywhere in this batch.
  // A days-only forbidSlot for such a resource is the day-half of a *split*
  // partial-day rule (the model emitted days and slots as separate objects),
  // NOT a whole-day absence — so it must not be promoted to dayOff below.
  final forbidSlotResourcesWithSlots = <String>{
    for (final raw in json)
      if (raw is Map && raw['type'] == ConstraintSpec.forbidSlot)
        if (_ints(raw['slots']) case final s? when s.isNotEmpty)
          ?resourceOf(raw['resource']),
  };

  for (final raw in json) {
    if (raw is! Map) {
      unsupported.add('Kein Objekt: $raw');
      continue;
    }
    final map = raw;
    final type = map['type'];

    // The Hart/Weich flag applies to the domain-filter rules; hard-only and
    // soft-only types ignore it.
    final soft = map['soft'] == true;
    final weight = _int(map['weight']) ?? 1;

    switch (type) {
      case ConstraintSpec.forbidSlot:
        final resource = resourceOf(map['resource']);
        final slots = _ints(map['slots']);
        final days = map.containsKey('days') ? _ints(map['days']) : const <int>[];
        if (resource == null || days == null) {
          unsupported.add('Ungültiges $type: $map');
          break;
        }
        // A forbidSlot naming days but no slots means "not on those days at
        // all" — the whole-day form. Weak models emit this (dropping `slots`)
        // when they mean dayOff; recover it as one dayOff per named day rather
        // than rejecting a clearly-intended rule. Requires explicit days: a
        // forbidSlot with neither days nor slots stays meaningless → unsupported.
        // BUT skip the promotion when this resource also has a slots-bearing
        // forbidSlot — then the days-only entry is the day-half of a split
        // partial-day rule, and turning it into a whole-day dayOff would wrongly
        // block the entire day (§⚑ data consistency).
        if ((slots == null || slots.isEmpty) &&
            days.isNotEmpty &&
            !forbidSlotResourcesWithSlots.contains(resource)) {
          if (!daysOk(days)) {
            outOfRange(type, map);
            break;
          }
          resourceOrUnresolved(resource, () {
            for (final d in days.toSet()) {
              specs.add(DayOffSpec(
                  resourceId: resource, day: d, soft: soft, weight: weight));
            }
          });
          break;
        }
        if (slots == null || slots.isEmpty) {
          unsupported.add('Ungültiges $type: $map');
          break;
        }
        if (!slotsOk(slots) || !daysOk(days)) {
          outOfRange(type, map);
          break;
        }
        resourceOrUnresolved(resource, () {
          specs.add(ForbidSlotSpec(
            resourceId: resource,
            slots: slots.toSet(),
            days: (map['days'] == null) ? null : days.toSet(),
            soft: soft,
            weight: weight,
          ));
        });

      case ConstraintSpec.dayOff:
        final resource = resourceOf(map['resource']);
        final day = _int(map['day']);
        if (resource == null || day == null) {
          unsupported.add('Ungültiges $type: $map');
          break;
        }
        if (!daysOk([day])) {
          outOfRange(type, map);
          break;
        }
        resourceOrUnresolved(
            resource,
            () => specs.add(
                DayOffSpec(resourceId: resource, day: day, soft: soft, weight: weight)));

      case ConstraintSpec.maxPerDay:
        final resource = resourceOf(map['resource']);
        final max = _int(map['max']);
        if (resource == null || max == null || max < 0) {
          unsupported.add('Ungültiges $type: $map');
          break;
        }
        resourceOrUnresolved(
            resource,
            () => specs.add(MaxPerDaySpec(
                resourceId: resource, max: max, soft: soft, weight: weight)));

      case ConstraintSpec.noGaps:
        // `class` absent → every class (the school-wide form).
        final klasse = classOf(map['class']);
        if (klasse != null && !catalog.hasClass(klasse)) {
          unresolved.add('Unbekannte Klasse: $klasse');
        } else {
          specs.add(NoGapsSpec(classId: klasse));
        }

      case ConstraintSpec.startsAtFirstSlot:
        final klasse = classOf(map['class']);
        if (klasse != null && !catalog.hasClass(klasse)) {
          unresolved.add('Unbekannte Klasse: $klasse');
        } else {
          final except = <String>{
            for (final e in _strs(map['except'])) ?catalog.resolveClass(e),
          };
          specs.add(StartsAtFirstSlotSpec(classId: klasse, exceptClassIds: except));
        }

      case ConstraintSpec.onlyDays:
        final resource = resourceOf(map['resource']);
        final days = _ints(map['days']);
        if (resource == null || days == null || days.isEmpty) {
          unsupported.add('Ungültiges $type: $map');
          break;
        }
        if (!daysOk(days)) {
          outOfRange(type, map);
          break;
        }
        resourceOrUnresolved(
            resource,
            () => specs.add(OnlyDaysSpec(
                resourceId: resource, days: days.toSet(), soft: soft, weight: weight)));

      case ConstraintSpec.latestSlot:
        // `resource` absent → whole school (every teacher and every class).
        final resource = resourceOf(map['resource']);
        final latest = _int(map['latestSlot']);
        final days = map.containsKey('days') ? _ints(map['days']) : const <int>[];
        if (latest == null || latest < 0 || days == null) {
          unsupported.add('Ungültiges $type: $map');
          break;
        }
        if (!slotsOk([latest]) || !daysOk(days)) {
          outOfRange(type, map);
          break;
        }
        void addLatest() => specs.add(LatestSlotSpec(
              resourceId: resource,
              latestSlot: latest,
              days: map['days'] == null ? null : days.toSet(),
              soft: soft,
              weight: weight,
            ));
        if (resource == null) {
          addLatest();
        } else {
          resourceOrUnresolved(resource, addLatest);
        }

      case ConstraintSpec.earliestSlot:
        // `resource` absent → whole school (every teacher and every class).
        final resource = resourceOf(map['resource']);
        final earliest = _int(map['earliestSlot']);
        final days = map.containsKey('days') ? _ints(map['days']) : const <int>[];
        if (earliest == null || earliest < 0 || days == null) {
          unsupported.add('Ungültiges $type: $map');
          break;
        }
        if (!slotsOk([earliest]) || !daysOk(days)) {
          outOfRange(type, map);
          break;
        }
        void addEarliest() => specs.add(EarliestSlotSpec(
              resourceId: resource,
              earliestSlot: earliest,
              days: map['days'] == null ? null : days.toSet(),
              soft: soft,
              weight: weight,
            ));
        if (resource == null) {
          addEarliest();
        } else {
          resourceOrUnresolved(resource, addEarliest);
        }

      case ConstraintSpec.roomAvailability:
        // Accept the room id under `resource` too — weak models reuse the
        // resource field name here despite the prompt saying `room`.
        final room = roomOf(map['room'] ?? map['resource']);
        final days = _ints(map['days']);
        final slots = _ints(map['slots']);
        if (room == null ||
            days == null ||
            days.isEmpty ||
            slots == null ||
            slots.isEmpty) {
          unsupported.add('Ungültiges $type: $map');
          break;
        }
        if (!daysOk(days) || !slotsOk(slots)) {
          outOfRange(type, map);
          break;
        }
        if (catalog.hasRoom(room)) {
          specs.add(RoomAvailabilitySpec(
              roomId: room,
              days: days.toSet(),
              slots: slots.toSet(),
              soft: soft,
              weight: weight));
        } else {
          unresolved.add('Unbekannter Raum: $room');
        }

      case ConstraintSpec.doppelstunden:
        // `blueprint` absent → all blueprints (the school-wide default).
        final blueprint = blueprintOf(map['blueprint']);
        if (blueprint != null && !catalog.hasBlueprint(blueprint)) {
          unresolved.add('Unbekannte Vorplanung: $blueprint');
        } else {
          specs.add(DoppelstundenSpec(blueprintId: blueprint));
        }

      case ConstraintSpec.minPerDay:
        // `class` absent → every class (the school-wide form).
        final klasse = classOf(map['class']);
        final min = _int(map['min']);
        if (min == null || min < 1) {
          unsupported.add('Ungültiges $type: $map');
          break;
        }
        // min lessons on a day can't exceed the day's slot count.
        if (!slotsOk([min - 1])) {
          outOfRange(type, map);
          break;
        }
        if (klasse != null && !catalog.hasClass(klasse)) {
          unresolved.add('Unbekannte Klasse: $klasse');
        } else {
          specs.add(MinPerDaySpec(classId: klasse, min: min));
        }

      case ConstraintSpec.block:
        final mode = switch (map['mode']) {
          'all' => BlockMode.all,
          'count' => BlockMode.count,
          'blocks' => BlockMode.blocks,
          _ => null,
        };
        final count = _int(map['count']);
        // count/blocks need a run length ≥ 2; a size-1 "block" is meaningless.
        if (mode == null ||
            ((mode == BlockMode.count || mode == BlockMode.blocks) &&
                (count == null || count < 2))) {
          unsupported.add('Ungültiges $type: $map');
          break;
        }
        final klasse = classOf(map['class']);
        final fach = fachOf(map['fach']);
        final teacherRaw = _strs(map['teachers']);
        final teachers = <String>{};
        for (final t in teacherRaw) {
          final id = entity(t, catalog.resolveResource) ?? t;
          if (catalog.hasResource(id)) {
            teachers.add(id);
          } else {
            unresolved.add('Unbekannte Lehrkraft: $id');
          }
        }
        // Need at least one resolvable scope dimension. When the model named a
        // scope but nothing resolved, the unresolved list already carries it;
        // only a genuinely empty scope is "unsupported".
        if (klasse == null && teachers.isEmpty && fach == null) {
          if (teacherRaw.isEmpty && map['class'] == null && map['fach'] == null) {
            unsupported.add('Ungültiges $type (kein Bezug): $map');
          }
          break;
        }
        if (klasse != null && !catalog.hasClass(klasse)) {
          unresolved.add('Unbekannte Klasse: $klasse');
          break;
        }
        if (fach != null && !catalog.hasFach(fach)) {
          unresolved.add('Unbekanntes Fach: $fach');
          break;
        }
        specs.add(BlockSpec(
          classId: klasse,
          teacherIds: teachers,
          fachId: fach,
          mode: mode,
          count: mode == BlockMode.all ? null : count,
          soft: soft,
          weight: weight,
        ));

      case ConstraintSpec.maxGapsPerDay:
        // `resource` absent → every teacher (the school-wide form).
        final resource = resourceOf(map['resource']);
        final maxGaps = _int(map['maxGaps']);
        if (maxGaps == null || maxGaps < 0) {
          unsupported.add('Ungültiges $type: $map');
          break;
        }
        if (resource != null && !catalog.hasResource(resource)) {
          unresolved.add('Unbekannte Lehrkraft/Klasse: $resource');
        } else {
          specs.add(MaxGapsPerDaySpec(resourceId: resource, maxGaps: maxGaps));
        }

      case ConstraintSpec.consecutive:
        final blueprint = blueprintOf(map['blueprint']);
        final count = _int(map['count']);
        if (blueprint == null || count == null || count < 2) {
          unsupported.add('Ungültiges $type: $map');
          break;
        }
        if (catalog.hasBlueprint(blueprint)) {
          specs.add(ConsecutiveSpec(blueprintId: blueprint, count: count));
        } else {
          unresolved.add('Unbekannte Vorplanung: $blueprint');
        }

      case ConstraintSpec.preferEarlySlots:
        // Absent OR empty ("") class/teacher → the global form (for all). Weak
        // models emit class:"" instead of omitting the field; _str maps "" to
        // null, so an empty value is treated as absent, not as unresolvable.
        final klasse = classOf(map['class']);
        final teacher = resourceOf(map['teacher']);
        final weight = _int(map['weight']) ?? 1;
        if (weight < 1) {
          unsupported.add('Ungültiges $type: $map');
          break;
        }
        if (klasse != null && !catalog.hasClass(klasse)) {
          unresolved.add('Unbekannte Klasse: $klasse');
        } else if (teacher != null && !catalog.hasResource(teacher)) {
          unresolved.add('Unbekannte Lehrkraft/Klasse: $teacher');
        } else {
          specs.add(PreferEarlySlotsSpec(
              classId: klasse, teacherId: teacher, weight: weight));
        }

      case ConstraintSpec.avoidDay:
        final resource = resourceOf(map['resource']);
        final day = _int(map['day']);
        final weight = _int(map['weight']) ?? 1;
        if (resource == null || day == null || weight < 1) {
          unsupported.add('Ungültiges $type: $map');
          break;
        }
        if (!daysOk([day])) {
          outOfRange(type, map);
          break;
        }
        resourceOrUnresolved(
            resource,
            () => specs.add(AvoidDaySpec(
                resourceId: resource, day: day, weight: weight)));

      case ConstraintSpec.spreadEvenly:
        // Absent OR empty ("") class/teacher → the global form (for all), same
        // as preferEarlySlots above.
        final klasse = classOf(map['class']);
        final teacher = resourceOf(map['teacher']);
        final weight = _int(map['weight']) ?? 1;
        if (weight < 1) {
          unsupported.add('Ungültiges $type: $map');
          break;
        }
        if (klasse != null && !catalog.hasClass(klasse)) {
          unresolved.add('Unbekannte Klasse: $klasse');
        } else if (teacher != null && !catalog.hasResource(teacher)) {
          unresolved.add('Unbekannte Lehrkraft/Klasse: $teacher');
        } else {
          specs.add(SpreadEvenlySpec(
              classId: klasse, teacherId: teacher, weight: weight));
        }

      default:
        unsupported.add('Unbekannter Typ: $type');
    }
  }

  return ConstraintParseResult(
    specs: specs,
    unsupported: unsupported,
    unresolved: unresolved,
  );
}

String? _str(dynamic v) => (v is String && v.isNotEmpty) ? v : null;

List<String> _strs(dynamic v) =>
    v is List ? [for (final e in v) if (e is String && e.isNotEmpty) e] : const [];

int? _int(dynamic v) => v is int ? v : null;

/// A list of ints, or null if [v] is present-but-malformed. (`days` absent is
/// handled by the caller before calling this.)
List<int>? _ints(dynamic v) {
  if (v is! List) return null;
  final out = <int>[];
  for (final e in v) {
    if (e is! int) return null;
    out.add(e);
  }
  return out;
}

