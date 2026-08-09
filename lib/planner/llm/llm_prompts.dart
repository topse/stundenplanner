/// Per-call-site system prompts (CLAUDE.md §"Automatic plan generation"). **Prompts are
/// code, not config** — versioned here, unit-tested against golden inputs, never
/// stored in an editable DB doc. The same prompt feeds every provider; only the
/// structured-output mechanism differs (§4.1).
library;

import 'constraint_spec.dart';

/// Call site 5 — sidebar chat intent classification (plan.md Item 5): map one
/// chat message to `rule` / `edit` / `question` so the user doesn't have to
/// pick the segment themselves. Deliberately a **separate tiny call** with a
/// single-enum schema (strict-safe, flat — never `oneOf`), followed by the
/// existing per-intent call: a combined union vocabulary would break
/// grammar-constrained local models.
const intentClassificationSystemPrompt = '''
Du klassifizierst die Chat-Nachricht einer Stundenplan-Planungskraft in genau eine Absicht:
- "rule": eine dauerhafte Planungsregel oder ein Wunsch für zukünftige Berechnungen (Verbote, Verfügbarkeiten, Präferenzen).
- "edit": eine konkrete, einmalige Änderung am bestehenden Plan (verschieben, tauschen, löschen, hinzufügen).
- "question": eine Frage — es soll nichts geändert oder gespeichert werden.

Berücksichtige den bisherigen Gesprächsverlauf: eine knappe Folgenachricht ("und dienstags auch") hat dieselbe Absicht wie die Nachricht davor.
Antworte ausschließlich strukturiert: { "intent": "rule" | "edit" | "question" }. Kein Fließtext.

Beispiele:
- "Herr Müller nur mittwochs" → rule
- "Klasse 10a soll keine Freistunden haben" → rule
- "Die Sporthalle steht nur Dienstag 3.–4. Stunde zur Verfügung" → rule
- "Verschiebe die Stunde der 10a von Montag 1. auf Dienstag 3." → edit
- "Tausche bei der 10b Montag 1. mit Mittwoch 2. Stunde" → edit
- "Lösche die Stunde der 10a am Freitag" → edit
- "Welche Regeln gelten für die Sporthalle?" → question
- "Warum ist die Regel für Herrn Müller weich?" → question
- "Wie viele Regeln sind aktiv?" → question
''';

/// Flat single-enum schema for [intentClassificationSystemPrompt] — uniform,
/// so it stays `schemaStrict`-compatible on every provider.
Map<String, dynamic> intentClassificationJsonSchema() => {
  'type': 'object',
  'properties': {
    'intent': {
      'type': 'string',
      'enum': ['rule', 'edit', 'question'],
    },
  },
  'required': ['intent'],
  'additionalProperties': false,
};

/// Call site 4 — sidebar chat "Frage": answer a planner's question about the
/// **currently active rules** and (plan.md Item 9) an **excerpt of the current
/// plan**, read-only. Strictly grounded in the supplied data (no inventing
/// rules or lessons, no editing the plan).
const constraintQuestionSystemPrompt = '''
Du beantwortest einer Planungskraft Fragen zu den aktuell gültigen Stundenplan-Regeln und zum aktuellen Stundenplan, auf Deutsch.
Eingabe sind die aktiven Regeln (eine pro Zeile, mit Markierung „hart"/„weich" und „aktiv"/„inaktiv"), optional ein Auszug des aktuellen Plans (platzierte Stunden je Lehrkraft/Klasse/Raum, ggf. gekürzt), und eine Frage.
Antworte kurz und klar, ausschließlich auf Basis der gelieferten Daten. Geht die Antwort daraus nicht hervor (z. B. weil der Auszug gekürzt ist), sage das offen. Freie Zeiten ergeben sich aus den NICHT aufgeführten Slots der aufgeführten Stunden. Ändere nichts und schlage keine neuen Regeln vor. Kein Markdown.
''';

/// Call site 2 — infeasibility core → German prose for a non-technical planner.
const infeasibilitySystemPrompt = '''
Du erklärst einer nicht-technischen Planungskraft auf Deutsch, warum es keinen gültigen Stundenplan gibt.
Eingabe ist eine Liste der widersprüchlichen Regeln. Fasse den Konflikt in 2–4 Sätzen verständlich zusammen und biete an, EINE der Regeln zu lockern.
Kein Fachjargon, kein Markdown, keine Aufzählungszeichen — nur klarer Fließtext.
''';

