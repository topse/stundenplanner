import 'constraint_spec.dart';

/// The **LLM-facing** chat-to-edit vocabulary (CLAUDE.md §"Automatic plan generation" call
/// site 3 / §7). An [EditSpec] is the closed, typed, JSON-serialisable form the
/// chat layer emits. Four verbs, each referencing a *placed cell* by class +
/// coordinate (or, for `add`, a new lesson):
///
/// * `move`   — relocate one cell to a new slot.
/// * `swap`   — exchange two cells of the same class.
/// * `delete` — remove a cell.
/// * `add`    — create a new lesson (class + teacher [+ fach]) at a slot.
///
/// The service resolves these against the current placement, then re-solves with
/// the requested changes pinned and everything else kept in place. Like the
/// constraint vocabulary this is the **trusted boundary**: a model's output is
/// re-validated through [parseEditSpecs] before it can reach the solver.
sealed class EditSpec {
  const EditSpec();

  String get type;
  Map<String, dynamic> toJson();
  String label(EntityCatalog catalog);

  static const move = 'move';
  static const swap = 'swap';
  static const delete = 'delete';
  static const add = 'add';
  static const allTypes = [move, swap, delete, add];
}

const _dayAbbrev = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];
String _dayLabel(int d) => (d >= 0 && d < _dayAbbrev.length) ? _dayAbbrev[d] : 'Tag $d';
String _coord(int day, int slot) => '${_dayLabel(day)} ${slot + 1}. Stunde';

/// Relocate the [classId] cell at `from` to `to`.
class MoveSpec extends EditSpec {
  const MoveSpec({
    required this.classId,
    required this.fromDay,
    required this.fromSlot,
    required this.toDay,
    required this.toSlot,
  });

  final String classId;
  final int fromDay;
  final int fromSlot;
  final int toDay;
  final int toSlot;

  @override
  String get type => EditSpec.move;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        'class': classId,
        'fromDay': fromDay,
        'fromSlot': fromSlot,
        'toDay': toDay,
        'toSlot': toSlot,
      };

  @override
  String label(EntityCatalog catalog) => 'Klasse ${catalog.className(classId)}: '
      '${_coord(fromDay, fromSlot)} → ${_coord(toDay, toSlot)} verschieben';
}

/// Exchange the [classId] cells at `from` and `to`.
class SwapSpec extends EditSpec {
  const SwapSpec({
    required this.classId,
    required this.fromDay,
    required this.fromSlot,
    required this.toDay,
    required this.toSlot,
  });

  final String classId;
  final int fromDay;
  final int fromSlot;
  final int toDay;
  final int toSlot;

  @override
  String get type => EditSpec.swap;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        'class': classId,
        'fromDay': fromDay,
        'fromSlot': fromSlot,
        'toDay': toDay,
        'toSlot': toSlot,
      };

  @override
  String label(EntityCatalog catalog) => 'Klasse ${catalog.className(classId)}: '
      '${_coord(fromDay, fromSlot)} ↔ ${_coord(toDay, toSlot)} tauschen';
}

/// Remove the [classId] cell at (`day`, `slot`).
class DeleteSpec extends EditSpec {
  const DeleteSpec({required this.classId, required this.day, required this.slot});

  final String classId;
  final int day;
  final int slot;

  @override
  String get type => EditSpec.delete;

  @override
  Map<String, dynamic> toJson() =>
      {'type': type, 'class': classId, 'fromDay': day, 'fromSlot': slot};

  @override
  String label(EntityCatalog catalog) =>
      'Klasse ${catalog.className(classId)}: ${_coord(day, slot)} löschen';
}

/// Create a new lesson for [classId] taught by [teacherId] (optionally [fachId])
/// at (`day`, `slot`).
class AddSpec extends EditSpec {
  const AddSpec({
    required this.classId,
    required this.teacherId,
    required this.day,
    required this.slot,
    this.fachId,
  });

  final String classId;
  final String teacherId;
  final String? fachId;
  final int day;
  final int slot;

  @override
  String get type => EditSpec.add;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        'class': classId,
        'teacher': teacherId,
        if (fachId != null) 'fach': fachId,
        'toDay': day,
        'toSlot': slot,
      };

  @override
  String label(EntityCatalog catalog) => 'Klasse ${catalog.className(classId)}: '
      '${catalog.resourceName(teacherId)} ${_coord(day, slot)} hinzufügen';
}

/// Outcome of validating a model's emitted edit list (mirrors
/// `ConstraintParseResult`): nothing is silently dropped.
class EditParseResult {
  EditParseResult({
    required this.edits,
    required this.unsupported,
    required this.unresolved,
  });

  final List<EditSpec> edits;
  final List<String> unsupported;
  final List<String> unresolved;

  bool get hasRejections => unsupported.isNotEmpty || unresolved.isNotEmpty;
}

