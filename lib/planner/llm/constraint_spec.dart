/// The **LLM-facing** constraint vocabulary (CLAUDE.md §"Automatic plan generation" / §4.3).
///
/// A [ConstraintSpec] is the closed, typed, JSON-serializable form the natural-
/// language layer emits — it references *domain entities* (teacher / class /
/// blueprint ids), not the solver's internal placement units. It is deliberately
/// separate from the solver-side `PlanConstraint`: specs are what the LLM
/// produces and the confirmation UI shows; the `ConstraintCompiler` turns them
/// into solver constraints once the units are minted (a `consecutive` spec, for
/// instance, can only become a unit-level `Consecutive` after `buildInput` has
/// assigned unit ids).
///
/// This is the **trusted boundary**: every model output is parsed and validated
/// against this vocabulary, and anything off-vocabulary is rejected (see
/// `ConstraintParser`). Adding a constraint type = add a spec here + a compiler
/// case + a schema entry, never "let the model emit free-form solver code".
library;

/// Lookup of real entity ids → German display names, used both to *validate*
/// that an emitted id exists and to *render* a human label for the confirmation
/// UI / infeasibility report.
class EntityCatalog {
  const EntityCatalog({
    this.teacherNames = const {},
    this.classNames = const {},
    this.blueprintLabels = const {},
    this.roomNames = const {},
    this.fachNames = const {},
    this.teacherKeys = const {},
    this.fachKeys = const {},
    this.numDays,
    this.slotsPerDay,
  });

  final Map<String, String> teacherNames;
  final Map<String, String> classNames;
  final Map<String, String> blueprintLabels;

  /// Teacher id → extra resolution aliases (last name, first name, "first last")
  /// beyond the shortName in [teacherNames]. Chat text rarely uses shortNames
  /// ("Herr Müller", "Sarah"), so these let the deterministic resolver match
  /// real references; a name shared by two teachers is reported as *ambiguous*
  /// (→ ask the user), never silently picked. See §Automatic plan generation.
  final Map<String, List<String>> teacherKeys;

  /// Fach id → extra resolution aliases (e.g. the short name) beyond the display
  /// name in [fachNames]. Same role as [teacherKeys] for the `block` rule's
  /// `fach` scope ("die Englisch-Stunden" / "Fachtheorie").
  final Map<String, List<String>> fachKeys;

  /// Grid dimensions (from `ProjectSettings`), stated in the per-request user
  /// message so the model never invents a slot count, and range-checked by the
  /// parsers at the trust boundary. `null` = unknown (no Raster line, no range
  /// check) — real call sites always supply them.
  final int? numDays;
  final int? slotsPerDay;

  bool dayInRange(int d) => d >= 0 && (numDays == null || d < numDays!);
  bool slotInRange(int s) => s >= 0 && (slotsPerDay == null || s < slotsPerDay!);

  /// Room id → display name, needed for the `roomAvailability` constraint (rooms
  /// are otherwise invisible to the LLM layer — they're resolved as effective
  /// rooms by the solver adapter, not named in rules until now).
  final Map<String, String> roomNames;

  /// Fach id → display name, needed for the `block` rule's optional `fach`
  /// scope (Fächer are otherwise invisible to the LLM layer). Empty when no
  /// rule can reference a Fach.
  final Map<String, String> fachNames;

  bool hasResource(String id) =>
      teacherNames.containsKey(id) || classNames.containsKey(id);
  String resourceName(String id) =>
      teacherNames[id] ?? classNames[id] ?? id;

  bool hasClass(String id) => classNames.containsKey(id);
  String className(String id) => classNames[id] ?? id;

  bool hasBlueprint(String id) => blueprintLabels.containsKey(id);
  String blueprintLabel(String id) => blueprintLabels[id] ?? id;

  bool hasRoom(String id) => roomNames.containsKey(id);
  String roomName(String id) => roomNames[id] ?? id;

  bool hasFach(String id) => fachNames.containsKey(id);
  String fachName(String id) => fachNames[id] ?? id;

  /// Resolve a model-emitted entity reference to a real id. The prompt demands
  /// ids, but small local models regularly emit the display name instead
  /// ("BAU" for the teacher whose id is a UUID). An **exact, unique,
  /// case-insensitive** name match is deterministic — no guessing — so it's
  /// safe to accept at the trust boundary. Ambiguous names (two teachers both
  /// shown "SA") and unknown names return `null` and stay unresolved.
  String? resolveResource(String value) => hasResource(value)
      ? value
      : _uniqueIdByName(value, [teacherNames, classNames]);

  String? resolveClass(String value) =>
      hasClass(value) ? value : _uniqueIdByName(value, [classNames]);

  String? resolveBlueprint(String value) =>
      hasBlueprint(value) ? value : _uniqueIdByName(value, [blueprintLabels]);

  String? resolveRoom(String value) =>
      hasRoom(value) ? value : _uniqueIdByName(value, [roomNames]);

  String? resolveFach(String value) =>
      hasFach(value) ? value : _uniqueIdByName(value, [fachNames]);

  static String? _uniqueIdByName(
      String value, List<Map<String, String>> nameMaps) {
    final needle = value.trim().toLowerCase();
    if (needle.isEmpty) return null;
    String? found;
    for (final names in nameMaps) {
      for (final entry in names.entries) {
        if (entry.value.trim().toLowerCase() != needle) continue;
        if (found != null && found != entry.key) return null; // ambiguous
        found = entry.key;
      }
    }
    return found;
  }