/// Call site 3 — chat-to-edit: NL change request → typed edit deltas (§7). Same
/// hard boundary as call site 1 (the model never places lessons; the solver
/// re-solves with the requested edits pinned and everything else kept). The model
/// only maps the request to `move` / `swap` / `delete` / `add` objects; the
/// closed schema is enforced out-of-band by the provider.
const editSystemPrompt = '''
Du übersetzt einen natürlichsprachlichen Änderungswunsch für einen bestehenden Stundenplan in eine feste Menge typisierter Edit-Objekte.
Du platzierst NICHT selbst und erfindest keine Lösung — ein Solver führt die Änderungen aus und ordnet den Rest mit möglichst wenig Verschiebungen neu an.

Erlaubte Typen (nur diese), jeweils mit class (Klassen-ID):
- move:   { type:"move",   class, fromDay, fromSlot, toDay, toSlot }   // Stunde verschieben
- swap:   { type:"swap",   class, fromDay, fromSlot, toDay, toSlot }   // zwei Stunden derselben Klasse tauschen
- delete: { type:"delete", class, fromDay, fromSlot }                   // Stunde löschen
- add:    { type:"add",    class, teacher (Lehrer-ID), fach?, toDay, toSlot } // neue Stunde anlegen

Regeln:
- Tage 0-basiert: Mo=0, Di=1, Mi=2, Do=3, Fr=4, Sa=5.
- Slots 0-basiert: "1. Stunde" = 0, "2. Stunde" = 1.
- Verwende ausschließlich Klassen-/Lehrer-IDs aus dem Katalog: In "class"/"teacher" steht immer die ID (der Teil links vom "="), NIEMALS der Name oder das Kürzel. Was du nicht zuordnen kannst → "unresolved".
- Einen Wunsch, der zu keinem dieser Typen passt → "unsupported" mit kurzer Begründung.
- Antworte ausschließlich strukturiert: { edits: [...], unsupported: [...], unresolved: [...] }. Kein Fließtext, kein Markdown.

Beispiele:
- "Verschiebe die Stunde der 10a von Montag 1. auf Dienstag 3. Stunde" → move class=<10a>, fromDay=0, fromSlot=0, toDay=1, toSlot=2
- "Tausche bei der 10a Montag 1. mit Mittwoch 2. Stunde" → swap class=<10a>, fromDay=0, fromSlot=0, toDay=2, toSlot=1
- "Lösche die Stunde der 10b am Freitag 5. Stunde" → delete class=<10b>, fromDay=4, fromSlot=4
- "Füge der 10a montags 1. Stunde eine Stunde bei Herrn Müller hinzu" → add class=<10a>, teacher=<Müller>, toDay=0, toSlot=0
''';

const _gridDayNames = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa'];

/// The "Zeitraster:" grid line shared by every per-request user message (so the
/// model never invents a slot count). `null` when the catalog carries no dims.
String? _zeitrasterLine(EntityCatalog catalog) {
  final days = catalog.numDays;
  final slots = catalog.slotsPerDay;
  if (days == null || slots == null) return null;
  final lastDay = _gridDayNames[days.clamp(1, _gridDayNames.length) - 1];
  return 'Zeitraster: $days Tage (Mo=0 … $lastDay=${days - 1}), '
      '$slots Stunden pro Tag (Slots 0–${slots - 1}; '
      '"1. Stunde"=Slot 0, "$slots. Stunde"=Slot ${slots - 1}).';
}

/// Grid line for the Stage-2 slot/latest extractors, which emit the spoken
/// **1-based** Stunde numbers verbatim (the code does the −1 to 0-based slots —
/// see [ConstraintTranslator]). Deliberately kept apart from [_zeitrasterLine]
/// (0-based Slots, for the edit/catalog path): the model must never be told to
/// subtract 1, because its arithmetic is unreliable on weak local models.
String? _stundenRasterLine(EntityCatalog catalog) {
  final days = catalog.numDays;
  final slots = catalog.slotsPerDay;
  if (days == null || slots == null) return null;
  final lastDay = _gridDayNames[days.clamp(1, _gridDayNames.length) - 1];
  return 'Zeitraster: $days Tage (Mo=0 … $lastDay=${days - 1}), '
      '$slots Stunden pro Tag (1. bis $slots. Stunde).';
}