/// Parse + validate a model's `edits` array into typed [EditSpec]s. Malformed →
/// [EditParseResult.unsupported]; unknown class/teacher id → unresolved.
/// (Whether a lesson actually sits at a source coordinate is checked later, when
/// resolving against the live placement.)
EditParseResult parseEditSpecs(List<dynamic> json, EntityCatalog catalog) {
  final edits = <EditSpec>[];
  final unsupported = <String>[];
  final unresolved = <String>[];

  // Coordinates are checked against the grid the catalog carries (no-op when
  // the dims are unknown) — mirrors parseConstraintSpecs.
  bool coordOk(int day, int slot) =>
      catalog.dayInRange(day) && catalog.slotInRange(slot);

  for (final raw in json) {
    if (raw is! Map) {
      unsupported.add('Kein Objekt: $raw');
      continue;
    }
    final type = raw['type'];
    // Accept an id or a unique display name (weak local models emit the name
    // despite the prompt — see EntityCatalog.resolveResource).
    final rawKlasse = _str(raw['class']);
    if (rawKlasse == null) {
      unsupported.add('Ungültiger Edit (keine Klasse): $raw');
      continue;
    }
    final klasse = catalog.resolveClass(rawKlasse) ?? rawKlasse;
    if (!catalog.hasClass(klasse)) {
      unresolved.add('Unbekannte Klasse: $klasse');
      continue;
    }

    switch (type) {
      case EditSpec.move:
      case EditSpec.swap:
        final fd = _int(raw['fromDay']);
        final fs = _int(raw['fromSlot']);
        final td = _int(raw['toDay']);
        final ts = _int(raw['toSlot']);
        if ([fd, fs, td, ts].any((v) => v == null || v < 0)) {
          unsupported.add('Ungültiger $type: $raw');
          break;
        }
        if (!coordOk(fd!, fs!) || !coordOk(td!, ts!)) {
          unsupported.add('Tag oder Stunde außerhalb des Zeitrasters bei $type: $raw');
          break;
        }
        edits.add(type == EditSpec.move
            ? MoveSpec(classId: klasse, fromDay: fd, fromSlot: fs, toDay: td, toSlot: ts)
            : SwapSpec(classId: klasse, fromDay: fd, fromSlot: fs, toDay: td, toSlot: ts));

      case EditSpec.delete:
        final d = _int(raw['fromDay']);
        final s = _int(raw['fromSlot']);
        if (d == null || s == null || d < 0 || s < 0) {
          unsupported.add('Ungültiger delete: $raw');
          break;
        }
        if (!coordOk(d, s)) {
          unsupported.add('Tag oder Stunde außerhalb des Zeitrasters bei delete: $raw');
          break;
        }
        edits.add(DeleteSpec(classId: klasse, day: d, slot: s));

      case EditSpec.add:
        final rawTeacher = _str(raw['teacher']);
        final teacher = rawTeacher == null
            ? null
            : (catalog.resolveResource(rawTeacher) ?? rawTeacher);
        final fach = _str(raw['fach']);
        final d = _int(raw['toDay']);
        final s = _int(raw['toSlot']);
        if (teacher == null || d == null || s == null || d < 0 || s < 0) {
          unsupported.add('Ungültiger add: $raw');
          break;
        }
        if (!coordOk(d, s)) {
          unsupported.add('Tag oder Stunde außerhalb des Zeitrasters bei add: $raw');
          break;
        }
        if (!catalog.hasResource(teacher)) {
          unresolved.add('Unbekannte Lehrkraft: $teacher');
          break;
        }
        edits.add(AddSpec(
            classId: klasse, teacherId: teacher, fachId: fach, day: d, slot: s));

      default:
        unsupported.add('Unbekannter Edit-Typ: $type');
    }
  }

  return EditParseResult(
    edits: edits,
    unsupported: unsupported,
    unresolved: unresolved,
  );
}

String? _str(dynamic v) => (v is String && v.isNotEmpty) ? v : null;
int? _int(dynamic v) => v is int ? v : null;

/// Flat JSON schema for the edit vocabulary (one object with a `type` enum + all
/// per-verb fields optional). Flat — not `oneOf` — for the same grammar-engine
/// robustness as the constraint vocabulary; sent non-strict.
Map<String, dynamic> editVocabularyJsonSchema() => {
      'type': 'object',
      'properties': {
        'edits': {
          'type': 'array',
          'items': {
            'type': 'object',
            'additionalProperties': false,
            'properties': {
              'type': {'enum': EditSpec.allTypes},
              'class': {'type': 'string'},
              'teacher': {'type': 'string'},
              'fach': {'type': 'string'},
              'fromDay': {'type': 'integer', 'minimum': 0},
              'fromSlot': {'type': 'integer', 'minimum': 0},
              'toDay': {'type': 'integer', 'minimum': 0},
              'toSlot': {'type': 'integer', 'minimum': 0},
            },
            'required': ['type', 'class'],
          },
        },
        'unsupported': {
          'type': 'array',
          'items': {'type': 'string'},
        },
        'unresolved': {
          'type': 'array',
          'items': {'type': 'string'},
        },
      },
      'required': ['edits'],
    };