  // ---- Deterministic name resolution (pipeline Stage 3) ---------------------
  // The model emits entity NAMES (never ids); this code resolves them.
  // Multi-key + honorific-tolerant; ambiguity (>1 match) is returned to the
  // caller so the UI can ask the user, never silently collapsed to one id.

  static const _stripPrefixes = [
    'herr ', 'frau ', 'kollege ', 'kollegin ', 'hr. ', 'fr. ',
    'der ', 'die ', 'das ', 'klasse ', 'raum ',
  ];

  /// Phrases meaning "everyone" → the global (for-all) form, so a weak model
  /// that fills target="Eine Klasse" instead of leaving it blank still yields
  /// the school-wide rule rather than an unresolved name.
  static const _genericAll = {
    'eine klasse', 'jede klasse', 'alle klassen', 'klassen', 'klasse', 'alle',
    'jede', 'jeder', 'schüler', 'schueler', 'lehrer', 'alle lehrer',
    'lehrkräfte', 'lehrkraefte', 'alle lehrkräfte',
  };

  /// Lower-cased, trimmed, leading honorifics/articles stripped.
  static String normalizeName(String s) {
    var n = s.trim().toLowerCase();
    var changed = true;
    while (changed) {
      changed = false;
      for (final p in _stripPrefixes) {
        if (n.startsWith(p)) {
          n = n.substring(p.length).trim();
          changed = true;
        }
      }
    }
    return n;
  }

  bool isGenericAll(String name) => _genericAll.contains(normalizeName(name));

  static List<String> _match(String name, Map<String, String> names,
      [Map<String, List<String>> extraKeys = const {}]) {
    final n = normalizeName(name);
    if (n.isEmpty) return const [];
    final ids = <String>[];
    names.forEach((id, display) {
      if (normalizeName(display) == n && !ids.contains(id)) ids.add(id);
    });
    extraKeys.forEach((id, keys) {
      for (final k in keys) {
        if (normalizeName(k) == n && !ids.contains(id)) ids.add(id);
      }
    });
    return ids;
  }

  /// All teacher ids whose shortName or an alias matches [name] (normalised).
  /// 0 = unknown, 1 = resolved, >1 = ambiguous (ask the user).
  List<String> matchingTeacherIds(String name) =>
      _match(name, teacherNames, teacherKeys);

  List<String> matchingClassIds(String name) => _match(name, classNames);

  List<String> matchingRoomIds(String name) => _match(name, roomNames);

  /// All fach ids whose display name or an alias (short name) matches [name]
  /// (normalised). 0 = unknown, 1 = resolved, >1 = ambiguous (ask the user).
  List<String> matchingFachIds(String name) =>
      _match(name, fachNames, fachKeys);

  /// Teachers + classes (the `resource` domain of most rules).
  List<String> matchingResourceIds(String name) {
    final ids = <String>[...matchingTeacherIds(name)];
    for (final id in matchingClassIds(name)) {
      if (!ids.contains(id)) ids.add(id);
    }
    return ids;
  }
}

const _dayAbbrev = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

String _dayLabel(int d) => (d >= 0 && d < _dayAbbrev.length) ? _dayAbbrev[d] : 'Tag $d';

/// Slots are 0-based internally, 1-based for humans ("1. Stunde").
String _slotsLabel(Iterable<int> slots) {
  final sorted = slots.toList()..sort();
  return sorted.map((s) => '${s + 1}.').join('/');
}

/// One typed constraint the LLM may emit. Sealed so the parser/compiler/schema
/// stay exhaustive — a new primitive forces every switch to be updated.
sealed class ConstraintSpec {
  const ConstraintSpec();

  // Type discriminators (the only values the model may put in `type`).
  // Hard (must hold):
  static const forbidSlot = 'forbidSlot';
  static const dayOff = 'dayOff';
  static const maxPerDay = 'maxPerDay';
  static const noGaps = 'noGaps';
  static const startsAtFirstSlot = 'startsAtFirstSlot';
  static const consecutive = 'consecutive';
  static const onlyDays = 'onlyDays';
  static const latestSlot = 'latestSlot';
  static const earliestSlot = 'earliestSlot';
  static const roomAvailability = 'roomAvailability';
  static const maxGapsPerDay = 'maxGapsPerDay';
  static const doppelstunden = 'doppelstunden';
  static const minPerDay = 'minPerDay';
  static const block = 'block';
  // Soft (preferences the solver minimises — §3.4):
  static const preferEarlySlots = 'preferEarlySlots';
  static const avoidDay = 'avoidDay';
  static const spreadEvenly = 'spreadEvenly';
  // App-level (never emitted by the model — deliberately NOT in [allTypes]):
  static const fixedStunden = 'fixedStunden';
  static const teacherMinPerDay = 'teacherMinPerDay';

  /// The types the LLM may emit — [fixedStunden] is excluded on purpose: it is
  /// a software rule (the wall's per-stunde lock flag), toggled in the sidebar,
  /// never translated from chat.
  static const allTypes = [
    forbidSlot,
    dayOff,
    maxPerDay,
    noGaps,
    startsAtFirstSlot,
    consecutive,
    onlyDays,
    latestSlot,
    earliestSlot,
    roomAvailability,
    maxGapsPerDay,
    doppelstunden,
    minPerDay,
    block,
    preferEarlySlots,
    avoidDay,
    spreadEvenly,
  ];