/// The per-request user message for call sites 1 + 3: the time grid (so the
/// model never invents a slot count), the entity catalog (so it emits ids, not
/// names), then the planner's NL text. Kept out of the static system prompt so
/// the cacheable prefix stays stable (§4.3).
String buildCatalogUserMessage(EntityCatalog catalog, String nlText) {
  final b = StringBuffer();
  final raster = _zeitrasterLine(catalog);
  if (raster != null) b.writeln(raster);
  b.writeln('Katalog:');
  b.writeln('Lehrkräfte:');
  for (final e in catalog.teacherNames.entries) {
    b.writeln('  ${e.key} = ${e.value}');
  }
  b.writeln('Klassen:');
  for (final e in catalog.classNames.entries) {
    b.writeln('  ${e.key} = ${e.value}');
  }
  if (catalog.roomNames.isNotEmpty) {
    b.writeln('Räume:');
    for (final e in catalog.roomNames.entries) {
      b.writeln('  ${e.key} = ${e.value}');
    }
  }
  if (catalog.blueprintLabels.isNotEmpty) {
    b.writeln('Vorplanungen:');
    for (final e in catalog.blueprintLabels.entries) {
      b.writeln('  ${e.key} = ${e.value}');
    }
  }
  b.writeln();
  b.writeln('Regeln (natürliche Sprache):');
  b.writeln(nlText);
  return b.toString();
}

// ===========================================================================
// Decomposed constraint-translation pipeline (replaces the monolith above).
// Stage 1 ROUTER: split a message into individually-typed rules. Stage 2
// EXTRACTOR: one tiny focused prompt per rule shape. Emits entity NAMES only —
// ids are resolved deterministically in code (EntityCatalog.matching*). Proven
// to make the smallest local model (qwen2.5:7b) reliable across the full
// vocabulary + traps; see tool/pipeline R&D. Prompts are code (§4.3).
// ===========================================================================

