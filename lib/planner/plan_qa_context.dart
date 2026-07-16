/// Grounding for the sidebar's "Frage" intent over the **current plan**
/// (plan.md Item 9): finds the teachers / classes / rooms the question names
/// (simple case-insensitive substring — no LLM needed for this step) and
/// serializes their placed lessons as compact German lines for the prompt.
/// When nothing matches, a per-class/per-teacher count summary is returned so
/// the model can still answer aggregate questions. Read-only by construction —
/// this only *describes* state; the answering prompt keeps the no-edit
/// contract.
///
/// Pure and Flutter-free so it is unit-testable (the sidebar passes the wall
/// model's data in as plain maps).
library;

import '../models/lehrer.dart';
import '../models/stunde.dart';

const _dayAbbrev = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

String _dayLabel(int day) =>
    (day >= 1 && day <= _dayAbbrev.length) ? _dayAbbrev[day - 1] : 'Tag $day';

/// Build the plan excerpt for [question]. [maxLines] caps the output (token
/// budget); a truncation is marked so the model knows the list is incomplete.
/// [klassenRaum] resolves inherited rooms (`stunde.raumId ?? klassenRaum`),
/// mirroring the wall's effective-room rule.
String buildPlanQaContext({
  required String question,
  required Iterable<Stunde> stunden,
  required Iterable<Lehrer> lehrer,
  required Map<String, String> classNames,
  required Map<String, String> roomNames,
  required Map<String, String> fachNames,
  required Map<String, String?> klassenRaum,
  int maxLines = 80,
}) {
  final q = question.toLowerCase();
  bool mentioned(String name) {
    final n = name.trim().toLowerCase();
    return n.length >= 2 && q.contains(n);
  }

  final sorted = [...stunden]
    ..sort((a, b) => a.day != b.day ? a.day - b.day : a.slot - b.slot);

  String lessonLine(Stunde s) {
    final klasse = classNames[s.klasseId] ?? s.klasseId;
    final fach = s.fachId == null ? null : fachNames[s.fachId];
    final raumId = s.raumId ?? klassenRaum[s.klasseId];
    final raum = raumId == null ? null : roomNames[raumId];
    return '  ${_dayLabel(s.day)} ${s.slot}. $klasse'
        '${fach != null ? ' $fach' : ''}'
        '${raum != null ? ' Raum $raum' : ''}';
  }

  void addSection(List<String> out, String header, List<Stunde> own) {
    if (own.isEmpty) {
      out.add('$header keine Stunden im Plan.');
      return;
    }
    out.add(header);
    out.addAll(own.map(lessonLine));
  }

  final lines = <String>[];

  for (final l in lehrer) {
    final id = l.id;
    if (id == null) continue;
    if (!(mentioned(l.shortName) || mentioned(l.name))) continue;
    addSection(
      lines,
      'Lehrkraft ${l.shortName} (${l.name}):',
      [for (final s in sorted) if (s.teacherId == id) s],
    );
  }
  for (final e in classNames.entries) {
    if (!mentioned(e.value)) continue;
    addSection(
      lines,
      'Klasse ${e.value}:',
      [for (final s in sorted) if (s.klasseId == e.key) s],
    );
  }
  for (final e in roomNames.entries) {
    if (!mentioned(e.value)) continue;
    addSection(
      lines,
      'Raum ${e.value}:',
      [
        for (final s in sorted)
          if ((s.raumId ?? klassenRaum[s.klasseId]) == e.key) s,
      ],
    );
  }

  if (lines.isEmpty) {
    // Nothing named → counts only, so aggregate questions stay answerable
    // without shipping the whole plan.
    lines.add('Übersicht (Stunden im Plan):');
    final byKlasse = <String, int>{};
    final byTeacher = <String, int>{};
    for (final s in sorted) {
      byKlasse.update(s.klasseId, (n) => n + 1, ifAbsent: () => 1);
      byTeacher.update(s.teacherId, (n) => n + 1, ifAbsent: () => 1);
    }
    for (final e in byKlasse.entries) {
      lines.add('  Klasse ${classNames[e.key] ?? e.key}: ${e.value}');
    }
    final teacherNames = {
      for (final l in lehrer)
        if (l.id != null) l.id!: l.shortName,
    };
    for (final e in byTeacher.entries) {
      lines.add('  Lehrkraft ${teacherNames[e.key] ?? e.key}: ${e.value}');
    }
  }

  if (lines.length > maxLines) {
    return [
      ...lines.take(maxLines),
      '… (gekürzt — weitere Zeilen ausgelassen)',
    ].join('\n');
  }
  return lines.join('\n');
}