  /// Types that the planner may flip between **hard** and **soft** per rule (the
  /// sidebar Hart/Weich toggle). These are the *domain-filter* rules whose soft
  /// form ("penalise instead of forbid") is a sound, monotone objective. The
  /// **placement-scoped** counting/structural rules (noGaps, startsAtFirstSlot,
  /// maxGapsPerDay, minPerDay) are **hard-only** — their scope depends on where
  /// lessons land, so no "completion" is detectable mid-search and a soft form
  /// would be non-monotone. The naturally-soft preferences (preferEarlySlots,
  /// avoidDay, spreadEvenly) are **soft-only**.
  static const softToggleableTypes = {
    forbidSlot,
    dayOff,
    maxPerDay,
    onlyDays,
    latestSlot,
    earliestSlot,
    roomAvailability,
    // Hard = every fixed stunde is pinned to its slot (a per-unit domain
    // filter → monotone); Weich = a heavily-weighted KeepAtSlot (sound soft
    // objective). Both shapes are compiled by the request builders, not the
    // constraint compiler — see [FixedStundenSpec].
    fixedStunden,
    // The one counting rule with a *sound* soft form: its marginal is the
    // increase of a provable floor (monotone, telescopes to the exact
    // penalty) — see `SoftTeacherMinPerDay`.
    teacherMinPerDay,
    // Block names a *fixed, known* unit set, so "completion" is detectable and
    // the soft form (`SoftConsecutive`) charges its spread as one lump at the
    // last member's placement — sound (unlike the placement-scoped rules
    // above). Hard = `Consecutive`. (`consecutive`/`doppelstunden` stay
    // hard-only only because they aren't chat-toggled, not for soundness.)
    block,
  };

  /// The naturally-soft preferences — always a Wunsch, never a hard rule (the
  /// sidebar shows them with a locked "weich" label). Complement of
  /// [softToggleableTypes] ∪ the hard-only counting/structural rules.
  static const softOnlyTypes = {preferEarlySlots, avoidDay, spreadEvenly};

  String get type;

  /// Whether *this* spec is currently a soft preference (vs a hard rule). Only
  /// meaningful for [softToggleableTypes]; hard-only / soft-only types ignore it.
  bool get soft => false;

  /// The exact JSON object shape the model emits / the schema validates.
  Map<String, dynamic> toJson();

  /// German one-liner for the confirmation UI and the infeasibility report.
  String label(EntityCatalog catalog);
}

/// Whether a constraint of [type] can be toggled hard↔soft in the sidebar.
bool constraintTypeSupportsSoft(String type) =>
    ConstraintSpec.softToggleableTypes.contains(type);

/// Read the soft flag straight off a stored `spec` map (sidebar toggle).
bool specMapIsSoft(Map<String, dynamic> spec) => spec['soft'] == true;

/// Whether a stored `spec` map is effectively soft: either flagged by the
/// toggle, or of a naturally-soft preference type.
bool specMapIsEffectivelySoft(Map<String, dynamic> spec) =>
    specMapIsSoft(spec) ||
    ConstraintSpec.softOnlyTypes.contains(spec['type']);

class ForbidSlotSpec extends ConstraintSpec {
  const ForbidSlotSpec({
    required this.resourceId,
    required this.slots,
    this.days,
    this.soft = false,
    this.weight = 1,
  });

  final String resourceId;
  final Set<int> slots;

  /// `null` = every day.
  final Set<int>? days;

  @override
  final bool soft;
  final int weight;

  @override
  String get type => ConstraintSpec.forbidSlot;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        'resource': resourceId,
        'slots': (slots.toList()..sort()),
        if (days != null) 'days': (days!.toList()..sort()),
        if (soft) 'soft': true,
        if (soft) 'weight': weight,
      };

  @override
  String label(EntityCatalog catalog) {
    final daysPart = days == null
        ? ''
        : '${(days!.toList()..sort()).map(_dayLabel).join('/')} ';
    final verb = soft ? 'möglichst nicht' : 'nicht';
    return '${catalog.resourceName(resourceId)} $verb $daysPart${_slotsLabel(slots)} Stunde';
  }
}

class DayOffSpec extends ConstraintSpec {
  const DayOffSpec({
    required this.resourceId,
    required this.day,
    this.soft = false,
    this.weight = 1,
  });

  final String resourceId;
  final int day;

  @override
  final bool soft;
  final int weight;

  @override
  String get type => ConstraintSpec.dayOff;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        'resource': resourceId,
        'day': day,
        if (soft) 'soft': true,
        if (soft) 'weight': weight,
      };

  @override
  String label(EntityCatalog catalog) => soft
      ? '${catalog.resourceName(resourceId)}: möglichst ${_dayLabel(day)} frei'
      : '${catalog.resourceName(resourceId)} hat ${_dayLabel(day)} frei';
}

class MaxPerDaySpec extends ConstraintSpec {
  const MaxPerDaySpec({
    required this.resourceId,
    required this.max,
    this.soft = false,
    this.weight = 1,
  });

  final String resourceId;
  final int max;

  @override
  final bool soft;
  final int weight;

  @override
  String get type => ConstraintSpec.maxPerDay;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        'resource': resourceId,
        'max': max,
        if (soft) 'soft': true,
        if (soft) 'weight': weight,
      };

  @override
  String label(EntityCatalog catalog) =>
      '${catalog.resourceName(resourceId)}: ${soft ? 'möglichst ' : ''}höchstens $max Stunden pro Tag';
}