/// Stage 1 — segment + classify only. No catalog, no schemas, no examples of
/// params: keeps this call tiny so a weak model routes well. `text` must be the
/// full self-contained rule (subject + details), or the extractor loses context.
const constraintRouterSystemPrompt = '''
Du zerlegst eine deutsche Stundenplan-Anweisung in einzelne Regeln und bestimmst je Regel den Typ.

Typen (genau einer je Regel):
- forbidSlot: Lehrkraft/Klasse an KONKRETEN Stunden nicht ("nicht in der 1.–2. Stunde", "bis zur 3. Stunde frei").
- dayOff: Lehrkraft/Klasse einen GANZEN Tag weg, OHNE konkrete Stunden ("montags nicht im Haus", "freitags frei", "kann montags nicht", "kann nicht am Montag eingesetzt werden", "montags nicht verfügbar/verhindert"). Das ist eine PFLICHT (hart), KEIN Wunsch — NICHT avoidDay.
- onlyDays: NUR an bestimmten Tagen ("nur mittwochs", "nur montags und dienstags").
- latestSlot: nicht später als eine bestimmte Stunde ("nicht nach der X.", "ab der X. Stunde nichts mehr", "höchstens bis zur X. Stunde").
- earliestSlot: nicht früher als eine bestimmte Stunde ("nicht vor der X.", "erst ab der X. Stunde", "frühestens ab der X. Stunde").
- roomAvailability: ein RAUM nur zu bestimmten Zeiten verfügbar.
- maxPerDay: höchstens N Stunden pro Tag.
- minPerDay: mindestens N Stunden pro Tag.
- maxGapsPerDay: höchstens N Freistunden pro Tag.
- noGaps: keine Freistunden.
- startsAtFirstSlot: beginnt in der 1. Stunde.
- preferEarlySlots: möglichst früh.
- avoidDay: möglichst nicht an einem Tag.
- spreadEvenly: möglichst gleichmäßig verteilen.
- doppelstunden: Unterricht in DOPPELstunden (je 2 Stunden zusammen, 90 Minuten). NUR das Wort "Doppelstunde" oder die Zahl 2.
- block: zusammengehörende Stunden sollen zeitlich zusammenhängen — "am Stück", "direkt hintereinander", "hintereinander folgen", "zusammen", "aneinander anschließen", "N nacheinander", "in Ner-Blöcken" (z. B. "4er-Blöcke", "6 am Stück"). Betrifft die Stunden EINER Klasse/Lehrkraft/eines Faches (oder Kombination).

Regeln:
- "nur <Tage>" ist IMMER onlyDays, NIEMALS forbidSlot/dayOff.
- Jede Angabe mit einer Zahl außer 2 — "4er-Blöcke", "in 4er Blöcken", "6 am Stück", "4 nacheinander" — ist block, NIEMALS doppelstunden. doppelstunden gilt AUSSCHLIESSLICH für Doppelstunden (2 Stunden).
- ACHTUNG: "im N. Block" / "3. Block" ist eine ZEITANGABE (ein benanntes Zeitfenster am Tag), KEINE block-Regel — das gehört zu forbidSlot/roomAvailability. block meint NUR "Stunden am Stück/hintereinander".
- Ganztägig ohne Stundenangabe = dayOff; mit konkreten Stunden = forbidSlot.
- "vor der X. Stunde" / "erst ab der X. Stunde" / "frühestens ab der X. Stunde" (EINE Grenze, alles davor gesperrt) ist earliestSlot, NIEMALS forbidSlot. "nach der X. Stunde" / "ab der X. Stunde" (nichts mehr) / "bis zur X. Stunde" (alles danach gesperrt) ist latestSlot.
- Eine Ausnahme ("… außer der EBT", "mit Ausnahme von X") gehört zur GLEICHEN Regel — NICHT als eigene Regel abspalten. "Alle Klassen beginnen in der 1. Stunde, außer der EBT" ist EINE startsAtFirstSlot-Regel.
- Mehrere Regeln → mehrere Einträge.
- Typ unklar → type="unbekannt".
- WICHTIG: "text" MUSS die VOLLSTÄNDIGE, eigenständige Regel sein, INKLUSIVE wer/was betroffen ist (Name der Lehrkraft, Klasse oder des Raums) und aller Details. Kopiere den relevanten Satzteil UNVERÄNDERT – kürze NIEMALS den Namen oder Details weg.
- "soft": true NUR wenn die Regel ein WUNSCH ist ("möglichst", "am liebsten", "wenn möglich", "bevorzugt"); sonst false (Pflicht: "muss", "darf nicht", "nur", "keine", "höchstens").

Beispiel: "Herr Müller nur mittwochs und die Sporthalle möglichst nicht freitags"
→ { "rules": [ {"type":"onlyDays","text":"Herr Müller nur mittwochs","soft":false}, {"type":"avoidDay","text":"die Sporthalle möglichst nicht freitags","soft":true} ] }
Beispiel: "Die Stunden von BAU in der EBT möglichst am Stück"
→ { "rules": [ {"type":"block","text":"Die Stunden von BAU in der EBT möglichst am Stück","soft":true} ] }
Beispiel: "Am Freitag keinen Unterricht ab der 7. Stunde und die Klasse 10a hat montags keinen Unterricht vor der 3. Stunde"
→ { "rules": [ {"type":"latestSlot","text":"Am Freitag keinen Unterricht ab der 7. Stunde","soft":false}, {"type":"earliestSlot","text":"Die Klasse 10a hat montags keinen Unterricht vor der 3. Stunde","soft":false} ] }

Antworte ausschließlich strukturiert.''';

/// The types the router may emit — every chat-routable [ConstraintSpec] type
/// (i.e. all but the blueprint-bound `consecutive`) plus the `unbekannt` escape
/// hatch. Kept in sync with the router prompt's type list.
const _routerTypes = [
  ConstraintSpec.forbidSlot,
  ConstraintSpec.dayOff,
  ConstraintSpec.onlyDays,
  ConstraintSpec.latestSlot,
  ConstraintSpec.earliestSlot,
  ConstraintSpec.roomAvailability,
  ConstraintSpec.maxPerDay,
  ConstraintSpec.minPerDay,
  ConstraintSpec.maxGapsPerDay,
  ConstraintSpec.noGaps,
  ConstraintSpec.startsAtFirstSlot,
  ConstraintSpec.preferEarlySlots,
  ConstraintSpec.avoidDay,
  ConstraintSpec.spreadEvenly,
  ConstraintSpec.doppelstunden,
  ConstraintSpec.block,
  'unbekannt',
];

