// Generates a backup JSON file with realistic mock data for testing.
//
// Run:
//   dart run tools/generate_mock_backup.dart
//
// Output: tools/mock_backup_2025_2026.json
//
// The file matches the BackupRestoreService format: a single JSON object
// { version, created, dbname, docs } where each entry in `docs` is a raw
// CouchDB doc with `_id` and a `!doc_type` discriminator.
//
// Restore via Admin → "Wiederherstellen aus Datei…" into any target Schuljahr.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

void main() {
  final rng = Random(20260518);

  // ── Project settings ────────────────────────────────────────────────────
  const slotsPerDay = 8;
  const daysPerWeek = 5; // Mo..Fr (includeSaturday = false)

  // ── Räume ───────────────────────────────────────────────────────────────
  final raeume = <String>[
    'R101',
    'R102',
    'R103',
    'R104',
    'R105',
    'R201',
    'R202',
    'R203',
    'R204',
    'LAB1',
    'LAB2',
    'WS1',
    'WS2',
    'TURN',
    'AULA',
  ];
  // id → name
  final raumDocs = <Map<String, dynamic>>[];
  final raumIds = <String, String>{}; // name → id
  for (final name in raeume) {
    final id = 'raum-${name.toLowerCase()}';
    raumIds[name] = id;
    raumDocs.add({'_id': id, '!doc_type': 'raum', 'name': name});
  }

  // ── Fächer ──────────────────────────────────────────────────────────────
  final faecher = <List<String>>[
    ['M', 'Mathematik'],
    ['D', 'Deutsch'],
    ['E', 'Englisch'],
    ['G', 'Gemeinschaftskunde'],
    ['SP', 'Sport'],
    ['REL', 'Religion'],
    ['ET', 'Elektrotechnik'],
    ['IT', 'Informatik'],
    ['MT', 'Maschinentechnik'],
    ['BWL', 'Betriebswirtschaft'],
    ['RW', 'Rechnungswesen'],
    ['CH', 'Chemie'],
    ['PH', 'Physik'],
    ['GES', 'Geschichte'],
    ['KU', 'Kunst'],
  ];
  final fachDocs = <Map<String, dynamic>>[];
  final fachIds = <String, String>{}; // shortName → id
  for (final f in faecher) {
    // Long-form id so internal debug logs that do `id.substring(0, 8)` don't
    // RangeError on short shortNames like "M" / "D" / "E".
    final id =
        'fach-${f[1].toLowerCase().replaceAll(RegExp(r"[^a-z0-9]"), "")}';
    fachIds[f[0]] = id;
    fachDocs.add({
      '_id': id,
      '!doc_type': 'fach',
      'shortName': f[0],
      'name': f[1],
    });
  }

  // ── Abteilungen + colors ────────────────────────────────────────────────
  // The codebase has no "Abteilung" doc type, but real-world planners see
  // klassen as belonging to a department; klassen of the same Abteilung
  // share a colour. Teachers also belong to one Abteilung (their "home"
  // department) and take its colour — even though they may teach klassen
  // from other Abteilungen.
  //
  // Colours are drawn exclusively from `kPresetColors` (lib/widgets/
  // color_picker.dart) so the admin colour-picker shows them as already
  // selected when editing a klasse / lehrer.
  const abteilungColor = <String, int>{
    'BG': 0xFF66BB6A, // green       — Berufliches Gymnasium
    'E': 0xFF42A5F5, // blue        — Elektrotechnik
    'FO': 0xFF26C6DA, // cyan        — Fachoberschulen
    'IK': 0xFFFFA726, // orange      — Industriekaufleute
    'ME': 0xFF78909C, // blue grey   — Mechatronik / Metall
    'TG': 0xFFAB47BC, // purple      — Technisches Gymnasium
    'WG': 0xFFFFCA28, // amber       — Wirtschaftsgymnasium
  };

  // ── Lehrer ──────────────────────────────────────────────────────────────
  // shortName, vorname, nachname, fächer (shortNames), weeklyHours, abt.
  // `abt` is the lehrer's home Abteilung — drives the colour and gently
  // biases the random fill toward klassen of that Abteilung.
  final lehrerSpec = <Map<String, dynamic>>[
    {
      'sn': 'MUE',
      'vn': 'Anna',
      'nn': 'Müller',
      'fs': ['M', 'PH'],
      'wh': 25.0,
      'abt': 'BG',
    },
    {
      'sn': 'SCH',
      'vn': 'Peter',
      'nn': 'Schmidt',
      'fs': ['D', 'GES'],
      'wh': 25.0,
      'abt': 'BG',
    },
    {
      'sn': 'MAY',
      'vn': 'Klara',
      'nn': 'Mayer',
      'fs': ['E', 'D'],
      'wh': 22.0,
      'abt': 'FO',
    },
    {
      'sn': 'FIS',
      'vn': 'Thomas',
      'nn': 'Fischer',
      'fs': ['ET', 'IT'],
      'wh': 26.0,
      'abt': 'E',
    },
    {
      'sn': 'BAU',
      'vn': 'Sabine',
      'nn': 'Bauer',
      'fs': ['M', 'IT'],
      'wh': 24.0,
      'abt': 'E',
    },
    {
      'sn': 'HOF',
      'vn': 'Michael',
      'nn': 'Hofmann',
      'fs': ['SP', 'GES'],
      'wh': 18.0,
      'abt': 'BG',
    },
    {
      'sn': 'WAG',
      'vn': 'Julia',
      'nn': 'Wagner',
      'fs': ['E', 'G'],
      'wh': 22.0,
      'abt': 'WG',
    },
    {
      'sn': 'BEC',
      'vn': 'Robert',
      'nn': 'Becker',
      'fs': ['MT', 'PH'],
      'wh': 25.0,
      'abt': 'ME',
    },
    {
      'sn': 'WOL',
      'vn': 'Eva',
      'nn': 'Wolf',
      'fs': ['CH', 'M'],
      'wh': 20.0,
      'abt': 'BG',
    },
    {
      'sn': 'KOE',
      'vn': 'Stefan',
      'nn': 'König',
      'fs': ['BWL', 'RW'],
      'wh': 26.0,
      'abt': 'IK',
    },
    {
      'sn': 'SCM',
      'vn': 'Nina',
      'nn': 'Schumacher',
      'fs': ['D', 'REL'],
      'wh': 18.0,
      'abt': 'FO',
    },
    {
      'sn': 'HUB',
      'vn': 'Markus',
      'nn': 'Huber',
      'fs': ['ET', 'MT'],
      'wh': 24.0,
      'abt': 'E',
    },
    {
      'sn': 'NEU',
      'vn': 'Christine',
      'nn': 'Neumann',
      'fs': ['M', 'IT'],
      'wh': 22.0,
      'abt': 'E',
    },
    {
      'sn': 'WEI',
      'vn': 'Andreas',
      'nn': 'Weiß',
      'fs': ['SP', 'BWL'],
      'wh': 20.0,
      'abt': 'WG',
    },
    {
      'sn': 'GRO',
      'vn': 'Lisa',
      'nn': 'Groß',
      'fs': ['E', 'KU'],
      'wh': 18.0,
      'abt': 'BG',
    },
    {
      'sn': 'KLE',
      'vn': 'Frank',
      'nn': 'Klein',
      'fs': ['G', 'GES'],
      'wh': 18.0,
      'abt': 'WG',
    },
    {
      'sn': 'SOM',
      'vn': 'Petra',
      'nn': 'Sommer',
      'fs': ['CH', 'PH'],
      'wh': 22.0,
      'abt': 'TG',
    },
    {
      'sn': 'WIN',
      'vn': 'Daniel',
      'nn': 'Winter',
      'fs': ['IT', 'M'],
      'wh': 24.0,
      'abt': 'TG',
    },
    {
      'sn': 'HAE',
      'vn': 'Karin',
      'nn': 'Härtel',
      'fs': ['D', 'E'],
      'wh': 20.0,
      'abt': 'FO',
    },
    {
      'sn': 'JAE',
      'vn': 'Oliver',
      'nn': 'Jäger',
      'fs': ['MT', 'ET'],
      'wh': 25.0,
      'abt': 'ME',
    },
  ];

  final lehrerDocs = <Map<String, dynamic>>[];
  final lehrerIds = <String, String>{}; // shortName → id
  for (final l in lehrerSpec) {
    final id = 'lehrer-${(l['sn'] as String).toLowerCase()}';
    lehrerIds[l['sn'] as String] = id;
    lehrerDocs.add({
      '_id': id,
      '!doc_type': 'lehrer',
      'shortName': l['sn'],
      'vorname': l['vn'],
      'name': l['nn'],
      'color': abteilungColor[l['abt'] as String]!,
      'weeklyHours': l['wh'],
      'fachIds': [for (final s in (l['fs'] as List)) fachIds[s]!],
    });
  }

  // ── Klassen ─────────────────────────────────────────────────────────────
  // name, klassenRaum (optional, null = inherit-not-set), abt.
  // Klassen of the same Abteilung end up adjacent under the wall's
  // alphabetic default ordering (BG24/25/26 cluster, E… cluster, …), so the
  // shared Abteilung colour reads as a horizontal band on the wall.
  final klasseSpec = <Map<String, dynamic>>[
    {'n': 'EBT', 'r': 'R101', 'abt': 'E'},
    {'n': 'EIT', 'r': 'R102', 'abt': 'E'},
    {'n': 'EEG', 'r': 'R103', 'abt': 'E'},
    {'n': 'BG24', 'r': 'R201', 'abt': 'BG'},
    {'n': 'BG25', 'r': 'R202', 'abt': 'BG'},
    {'n': 'BG26', 'r': 'R203', 'abt': 'BG'},
    {'n': 'FOT261', 'r': 'R104', 'abt': 'FO'},
    {'n': 'FOS261', 'r': 'R105', 'abt': 'FO'},
    {'n': 'TG241', 'r': 'R204', 'abt': 'TG'},
    {'n': 'TG251', 'r': null, 'abt': 'TG'}, // no Klassenraum → inherit fallback
    {'n': 'TG261', 'r': 'LAB1', 'abt': 'TG'},
    {'n': 'WG251', 'r': 'R201', 'abt': 'WG'},
    {'n': 'WG261', 'r': 'R202', 'abt': 'WG'},
    {'n': 'IK11', 'r': null, 'abt': 'IK'}, // no Klassenraum
    {'n': 'IK21', 'r': 'R105', 'abt': 'IK'},
    {'n': 'ME11', 'r': 'WS1', 'abt': 'ME'},
    {'n': 'ME21', 'r': 'WS2', 'abt': 'ME'},
  ];

  final klasseDocs = <Map<String, dynamic>>[];
  final klasseIds = <String, String>{}; // name → id
  for (final k in klasseSpec) {
    final id = 'klasse-${(k['n'] as String).toLowerCase()}';
    klasseIds[k['n'] as String] = id;
    klasseDocs.add({
      '_id': id,
      '!doc_type': 'klasse',
      'name': k['n'],
      'color': abteilungColor[k['abt'] as String]!,
      if (k['r'] != null) 'klassenRaumId': raumIds[k['r']],
    });
  }

  // ── Attribute system (matches migration v4 seeded ids) ─────────────────
  final attrCatDocs = <Map<String, dynamic>>[
    {
      '_id': 'attrcat-halbjahr',
      '!doc_type': 'attributeCategory',
      'name': 'Halbjahr',
      'order': 1.0,
    },
    {
      '_id': 'attrcat-woche',
      '!doc_type': 'attributeCategory',
      'name': 'Woche',
      'order': 2.0,
    },
    {
      '_id': 'attrcat-ausbildungsjahr',
      '!doc_type': 'attributeCategory',
      'name': 'Ausbildungsjahr',
      'order': 3.0,
    },
  ];
  final attrDocs = <Map<String, dynamic>>[
    {
      '_id': 'attr-halbjahr-1',
      '!doc_type': 'attribute',
      'categoryId': 'attrcat-halbjahr',
      'name': '1.Hj',
      'factor': 0.5,
      'order': 1.0,
    },
    {
      '_id': 'attr-halbjahr-2',
      '!doc_type': 'attribute',
      'categoryId': 'attrcat-halbjahr',
      'name': '2.Hj',
      'factor': 0.5,
      'order': 2.0,
    },
    {
      '_id': 'attr-woche-a',
      '!doc_type': 'attribute',
      'categoryId': 'attrcat-woche',
      'name': 'A-W',
      'factor': 0.5,
      'order': 1.0,
    },
    {
      '_id': 'attr-woche-b',
      '!doc_type': 'attribute',
      'categoryId': 'attrcat-woche',
      'name': 'B-W',
      'factor': 0.5,
      'order': 2.0,
    },
    {
      '_id': 'attr-ausbjahr-1',
      '!doc_type': 'attribute',
      'categoryId': 'attrcat-ausbildungsjahr',
      'name': '1',
      'factor': 0.33,
      'order': 1.0,
    },
    {
      '_id': 'attr-ausbjahr-2',
      '!doc_type': 'attribute',
      'categoryId': 'attrcat-ausbildungsjahr',
      'name': '2',
      'factor': 0.33,
      'order': 2.0,
    },
    {
      '_id': 'attr-ausbjahr-3',
      '!doc_type': 'attribute',
      'categoryId': 'attrcat-ausbildungsjahr',
      'name': '3',
      'factor': 0.33,
      'order': 3.0,
    },
    {
      '_id': 'attr-ausbjahr-4',
      '!doc_type': 'attribute',
      'categoryId': 'attrcat-ausbildungsjahr',
      'name': '4',
      'factor': 0.15,
      'order': 4.0,
    },
  ];

  // ── Stunden generation ─────────────────────────────────────────────────
  // Invariants:
  //   - at most one Stunde per (klasseId, day, slot, teacherId)
  //   - We track occupied (klasse, day, slot, teacher) and per-cell teacher
  //     sets to allow multi-teacher slots only when teachers differ.
  // Conflicts are deliberately introduced for testing visuals; tracked in
  // separate sets so we can keep them sparse and explainable.

  final stundeDocs = <Map<String, dynamic>>[];
  int stundeCounter = 0;
  String nextStundeId() =>
      'stunde-${(++stundeCounter).toString().padLeft(5, '0')}';

  // Per (klasse, day, slot) → teachers already placed
  final cellTeachers = <String, Set<String>>{};
  // Per (teacher, day, slot) → klassen the teacher is currently in
  final teacherSlot = <String, Set<String>>{};
  // Per (raum, day, slot) → cells (klasseId) holding that room
  final raumSlot = <String, Set<String>>{};

  String cellKey(String klasse, int d, int s) => '$klasse|$d|$s';
  String tsKey(String teacher, int d, int s) => '$teacher|$d|$s';
  String rsKey(String raum, int d, int s) => '$raum|$d|$s';

  bool slotEmpty(String klasse, int d, int s) =>
      !(cellTeachers[cellKey(klasse, d, s)]?.isNotEmpty ?? false);

  // Place a single Stunde into the indices. Returns the new Stunde doc, or
  // null if the placement would violate the unique-teacher-per-cell rule.
  // Conflict checks are *not* enforced here — the caller decides.
  Map<String, dynamic>? place({
    required String klasse,
    required int day,
    required int slot,
    required String teacher,
    String? fach,
    String? raum, // null → inherits klasse.klassenRaumId
    String? couplingGroupId,
    List<String> attributeIds = const [],
  }) {
    final ck = cellKey(klasse, day, slot);
    final teachers = cellTeachers.putIfAbsent(ck, () => <String>{});
    if (teachers.contains(teacher)) return null; // hard invariant
    teachers.add(teacher);
    teacherSlot
        .putIfAbsent(tsKey(teacher, day, slot), () => <String>{})
        .add(klasse);
    // Effective room for collision tracking — inherits if `raum` is null.
    final effRaumName = raum;
    if (effRaumName != null) {
      raumSlot
          .putIfAbsent(rsKey(effRaumName, day, slot), () => <String>{})
          .add(klasse);
    }
    final doc = <String, dynamic>{
      '_id': nextStundeId(),
      '!doc_type': 'stunde',
      'klasseId': klasseIds[klasse]!,
      'day': day,
      'slot': slot,
      'teacherId': lehrerIds[teacher]!,
      if (fach != null) 'fachId': fachIds[fach]!,
      if (raum != null) 'raumId': raumIds[raum]!,
      'couplingGroupId': ?couplingGroupId,
      'attributeIds': attributeIds,
    };
    stundeDocs.add(doc);
    return doc;
  }

  final klassenNames = klasseSpec.map((k) => k['n'] as String).toList();

  // Random fill is run *after* all intentional placements below so it sees
  // their teacher / room bookings as busy and avoids accidental conflicts.
  void runRandomFill() {
    for (final kn in klassenNames) {
      final isGym =
          kn.startsWith('BG') ||
          kn.startsWith('TG') ||
          kn.startsWith('WG') ||
          kn.startsWith('FO');
      final isTech =
          kn.startsWith('E') ||
          kn.startsWith('ME') ||
          kn.startsWith('TG') ||
          kn.startsWith('FOT');
      final isBiz =
          kn.startsWith('WG') || kn.startsWith('IK') || kn.startsWith('FOS');

      final preferred = <String>[
        'MUE',
        'SCH',
        'MAY',
        'WAG',
        'HAE',
        'HOF',
        'SCM',
        'KLE',
        'GRO',
        if (isTech) ...['FIS', 'HUB', 'BEC', 'JAE', 'SOM', 'WIN', 'BAU', 'NEU'],
        if (isGym) ...['WOL', 'WEI', 'NEU'],
        if (isBiz) ...['KOE', 'WEI', 'BAU'],
      ];
      final pool = <String>[];
      for (final t in preferred) {
        if (!pool.contains(t)) pool.add(t);
      }

      final allCells = <List<int>>[
        for (var d = 1; d <= daysPerWeek; d++)
          for (var s = 1; s <= slotsPerDay; s++) [d, s],
      ];
      allCells.shuffle(rng);
      final targetFill = 22 + rng.nextInt(6); // 22..27 cells filled
      // Count cells already filled by intentional placements toward the target.
      var placed = 0;
      for (var d = 1; d <= daysPerWeek; d++) {
        for (var s = 1; s <= slotsPerDay; s++) {
          if (!slotEmpty(kn, d, s)) placed++;
        }
      }
      final klasseEntry = klasseSpec.firstWhere((e) => e['n'] == kn);
      final inheritedRoom = klasseEntry['r'] as String?;
      for (final c in allCells) {
        if (placed >= targetFill) break;
        final d = c[0], s = c[1];
        if (!slotEmpty(kn, d, s)) continue;
        final inheritedBlocked =
            inheritedRoom != null &&
            (raumSlot[rsKey(inheritedRoom, d, s)] ?? const <String>{})
                .isNotEmpty;
        final shuffled = List<String>.from(pool)..shuffle(rng);
        String? teacher;
        for (final t in shuffled) {
          final busy =
              (teacherSlot[tsKey(t, d, s)] ?? const <String>{}).isNotEmpty;
          if (busy) continue;
          teacher = t;
          break;
        }
        if (teacher == null) continue;
        final lehrerEntry = lehrerSpec.firstWhere((l) => l['sn'] == teacher);
        final fs = (lehrerEntry['fs'] as List).cast<String>();
        final fach = fs[rng.nextInt(fs.length)];
        String? raum;
        final inheritedFree = inheritedRoom != null && !inheritedBlocked;
        final wantExplicit =
            rng.nextInt(100) < 30 || !inheritedFree || fach == 'SP';
        if (wantExplicit) {
          final List<String> candidates;
          if ((fach == 'ET' || fach == 'IT' || fach == 'MT') &&
              rng.nextInt(2) == 0) {
            candidates = ['LAB1', 'LAB2', 'WS1', 'WS2'];
          } else if (fach == 'SP') {
            candidates = ['TURN'];
          } else {
            candidates = raeume;
          }
          final shuffledRooms = List<String>.from(candidates)..shuffle(rng);
          for (final r in shuffledRooms) {
            if ((raumSlot[rsKey(r, d, s)] ?? const <String>{}).isEmpty) {
              raum = r;
              break;
            }
          }
          if (raum == null) continue;
        }
        final r = place(
          klasse: kn,
          day: d,
          slot: s,
          teacher: teacher,
          fach: fach,
          raum: raum,
        );
        if (r != null) {
          placed++;
          if (raum == null && inheritedRoom != null) {
            raumSlot
                .putIfAbsent(rsKey(inheritedRoom, d, s), () => <String>{})
                .add(kn);
          }
        }
      }
    }
  }

  // ── Multi-teacher cells (2 teachers same slot, same klasse) ────────────
  // Pick a few klassen and an existing single-teacher cell; add a co-teacher.
  // (d/s are 1-based — see SanityChecker._checkDayInRange/_checkSlotInRange)
  final multiTargets = <Map<String, dynamic>>[
    {
      'k': 'EBT',
      'd': 2,
      's': 3,
      't1': 'FIS',
      't2': 'HUB',
      'fach': 'ET',
      'raum': 'LAB1',
    },
    {
      'k': 'EIT',
      'd': 3,
      's': 4,
      't1': 'BAU',
      't2': 'NEU',
      'fach': 'IT',
      'raum': 'LAB2',
    },
    {
      'k': 'ME11',
      'd': 4,
      's': 2,
      't1': 'BEC',
      't2': 'JAE',
      'fach': 'MT',
      'raum': 'WS1',
    },
    {
      'k': 'FOT261',
      'd': 1,
      's': 5,
      't1': 'HUB',
      't2': 'FIS',
      'fach': 'ET',
      'raum': 'LAB1',
    },
    {
      'k': 'BG26',
      'd': 5,
      's': 1,
      't1': 'SOM',
      't2': 'WOL',
      'fach': 'CH',
      'raum': null,
    },
  ];
  // These run before the random fill, so the target cell is always empty.
  for (final m in multiTargets) {
    final k = m['k'] as String;
    final d = m['d'] as int, s = m['s'] as int;
    place(
      klasse: k,
      day: d,
      slot: s,
      teacher: m['t1'] as String,
      fach: m['fach'] as String?,
      raum: m['raum'] as String?,
    );
    place(
      klasse: k,
      day: d,
      slot: s,
      teacher: m['t2'] as String,
      fach: m['fach'] as String?,
      raum: m['raum'] as String?,
    );
  }

  // ── Cross-class couplings ──────────────────────────────────────────────
  // Each coupling shares a couplingGroupId across N stunden in N different
  // klassen, same (day, slot). Teacher may be shared (typical "Sport coed"
  // style) or different per klasse (typical "Religion split").
  // Note: conflict detection flags every cross-class teacher placement as a
  // conflict, *including* coupled stunden. So a coupling with a shared
  // teacher will paint a red border on every member. To keep the wall
  // pleasant, we only include couplings whose teachers differ per klasse
  // (no red borders) and one shared-teacher coupling for visual variety.
  final couplings = <Map<String, dynamic>>[
    // Religion: BG25 + WG251 + FOS261 with three different teachers — no
    // teacher conflict, just a coupling badge / outline.
    {
      'cg': 'cg-rel-mi-1',
      'cells': [
        {'k': 'BG25', 't': 'SCM'},
        {'k': 'WG251', 't': 'KLE'},
        {'k': 'FOS261', 't': 'SCH'},
      ],
      'd': 3,
      's': 1,
      'fach': 'REL',
      'raum': null,
    },
    // IT lab: EIT + EBT share teacher FIS in LAB2 on Mon slot 6 — this one
    // *does* paint a red border on both members (shared teacher), which is
    // the realistic visual for a lab combo coupling.
    {
      'cg': 'cg-it-mo-6',
      'cells': [
        {'k': 'EIT', 't': 'FIS'},
        {'k': 'EBT', 't': 'FIS'},
      ],
      'd': 1,
      's': 6,
      'fach': 'IT',
      'raum': 'LAB2',
    },
  ];
  for (final c in couplings) {
    final d = c['d'] as int, s = c['s'] as int;
    for (final cell in (c['cells'] as List).cast<Map<String, dynamic>>()) {
      final k = cell['k'] as String;
      final t = cell['t'] as String;
      // If the cell already has a different occupant for this teacher slot,
      // skip the coupling member rather than violate invariants.
      if ((cellTeachers[cellKey(k, d, s)] ?? const <String>{}).contains(t)) {
        continue;
      }
      // If cell already has a different teacher, leave it — couplings are
      // visual aids, not strict cleanups.
      place(
        klasse: k,
        day: d,
        slot: s,
        teacher: t,
        fach: c['fach'] as String?,
        raum: c['raum'] as String?,
        couplingGroupId: c['cg'] as String,
      );
    }
  }

  // ── Collapsed pairs (odd-start, same content, same teacher) ────────────
  // Pairs must start at an odd 1-based slot (1, 3, 5, 7); the pair occupies
  // (s, s+1) and renders as a single collapsed Plättchen.
  final pairs = <Map<String, dynamic>>[
    {'k': 'EBT', 'd': 3, 's': 1, 't': 'MUE', 'fach': 'M', 'raum': null},
    {'k': 'EIT', 'd': 4, 's': 1, 't': 'MAY', 'fach': 'E', 'raum': null},
    {'k': 'TG251', 'd': 2, 's': 3, 't': 'BAU', 'fach': 'M', 'raum': null},
    {'k': 'IK21', 'd': 5, 's': 3, 't': 'KOE', 'fach': 'BWL', 'raum': null},
    {'k': 'ME21', 'd': 1, 's': 5, 't': 'BEC', 'fach': 'MT', 'raum': 'WS2'},
    {'k': 'FOS261', 'd': 2, 's': 5, 't': 'HAE', 'fach': 'D', 'raum': null},
  ];
  // Runs before random fill — both slots are empty when we place.
  for (final p in pairs) {
    final k = p['k'] as String;
    final d = p['d'] as int, s = p['s'] as int;
    for (final ss in [s, s + 1]) {
      place(
        klasse: k,
        day: d,
        slot: ss,
        teacher: p['t'] as String,
        fach: p['fach'] as String?,
        raum: p['raum'] as String?,
      );
    }
  }

  // ── Deliberate conflicts for visual testing ────────────────────────────
  // One teacher conflict and one room conflict — enough to exercise the
  // collision visuals without flooding the wall in red/orange.

  // Teacher conflict: KOE in WG261 AND IK21 on Mi slot 5.
  for (final k in ['WG261', 'IK21']) {
    place(klasse: k, day: 3, slot: 5, teacher: 'KOE', fach: 'BWL');
  }

  // Room conflict via klassenRaum inheritance: BG24 (klassenRaum R201) and
  // WG251 (klassenRaum R201) both have an inheriting stunde at Thu slot 2.
  for (final spec in [
    {'k': 'BG24', 't': 'KLE', 'fach': 'GES'},
    {'k': 'WG251', 't': 'WAG', 'fach': 'E'},
  ]) {
    final k = spec['k'] as String;
    place(
      klasse: k,
      day: 4,
      slot: 2,
      teacher: spec['t'] as String,
      fach: spec['fach'] as String,
    );
  }

  // ── Random fill (runs last, around all intentional placements) ─────────
  runRandomFill();

  // ── Sprinkle a few attributes on existing stunden ──────────────────────
  // Marks selected docs with Halbjahr/Woche tags so the badges become visible.
  // Runs after random fill so there are candidates to tag.
  final attrTaggedTargets = <Map<String, dynamic>>[
    {
      'k': 'BG26',
      'tags': ['attr-halbjahr-1'],
    },
    {
      'k': 'BG25',
      'tags': ['attr-woche-a'],
    },
    {
      'k': 'TG261',
      'tags': ['attr-halbjahr-2', 'attr-woche-b'],
    },
    {
      'k': 'EBT',
      'tags': ['attr-ausbjahr-1'],
    },
    {
      'k': 'EIT',
      'tags': ['attr-ausbjahr-1'],
    },
  ];
  for (final t in attrTaggedTargets) {
    final kid = klasseIds[t['k']]!;
    final candidates = stundeDocs
        .where((d) => d['klasseId'] == kid && (d['couplingGroupId'] == null))
        .toList();
    candidates.shuffle(rng);
    for (var i = 0; i < min(4, candidates.length); i++) {
      candidates[i]['attributeIds'] = List<String>.from(t['tags'] as List);
    }
  }

  // ── Migration document (so restore doesn't trigger another migration) ──
  final migrationDoc = <String, dynamic>{
    '_id': '!migration_document',
    '!doc_type': '!migration_document',
    'version': 5,
  };

  // ── Design document (CouchDB views) ────────────────────────────────────
  // Restore deletes every doc not present in the backup, so we need to ship
  // the design doc explicitly — otherwise the views vanish and every screen
  // shows empty data until a migration recreates them (which won't happen
  // because we ship `!migration_document` at the current target version).
  // Mirrors the v5 set defined in StundenplannerMigration.
  Map<String, dynamic> view(String fn) => {'map': fn};
  final designDoc = <String, dynamic>{
    '_id': '_design/stundenplanner',
    'views': {
      'klassenByName': view(
        "function(doc) { if (doc['!doc_type'] === 'klasse') emit(doc.name, null); }",
      ),
      'faecher': view(
        "function(doc) { if (doc['!doc_type'] === 'fach') emit(doc.shortName, null); }",
      ),
      'lehrer': view(
        "function(doc) { if (doc['!doc_type'] === 'lehrer') emit(doc.shortName, null); }",
      ),
      'stundenByKlasse': view(
        "function(doc) { if (doc['!doc_type'] === 'stunde') emit([doc.klasseId, doc.day, doc.slot], null); }",
      ),
      'stundenByTeacherSlot': view(
        "function(doc) { if (doc['!doc_type'] === 'stunde') emit([doc.teacherId, doc.day, doc.slot], doc.klasseId); }",
      ),
      'stundenByCouplingGroup': view(
        "function(doc) { if (doc['!doc_type'] === 'stunde' && doc.couplingGroupId) emit(doc.couplingGroupId, null); }",
      ),
      'raeume': view(
        "function(doc) { if (doc['!doc_type'] === 'raum') emit(doc.name, null); }",
      ),
      'attributeCategoriesByOrder': view(
        "function(doc) { if (doc['!doc_type'] === 'attributeCategory') emit(doc.order, null); }",
      ),
      'attributesByCategory': view(
        "function(doc) { if (doc['!doc_type'] === 'attribute') emit([doc.categoryId, doc.order], null); }",
      ),
      'userWallLayoutByUsername': view(
        "function(doc) { if (doc['!doc_type'] === 'userWallLayout') emit(doc.username, null); }",
      ),
    },
  };

  // ── Project settings ───────────────────────────────────────────────────
  final projectSettings = <String, dynamic>{
    '_id': 'projectSettings',
    '!doc_type': 'projectSettings',
    'schoolYear': '2025/2026',
    'includeSaturday': false,
    'slotsPerDay': slotsPerDay,
  };

  // ── Assemble ───────────────────────────────────────────────────────────
  final allDocs = <Map<String, dynamic>>[
    migrationDoc,
    designDoc,
    projectSettings,
    ...attrCatDocs,
    ...attrDocs,
    ...raumDocs,
    ...fachDocs,
    ...lehrerDocs,
    ...klasseDocs,
    ...stundeDocs,
  ];

  final backup = <String, dynamic>{
    'version': 1,
    'created': DateTime.now().toUtc().toIso8601String(),
    'dbname': 'schuljahr_2025_2026_mock',
    'docs': allDocs,
  };

  final out = File('tools/mock_backup_2025_2026.json');
  out.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(backup));

  // ── Summary ────────────────────────────────────────────────────────────
  final teacherConflicts = teacherSlot.entries
      .where((e) => e.value.length > 1)
      .toList();
  final roomConflicts = raumSlot.entries
      .where((e) => e.value.length > 1)
      .toList();

  stdout
    ..writeln('Wrote ${out.path}')
    ..writeln('  Räume:    ${raumDocs.length}')
    ..writeln('  Fächer:   ${fachDocs.length}')
    ..writeln('  Lehrer:   ${lehrerDocs.length}')
    ..writeln('  Klassen:  ${klasseDocs.length}')
    ..writeln('  Stunden:  ${stundeDocs.length}')
    ..writeln('  Teacher-conflict slots: ${teacherConflicts.length}');
  for (final e in teacherConflicts) {
    stdout.writeln('    ${e.key} → ${e.value}');
  }
  stdout.writeln('  Room-conflict slots:    ${roomConflicts.length}');
  for (final e in roomConflicts) {
    stdout.writeln('    ${e.key} → ${e.value}');
  }
}