/// "Keine Freistunden". [classId] `null` = **every** class (the school-wide
/// default); else just that class.
class NoGapsSpec extends ConstraintSpec {
  const NoGapsSpec({this.classId});

  final String? classId;

  @override
  String get type => ConstraintSpec.noGaps;

  @override
  Map<String, dynamic> toJson() =>
      {'type': type, if (classId != null) 'class': classId};

  @override
  String label(EntityCatalog catalog) => classId == null
      ? 'Alle Klassen: keine Freistunden'
      : 'Klasse ${catalog.className(classId!)}: keine Freistunden';
}

/// "Beginnt täglich in der 1. Stunde". [classId] `null` = **every** class (the
/// school-wide default), with [exceptClassIds] opted out ("…wenn nicht
/// ausdrücklich ausgenommen"). When [classId] is set, [exceptClassIds] is unused.
class StartsAtFirstSlotSpec extends ConstraintSpec {
  const StartsAtFirstSlotSpec({this.classId, this.exceptClassIds = const {}});

  final String? classId;
  final Set<String> exceptClassIds;

  @override
  String get type => ConstraintSpec.startsAtFirstSlot;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        if (classId != null) 'class': classId,
        if (classId == null && exceptClassIds.isNotEmpty)
          'except': exceptClassIds.toList()..sort(),
      };

  @override
  String label(EntityCatalog catalog) {
    if (classId != null) {
      return 'Klasse ${catalog.className(classId!)}: beginnt täglich in der 1. Stunde';
    }
    final exc = exceptClassIds.isEmpty
        ? ''
        : ' (außer ${(exceptClassIds.toList()..sort()).map(catalog.className).join(', ')})';
    return 'Alle Klassen: beginnen täglich in der 1. Stunde$exc';
  }
}

class ConsecutiveSpec extends ConstraintSpec {
  const ConsecutiveSpec({required this.blueprintId, required this.count});

  final String blueprintId;

  /// How many occurrences of the blueprint must sit back-to-back.
  final int count;

  @override
  String get type => ConstraintSpec.consecutive;

  @override
  Map<String, dynamic> toJson() =>
      {'type': type, 'blueprint': blueprintId, 'count': count};

  @override
  String label(EntityCatalog catalog) =>
      '${catalog.blueprintLabel(blueprintId)}: $count Stunden am Stück';
}

/// Soft (§3.4): "möglichst früh am Tag". Scope is global when both [classId]
/// and [teacherId] are null, else restricted to that class / teacher.
class PreferEarlySlotsSpec extends ConstraintSpec {
  const PreferEarlySlotsSpec({this.classId, this.teacherId, this.weight = 1});

  final String? classId;
  final String? teacherId;
  final int weight;

  @override
  String get type => ConstraintSpec.preferEarlySlots;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        if (classId != null) 'class': classId,
        if (teacherId != null) 'teacher': teacherId,
        'weight': weight,
      };

  @override
  String label(EntityCatalog catalog) {
    final who = classId != null
        ? 'Klasse ${catalog.className(classId!)}: '
        : teacherId != null
            ? '${catalog.resourceName(teacherId!)}: '
            : '';
    return '${who}möglichst früh am Tag';
  }
}

/// Soft (§3.4): "möglichst nicht an diesem Tag" — the soft counterpart of
/// [DayOffSpec]. [resourceId] is a teacher or class id.
class AvoidDaySpec extends ConstraintSpec {
  const AvoidDaySpec({required this.resourceId, required this.day, this.weight = 1});

  final String resourceId;
  final int day;
  final int weight;

  @override
  String get type => ConstraintSpec.avoidDay;

  @override
  Map<String, dynamic> toJson() =>
      {'type': type, 'resource': resourceId, 'day': day, 'weight': weight};

  @override
  String label(EntityCatalog catalog) =>
      '${catalog.resourceName(resourceId)}: möglichst nicht ${_dayLabel(day)}';
}

/// Soft (§3.4): "möglichst gleichmäßig über die Woche verteilen". Scope is
/// global when both [classId] and [teacherId] are null, else restricted to that
/// class / teacher. Compiles to the convex `SpreadAcrossDays` objective.
class SpreadEvenlySpec extends ConstraintSpec {
  const SpreadEvenlySpec({this.classId, this.teacherId, this.weight = 1});

  final String? classId;
  final String? teacherId;
  final int weight;

  @override
  String get type => ConstraintSpec.spreadEvenly;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        if (classId != null) 'class': classId,
        if (teacherId != null) 'teacher': teacherId,
        'weight': weight,
      };

  @override
  String label(EntityCatalog catalog) {
    final who = classId != null
        ? 'Klasse ${catalog.className(classId!)}: '
        : teacherId != null
            ? '${catalog.resourceName(teacherId!)}: '
            : '';
    return '${who}möglichst gleichmäßig über die Woche verteilt';
  }
}

/// Hard: a resource (teacher / class) may be scheduled **only** on [days] (clean
/// form of "Herr X nur mittwochs"). The inverse of many [DayOffSpec]s.
class OnlyDaysSpec extends ConstraintSpec {
  const OnlyDaysSpec({
    required this.resourceId,
    required this.days,
    this.soft = false,
    this.weight = 1,
  });

  final String resourceId;
  final Set<int> days;