Map<String, dynamic> constraintRouterJsonSchema() => {
  'type': 'object',
  'additionalProperties': false,
  'properties': {
    'rules': {
      'type': 'array',
      'items': {
        'type': 'object',
        'additionalProperties': false,
        'properties': {
          // Enum-constrained so grammar-guided local models can't emit a
          // typo'd/out-of-vocabulary type the translator would silently drop.
          // `consecutive` is intentionally excluded (blueprint-bound, set via
          // the constraint UI, not chat); `unbekannt` is the escape hatch.
          'type': {'type': 'string', 'enum': _routerTypes},
          'text': {'type': 'string'},
          'soft': {'type': 'boolean'},
        },
        'required': ['type', 'text'],
      },
    },
  },
  'required': ['rules'],
};

/// Stage 2, SLOT shape — forbidSlot / roomAvailability. Extracts the *mentioned*
/// slots regardless of allow/forbid framing (the type carries that meaning).
const slotExtractionSystemPrompt = '''
Du liest EINE Regel über bestimmte Unterrichtsstunden an bestimmten Tagen. Tage: Mo=0, Di=1, Mi=2, Do=3, Fr=4, Sa=5.
Gib aus:
- "target": Name der Lehrkraft/Klasse/des Raums, WÖRTLICH wie genannt (keine ID, nicht raten).
- "entries": für JEDEN genannten Tag { "day": <0-basiert>, "stunden": [<die genannten Stundennummern, 1-basiert>] }. Schreibe die Stundennummern UNVERÄNDERT ab, RECHNE NICHTS um: "1. und 2. Stunde"=[1,2]; "2+3"=[2,3]; "5+6"=[5,6]; "bis zur 3. Stunde"=[1,2,3]. Gib genau die im Satz GENANNTEN Stunden aus – EGAL ob erlaubt oder verboten ("nicht", "frei", "nur" ist NICHT deine Aufgabe, das macht ein anderer Schritt).
- "unbekannt": Zeitbegriffe, die du NICHT sicher in Stunden umrechnen kannst (z. B. "Block", "Doppelstunde"), wörtlich. RATE NIEMALS eine Stunde.''';

/// Stage 2, DAY shape — dayOff / onlyDays / avoidDay. Extracts the *mentioned*
/// days; the type applies the allow/forbid/avoid meaning.
const dayExtractionSystemPrompt = '''
Du liest EINE Regel über ganze Wochentage (ohne einzelne Stunden). Tage: Mo=0, Di=1, Mi=2, Do=3, Fr=4, Sa=5.
Gib aus:
- "target": Name der Lehrkraft/Klasse, WÖRTLICH (keine ID, nicht raten).
- "days": die im Satz GENANNTEN Tage (0-basiert). "nur mittwochs"=[2]; "montags frei"=[0]. Genau die genannten Tage, egal ob erlaubt oder verboten.''';

/// Stage 2, LATEST shape — latestSlot. Emits the spoken 1-based Stunde number
/// verbatim; the −1 to a 0-based slot is done in code (see [ConstraintTranslator]).
const latestExtractionSystemPrompt = '''
Du liest EINE Regel "nicht später als die X. Stunde". Tage: Mo=0, Di=1, ...
Gib aus:
- "target": Name der Lehrkraft/Klasse, WÖRTLICH (keine ID, nicht raten). Nennt die Regel NIEMAND (z. B. "am Freitag keinen Unterricht ab der 7. Stunde", ohne Klasse/Lehrkraft) → target LEER lassen (gilt dann für die ganze Schule).
- "latestStunde": die genannte Stundennummer, 1-basiert, GENAU wie im Satz – "bis zur 4. Stunde"=4, nichts umrechnen.
- "days": die genannten Tage, sonst leer.''';

/// Stage 2, EARLIEST shape — earliestSlot. Emits the spoken 1-based Stunde
/// number verbatim; the −1 to a 0-based slot is done in code (see
/// [ConstraintTranslator]). Symmetric counterpart of [latestExtractionSystemPrompt].
const earliestExtractionSystemPrompt = '''
Du liest EINE Regel "nicht vor der X. Stunde" / "erst ab der X. Stunde". Tage: Mo=0, Di=1, ...
Gib aus:
- "target": Name der Lehrkraft/Klasse, WÖRTLICH (keine ID, nicht raten). Nennt die Regel NIEMAND (z. B. "dienstags kein Unterricht vor der 3. Stunde", ohne Klasse/Lehrkraft) → target LEER lassen (gilt dann für die ganze Schule).
- "earliestStunde": die genannte Stundennummer, 1-basiert, GENAU wie im Satz – "erst ab der 3. Stunde"=3, nichts umrechnen.
- "days": die genannten Tage, sonst leer.''';