  @override
  final bool soft;
  final int weight;

  @override
  String get type => ConstraintSpec.onlyDays;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        'resource': resourceId,
        'days': (days.toList()..sort()),
        if (soft) 'soft': true,
        if (soft) 'weight': weight,
      };

  @override
  String label(EntityCatalog catalog) =>
      '${catalog.resourceName(resourceId)}: ${soft ? 'möglichst ' : ''}nur ${(days.toList()..sort()).map(_dayLabel).join('/')}';
}

/// Hard: a resource (teacher / class) is not scheduled **after** [latestSlot]
/// (0-based, inclusive) — optionally only on [days] (null = every day). Clean
/// form of "Frau X nicht später als die 4. Stunde dienstags". [resourceId]
/// `null` = **whole school** (every teacher and every class — the slot is
/// blocked outright, the school-wide default), e.g. "Freitags ab der 7.
/// Stunde kein Unterricht".
class LatestSlotSpec extends ConstraintSpec {
  const LatestSlotSpec({
    this.resourceId,
    required this.latestSlot,
    this.days,
    this.soft = false,
    this.weight = 1,
  });

  /// `null` = whole school.
  final String? resourceId;
  final int latestSlot;
  final Set<int>? days;

  @override
  final bool soft;
  final int weight;

  @override
  String get type => ConstraintSpec.latestSlot;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        if (resourceId != null) 'resource': resourceId,
        'latestSlot': latestSlot,
        if (days != null) 'days': (days!.toList()..sort()),
        if (soft) 'soft': true,
        if (soft) 'weight': weight,
      };

  @override
  String label(EntityCatalog catalog) {
    final daysPart = days == null
        ? ''
        : '${(days!.toList()..sort()).map(_dayLabel).join('/')} ';
    final who = resourceId == null ? 'Ganze Schule' : catalog.resourceName(resourceId!);
    return '$who: ${soft ? 'möglichst ' : ''}${daysPart}höchstens bis zur ${latestSlot + 1}. Stunde';
  }
}

/// Hard: a resource (teacher / class) is not scheduled **before** [earliestSlot]
/// (0-based, inclusive) — optionally only on [days] (null = every day). Clean
/// form of "Frau X nicht vor der 3. Stunde dienstags". [resourceId] `null` =
/// **whole school** (every teacher and every class — the slot is blocked
/// outright, the school-wide default), e.g. "Dienstags vor der 3. Stunde kein
/// Unterricht". Symmetric counterpart of [LatestSlotSpec].
class EarliestSlotSpec extends ConstraintSpec {
  const EarliestSlotSpec({
    this.resourceId,
    required this.earliestSlot,
    this.days,
    this.soft = false,
    this.weight = 1,
  });

  /// `null` = whole school.
  final String? resourceId;
  final int earliestSlot;
  final Set<int>? days;

  @override
  final bool soft;
  final int weight;

  @override
  String get type => ConstraintSpec.earliestSlot;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        if (resourceId != null) 'resource': resourceId,
        'earliestSlot': earliestSlot,
        if (days != null) 'days': (days!.toList()..sort()),
        if (soft) 'soft': true,
        if (soft) 'weight': weight,
      };

  @override
  String label(EntityCatalog catalog) {
    final daysPart = days == null
        ? ''
        : '${(days!.toList()..sort()).map(_dayLabel).join('/')} ';
    final who = resourceId == null ? 'Ganze Schule' : catalog.resourceName(resourceId!);
    return '$who: ${soft ? 'möglichst ' : ''}${daysPart}frühestens ab der ${earliestSlot + 1}. Stunde';
  }
}

/// Hard: a room is only usable in the [slots] on the given [days] (cross
/// product). Multiple specs for the **same room** are *unioned* by the compiler
/// (separate constraints would AND to nothing), so "Sporthalle Di 3./4., Mi
/// 1./2., Fr 5./6." is three specs. Applies to any unit whose effective room is
/// [roomId].
class RoomAvailabilitySpec extends ConstraintSpec {
  const RoomAvailabilitySpec({
    required this.roomId,
    required this.days,
    required this.slots,
    this.soft = false,
    this.weight = 1,
  });

  final String roomId;
  final Set<int> days;
  final Set<int> slots;

  @override
  final bool soft;
  final int weight;

  @override
  String get type => ConstraintSpec.roomAvailability;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        'room': roomId,
        'days': (days.toList()..sort()),
        'slots': (slots.toList()..sort()),
        if (soft) 'soft': true,
        if (soft) 'weight': weight,
      };

  @override
  String label(EntityCatalog catalog) =>
      'Raum ${catalog.roomName(roomId)}: ${soft ? 'möglichst ' : ''}nur ${(days.toList()..sort()).map(_dayLabel).join('/')} ${_slotsLabel(slots)} Stunde';
}

/// Hard: a teacher (or class) has at most [maxGaps] *Freistunden* per day — free
/// periods sandwiched between two lessons on the same day. [resourceId] `null` =
/// **every** teacher (the school-wide default). Completion-checked like
/// [NoGapsSpec].
class MaxGapsPerDaySpec extends ConstraintSpec {
  const MaxGapsPerDaySpec({this.resourceId, required this.maxGaps});

  /// Teacher or class id; `null` = all teachers.
  final String? resourceId;
  final int maxGaps;

  @override
  String get type => ConstraintSpec.maxGapsPerDay;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        if (resourceId != null) 'resource': resourceId,
        'maxGaps': maxGaps,
      };

  @override
  String label(EntityCatalog catalog) {
    final who =
        resourceId == null ? 'Alle Lehrkräfte' : catalog.resourceName(resourceId!);
    return '$who: höchstens $maxGaps Freistunden pro Tag';
  }
}

/// Hard: on every day a class has any lesson at all, it has at least [min]
/// lessons — no 1–2-hour mini days. The solver caps the effective minimum at
/// the class's total placeable count, so a class with fewer than [min] weekly
/// hours bundles them on one day instead of being unsatisfiable. [classId]
/// `null` = **every** class (the school-wide default). Completion-checked like
/// [NoGapsSpec], hard-only (a soft form is non-monotone → unsound bound).
class MinPerDaySpec extends ConstraintSpec {
  const MinPerDaySpec({this.classId, required this.min});

  /// `null` = all classes.
  final String? classId;
  final int min;

  @override
  String get type => ConstraintSpec.minPerDay;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        if (classId != null) 'class': classId,
        'min': min,
      };

  @override
  String label(EntityCatalog catalog) {
    final who = classId == null ? 'Alle Klassen' : 'Klasse ${catalog.className(classId!)}';
    return '$who: mindestens $min Stunden an jedem Unterrichtstag';
  }
}

/// Hard (always): teach in **Doppelstunden** (90-min blocks). Each blueprint's
/// occurrences are bound into back-to-back blocks of 2; an **odd** count places
/// one **Dreierblock** (3) plus 2-blocks for the rest (a count of 1 is an
/// unavoidable single). [blueprintId] `null` = **every** blueprint (the
/// school-wide default). Compiles to `Consecutive` groups (see the compiler);
/// hard-only because adjacency reward is non-monotone and can't be a sound soft
/// objective.
class DoppelstundenSpec extends ConstraintSpec {
  const DoppelstundenSpec({this.blueprintId});

  /// `null` = all blueprints.
  final String? blueprintId;

  @override
  String get type => ConstraintSpec.doppelstunden;

  @override
  Map<String, dynamic> toJson() =>
      {'type': type, if (blueprintId != null) 'blueprint': blueprintId};

  @override
  String label(EntityCatalog catalog) => blueprintId == null
      ? 'Unterricht in Doppelstunden (Dreierblock bei ungerader Anzahl)'
      : '${catalog.blueprintLabel(blueprintId!)}: in Doppelstunden (Dreierblock bei ungerader Anzahl)';
}

/// How a [BlockSpec]'s matched lessons are arranged into back-to-back runs.
enum BlockMode {
  /// All matched lessons of a class form one consecutive run ("hintereinander",
  /// "zusammen", "am Stück", "aneinander anschließen").
  all,

  /// Exactly [BlockSpec.count] of them form one consecutive run; the rest stay
  /// free ("4 direkt nacheinander").
  count,

  /// The matched lessons are partitioned into blocks of [BlockSpec.count] ("in
  /// 4er-Blöcken"): each full block is consecutive; a trailing remainder of ≥2
  /// forms its own block, a remainder of 1 stays free.
  blocks,
}

/// Hard: a **scope** of lessons must be scheduled back-to-back (THEMENSPEICHER
/// "Stunden als Block"). Generalises [DoppelstundenSpec] / [ConsecutiveSpec] to
/// a domain-entity scope the chat can name ("die Stunden von Herrn Meier in der
/// EBT müssen am Stück sein", "die Englisch-Stunden zusammen", "in 4er-Blöcken").
///
/// **Scope** — a blueprint's occurrences are in scope when **all** hold:
/// * [classId] is null (every class) or the blueprint has a member in it;
/// * every id in [teacherIds] is one of the blueprint's teachers (empty = any)
///   — a set, so "Meier und Schulze gemeinsam" requires both;
/// * [fachId] is null or the blueprint has a member with that Fach.
///
/// At least one of the three must be set (an empty scope is meaningless). The
/// matched units are grouped **per class** and each group is arranged by [mode];
/// the compiler binds each run into a `Consecutive` (hard) or `SoftConsecutive`
/// (weich), so a rule without a class yields one independent run per class it
/// matches. A class with no matching lesson contributes no run.
///
/// **Hart/Weich-toggleable, default Hart** (in [softToggleableTypes]). Unlike
/// the placement-scoped counting rules, a block names a *fixed* unit set, so its
/// soft form is a sound completion-lump penalty — see `SoftConsecutive`. The
/// wording sets the initial value ("möglichst …" → weich), but the sidebar
/// toggle always stays enabled so the planner can flip it afterwards.
class BlockSpec extends ConstraintSpec {
  const BlockSpec({
    this.classId,
    this.teacherIds = const {},
    this.fachId,
    required this.mode,
    this.count,
    this.soft = false,
    this.weight = 1,
  });

  final String? classId;
  final Set<String> teacherIds;
  final String? fachId;
  final BlockMode mode;

  /// Run length ([BlockMode.count]) or block size ([BlockMode.blocks]); null and
  /// ignored for [BlockMode.all].
  final int? count;

  @override
  final bool soft;
  final int weight;