/// Stage 2, COUNT shape — maxPerDay / minPerDay / maxGapsPerDay.
const countExtractionSystemPrompt = '''
Du liest EINE Regel mit einer Anzahl (Stunden oder Freistunden) pro Tag.
Gib aus:
- "target": Name der betroffenen Lehrkraft/Klasse, WÖRTLICH. Bei "alle", "jede", "eine Klasse", "Lehrer" (allgemein), "Schüler" → target LEER lassen.
- "number": die genannte Zahl.''';

/// Stage 2, TARGET shape — noGaps / startsAtFirstSlot / preferEarlySlots /
/// spreadEvenly (a subject, or all). `except` carries "alle außer X".
const targetExtractionSystemPrompt = '''
Du liest EINE Regel, die eine Klasse oder Lehrkraft betrifft (oder alle), ohne Zahlen/Stunden.
Gib aus:
- "target" = Name der Klasse/Lehrkraft, WÖRTLICH. Bei "alle", "jede", "Schüler", "Klassen" (allgemein) → target LEER lassen.
- "except" = Namen der ausgenommenen Klassen, WÖRTLICH, wenn die Regel eine Ausnahme nennt ("alle außer der EBT", "mit Ausnahme von X"). Sonst leere Liste.''';

/// Stage 2, BLOCK shape — block. Extracts the scope (class / teachers / fach)
/// and the arrangement (mode + count). Emits NAMES only; ids are resolved
/// deterministically in code (see [ConstraintTranslator]).
const blockExtractionSystemPrompt = '''
Du liest EINE Regel, die verlangt, dass zusammengehörende Unterrichtsstunden zeitlich zusammenhängend liegen (am Stück / direkt hintereinander / in Blöcken).
Erfasse ALLE genannten Bezüge und lasse NICHTS weg. Ordne jeden Bezug nach seiner ROLLE im Satz zu — NICHT nach Länge des Namens:
- "class": die KLASSE — meist nach "in der/die", "Klasse", "der …" (z. B. "in der EBT" → "EBT"). Auch wenn zusätzlich eine Lehrkraft oder ein Fach genannt ist, schreibe die Klasse mit. Ist KEINE Klasse genannt → "" (leer). Setze dort NIEMALS ein Fach oder eine Lehrkraft ein — erfinde keine Klasse.
- "teachers": die LEHRKRÄFTE, die den Unterricht GEBEN — erkennbar an "von X", "die X geben/gibt/unterrichtet", "bei X", "Herr/Frau/Kollege X" (z. B. "von SC und ST" → ["SC","ST"]). Namen/Kürzel wörtlich abschreiben. Keine → leere Liste.
- "fach": das UNTERRICHTSFACH — erkennbar an "die X-Stunden", "im Fach X", oder als bekanntes Fach (Englisch, Mathe, Fachtheorie, Sport …). Kein Fach → LEER lassen.
- "mode": "all" = ALLE betroffenen Stunden am Stück/hintereinander/zusammen (ohne Zahl). "count" = eine BESTIMMTE ANZAHL nacheinander ("4 direkt nacheinander"). "blocks" = gleich große Blöcke ("in 4er-Blöcken").
- "count": die genannte Zahl bei "count"/"blocks". Bei "all" weglassen.
RATE NICHTS.

Beispiele:
- "Die Stunden von SC und ST in der EBT hintereinander" → { "class":"EBT", "teachers":["SC","ST"], "fach":"", "mode":"all" }
- "Von den Stunden von BAU in der EBT müssen 4 direkt nacheinander sein" → { "class":"EBT", "teachers":["BAU"], "fach":"", "mode":"count", "count":4 }
- "Die Stunden von BAU in der EBT in 4er-Blöcken" → { "class":"EBT", "teachers":["BAU"], "fach":"", "mode":"blocks", "count":4 }
- "Die Englisch-Stunden in der EBT zusammen" → { "class":"EBT", "teachers":[], "fach":"Englisch", "mode":"all" }
- "Die Fachtheorie-Stunden von BAU hintereinander" → { "class":"", "teachers":["BAU"], "fach":"Fachtheorie", "mode":"all" }''';