  @override
  String get type => ConstraintSpec.block;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        if (classId != null) 'class': classId,
        if (teacherIds.isNotEmpty) 'teachers': (teacherIds.toList()..sort()),
        if (fachId != null) 'fach': fachId,
        'mode': mode.name,
        if (count != null) 'count': count,
        if (soft) 'soft': true,
        if (soft) 'weight': weight,
      };

  @override
  String label(EntityCatalog catalog) {
    // What the run consists of (teacher(s) and/or Fach). When the scope names
    // neither, the rule covers *every* lesson of the class — spell that out so
    // "EBT: am Stück" can't be mistaken for a narrower rule.
    final who = <String>[
      if (teacherIds.isNotEmpty)
        (teacherIds.toList()..sort()).map(catalog.resourceName).join('+'),
      if (fachId != null) catalog.fachName(fachId!),
    ].join(' · ');
    final String scope;
    if (classId != null) {
      scope = who.isEmpty
          ? '${catalog.className(classId!)} (alle Stunden)'
          : '${catalog.className(classId!)} · $who';
    } else {
      scope = who; // no class → matches per class it applies to
    }
    final wish = soft ? 'möglichst ' : '';
    final what = switch (mode) {
      BlockMode.all =>
        soft ? 'möglichst am Stück' : 'am Stück (direkt hintereinander)',
      BlockMode.count => '$wish$count Stunden am Stück',
      BlockMode.blocks => '${wish}in ${count}er-Blöcken',
    };
    return '$scope: $what';
  }
}

/// "Lehrkräfte haben an jedem Einsatztag mindestens [min] Stunden" — on every
/// day a teacher teaches at all, they teach at least [min] Stunden (no
/// single-hour trips to school). Day totals include the teacher's lessons in
/// *unselected* classes (the solver's obstacles), which the request builders
/// feed to the compiler as base counts. [teacherId] `null` = **every** teacher
/// (the school-wide default).
///
/// **Hart/Weich-toggleable, default soft** (the shipped default rule is
/// weich): hard compiles to `TeacherMinPerDay` (deliberately *uncapped* — a
/// teacher whose weekly Stunden can't reach the minimum makes the plan
/// infeasible, caught up front by the `teacherMinPerDayInfeasibility`
/// preflight so the calculation never starts); weich compiles to
/// `SoftTeacherMinPerDay`, whose floor-marginal is the one sound soft form of
/// a counting rule (see there).
///
/// App-level like [FixedStundenSpec]: deliberately **not** in [allTypes] — it
/// is a default/sidebar rule, never translated from chat.
class TeacherMinPerDaySpec extends ConstraintSpec {
  const TeacherMinPerDaySpec({
    this.teacherId,
    required this.min,
    this.soft = false,
    this.weight = 1,
  });

  /// `null` = all teachers.
  final String? teacherId;
  final int min;

  @override
  final bool soft;
  final int weight;

  @override
  String get type => ConstraintSpec.teacherMinPerDay;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        if (teacherId != null) 'teacher': teacherId,
        'min': min,
        if (soft) 'soft': true,
        if (soft) 'weight': weight,
      };

  @override
  String label(EntityCatalog catalog) {
    final who = teacherId == null
        ? 'Alle Lehrkräfte'
        : catalog.resourceName(teacherId!);
    return '$who: ${soft ? 'möglichst ' : ''}mindestens $min Stunden an jedem '
        'Einsatztag';
  }
}

/// App-level rule (never LLM-emitted): the solver must **plan around fixed
/// stunden** (`Stunde.fixed == true`) — in every generate mode, including
/// "Ersetzen". Default-enabled (part of [defaultPlanConstraintSpecMaps] and
/// folded into existing presets by migration); disabling it makes the solver
/// treat fixed stunden like any other.
///
/// Unlike the LLM vocabulary above this spec compiles to nothing in the
/// constraint compiler — it needs the *wall's current fixed placements*, which
/// only the request builders have. They translate it per fixed placement unit:
/// hard → a `PinSlot` at its current coord (so the infeasibility machinery —
/// deletion search, capacity check, relax dialog — can name and relax it like
/// any other rule); weich → a heavily-weighted `KeepAtSlot` (the solver keeps
/// fixed stunden in place unless the rules force a move).
class FixedStundenSpec extends ConstraintSpec {
  const FixedStundenSpec({this.soft = false, this.weight = 1});

  @override
  final bool soft;
  final int weight;

  @override
  String get type => ConstraintSpec.fixedStunden;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        if (soft) 'soft': true,
        if (soft) 'weight': weight,
      };

  /// Catalog-free constant label — also the join key for
  /// `constraintSpecsByLabel`, so every `PinSlot` the request builders emit
  /// for this rule must carry exactly this string.
  @override
  String label(EntityCatalog catalog) => soft
      ? 'Fixierte Stunden möglichst unverändert'
      : 'Fixierte Stunden bleiben unverändert';
}

/// Reconstruct a typed [ConstraintSpec] from its own [ConstraintSpec.toJson]
/// shape, **without** a catalog. Used to load constraints persisted in the DB
/// (the `planConstraint` doc type). Returns `null` for an unknown type or a
/// malformed payload. Entity ids are **not** validated here — a dangling id
/// (e.g. a since-deleted teacher) is caught at run time against the live
/// catalog, not at load, so a stored rule survives an unrelated edit.
/// Decode a [BlockMode] from its `.name` (the JSON shape), or null for an
/// unknown value.
BlockMode? _blockModeFromJson(Object? v) => switch (v) {
      'all' => BlockMode.all,
      'count' => BlockMode.count,
      'blocks' => BlockMode.blocks,
      _ => null,
    };

ConstraintSpec? constraintSpecFromJson(Map<String, dynamic> map) {
  String? str(Object? v) => (v is String && v.isNotEmpty) ? v : null;
  int? integer(Object? v) => v is int ? v : null;
  Set<int>? ints(Object? v) {
    if (v is! List) return null;
    final out = <int>{};
    for (final e in v) {
      if (e is! int) return null;
      out.add(e);
    }
    return out;
  }

  Set<String> strs(Object? v) =>
      v is List ? {for (final e in v) if (e is String) e} : const {};

  final soft = map['soft'] == true;
  final weight = integer(map['weight']) ?? 1;

  switch (map['type']) {
    case ConstraintSpec.forbidSlot:
      final r = str(map['resource']);
      final s = ints(map['slots']);
      if (r == null || s == null || s.isEmpty) return null;
      return ForbidSlotSpec(
          resourceId: r, slots: s, days: ints(map['days']), soft: soft, weight: weight);
    case ConstraintSpec.dayOff:
      final r = str(map['resource']);
      final d = integer(map['day']);
      if (r == null || d == null) return null;
      return DayOffSpec(resourceId: r, day: d, soft: soft, weight: weight);
    case ConstraintSpec.maxPerDay:
      final r = str(map['resource']);
      final m = integer(map['max']);
      if (r == null || m == null) return null;
      return MaxPerDaySpec(resourceId: r, max: m, soft: soft, weight: weight);
    case ConstraintSpec.noGaps:
      return NoGapsSpec(classId: str(map['class']));
    case ConstraintSpec.startsAtFirstSlot:
      return StartsAtFirstSlotSpec(
          classId: str(map['class']), exceptClassIds: strs(map['except']));
    case ConstraintSpec.consecutive:
      final b = str(map['blueprint']);
      final c = integer(map['count']);
      if (b == null || c == null) return null;
      return ConsecutiveSpec(blueprintId: b, count: c);
    case ConstraintSpec.onlyDays:
      final r = str(map['resource']);
      final d = ints(map['days']);
      if (r == null || d == null || d.isEmpty) return null;
      return OnlyDaysSpec(resourceId: r, days: d, soft: soft, weight: weight);
    case ConstraintSpec.latestSlot:
      final l = integer(map['latestSlot']);
      if (l == null) return null;
      return LatestSlotSpec(
          resourceId: str(map['resource']),
          latestSlot: l,
          days: ints(map['days']),
          soft: soft,
          weight: weight);
    case ConstraintSpec.earliestSlot:
      final e = integer(map['earliestSlot']);
      if (e == null) return null;
      return EarliestSlotSpec(
          resourceId: str(map['resource']),
          earliestSlot: e,
          days: ints(map['days']),
          soft: soft,
          weight: weight);
    case ConstraintSpec.roomAvailability:
      final room = str(map['room']);
      final d = ints(map['days']);
      final s = ints(map['slots']);
      if (room == null || d == null || d.isEmpty || s == null || s.isEmpty) {
        return null;
      }
      return RoomAvailabilitySpec(
          roomId: room, days: d, slots: s, soft: soft, weight: weight);
    case ConstraintSpec.doppelstunden:
      return DoppelstundenSpec(blueprintId: str(map['blueprint']));
    case ConstraintSpec.maxGapsPerDay:
      final m = integer(map['maxGaps']);
      if (m == null) return null;
      return MaxGapsPerDaySpec(resourceId: str(map['resource']), maxGaps: m);
    case ConstraintSpec.minPerDay:
      final m = integer(map['min']);
      if (m == null || m < 1) return null;
      return MinPerDaySpec(classId: str(map['class']), min: m);
    case ConstraintSpec.block:
      final mode = _blockModeFromJson(map['mode']);
      if (mode == null) return null;
      final c = integer(map['count']);
      if ((mode == BlockMode.count || mode == BlockMode.blocks) &&
          (c == null || c < 2)) {
        return null;
      }
      final teachers = strs(map['teachers']);
      final cls = str(map['class']);
      final fach = str(map['fach']);
      if (cls == null && teachers.isEmpty && fach == null) return null;
      return BlockSpec(
        classId: cls,
        teacherIds: teachers,
        fachId: fach,
        mode: mode,
        count: mode == BlockMode.all ? null : c,
        soft: soft,
        weight: weight,
      );
    case ConstraintSpec.preferEarlySlots:
      return PreferEarlySlotsSpec(
          classId: str(map['class']),
          teacherId: str(map['teacher']),
          weight: integer(map['weight']) ?? 1);
    case ConstraintSpec.avoidDay:
      final r = str(map['resource']);
      final d = integer(map['day']);
      if (r == null || d == null) return null;
      return AvoidDaySpec(
          resourceId: r, day: d, weight: integer(map['weight']) ?? 1);
    case ConstraintSpec.spreadEvenly:
      return SpreadEvenlySpec(
          classId: str(map['class']),
          teacherId: str(map['teacher']),
          weight: integer(map['weight']) ?? 1);
    case ConstraintSpec.fixedStunden:
      return FixedStundenSpec(soft: soft, weight: weight);
    case ConstraintSpec.teacherMinPerDay:
      final m = integer(map['min']);
      if (m == null || m < 1) return null;
      return TeacherMinPerDaySpec(
          teacherId: str(map['teacher']), min: m, soft: soft, weight: weight);
    default:
      return null;
  }
}