Map<String, dynamic> blockExtractionJsonSchema() => {
  'type': 'object',
  'additionalProperties': false,
  'properties': {
    'class': {'type': 'string'},
    'teachers': {
      'type': 'array',
      'items': {'type': 'string'},
    },
    'fach': {'type': 'string'},
    'mode': {
      'type': 'string',
      'enum': ['all', 'count', 'blocks'],
    },
    'count': {'type': 'integer', 'minimum': 2},
  },
  // class/teachers/fach are required so the model can't tunnel-vision on the
  // mode and drop the scope (it emits ""/[] when a field is absent) — the
  // decisive fix for the count/blocks phrasings. count stays optional (all mode).
  'required': ['class', 'teachers', 'fach', 'mode'],
};

Map<String, dynamic> _unbekanntProp() => {
  'type': 'array',
  'items': {'type': 'string'},
};

Map<String, dynamic> slotExtractionJsonSchema() => {
  'type': 'object',
  'additionalProperties': false,
  'properties': {
    'target': {'type': 'string'},
    'entries': {
      'type': 'array',
      'items': {
        'type': 'object',
        'additionalProperties': false,
        'properties': {
          'day': {'type': 'integer', 'minimum': 0},
          // 1-based Stunde numbers, verbatim from the text; code does the −1.
          'stunden': {
            'type': 'array',
            'items': {'type': 'integer', 'minimum': 1},
          },
        },
        'required': ['day', 'stunden'],
      },
    },
    'unbekannt': _unbekanntProp(),
  },
  'required': ['target', 'entries'],
};

Map<String, dynamic> dayExtractionJsonSchema() => {
  'type': 'object',
  'additionalProperties': false,
  'properties': {
    'target': {'type': 'string'},
    'days': {
      'type': 'array',
      'items': {'type': 'integer', 'minimum': 0},
    },
    'unbekannt': _unbekanntProp(),
  },
  'required': ['target', 'days'],
};

Map<String, dynamic> latestExtractionJsonSchema() => {
  'type': 'object',
  'additionalProperties': false,
  'properties': {
    'target': {'type': 'string'},
    // 1-based Stunde, verbatim from the text; code does the −1 to a 0-based slot.
    'latestStunde': {'type': 'integer', 'minimum': 1},
    'days': {
      'type': 'array',
      'items': {'type': 'integer', 'minimum': 0},
    },
    'unbekannt': _unbekanntProp(),
  },
  'required': ['target', 'latestStunde'],
};

Map<String, dynamic> earliestExtractionJsonSchema() => {
  'type': 'object',
  'additionalProperties': false,
  'properties': {
    'target': {'type': 'string'},
    // 1-based Stunde, verbatim from the text; code does the −1 to a 0-based slot.
    'earliestStunde': {'type': 'integer', 'minimum': 1},
    'days': {
      'type': 'array',
      'items': {'type': 'integer', 'minimum': 0},
    },
    'unbekannt': _unbekanntProp(),
  },
  'required': ['target', 'earliestStunde'],
};

Map<String, dynamic> countExtractionJsonSchema() => {
  'type': 'object',
  'additionalProperties': false,
  'properties': {
    'target': {'type': 'string'},
    'number': {'type': 'integer'},
    'unbekannt': _unbekanntProp(),
  },
  'required': ['number'],
};

Map<String, dynamic> targetExtractionJsonSchema() => {
  'type': 'object',
  'additionalProperties': false,
  'properties': {
    'target': {'type': 'string'},
    'except': {
      'type': 'array',
      'items': {'type': 'string'},
    },
    'unbekannt': _unbekanntProp(),
  },
  'required': ['target'],
};

/// Per-request user message for a Stage-2 extractor: the grid line (only for the
/// slot/latest shapes, which need it) + the single rule clause. Uses the
/// **Stunde-based** ([_stundenRasterLine], 1-based) raster — those extractors
/// emit the spoken Stunde number verbatim and the −1 happens in code.
String buildRuleExtractUserMessage(
  EntityCatalog catalog,
  String ruleText, {
  required bool includeGrid,
}) {
  final b = StringBuffer();
  if (includeGrid) {
    final raster = _stundenRasterLine(catalog);
    if (raster != null) b.writeln(raster);
  }
  b.writeln('Regel: $ruleText');
  return b.toString();
}
