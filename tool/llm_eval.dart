// ignore_for_file: avoid_print
// LLM eval harness: golden German inputs → expected typed specs, run against a
// real OpenAI-compatible endpoint (Ollama / LM Studio). NOT part of the test
// suite (needs a live model, slow, nondeterministic) — run manually:
//
//   dart run tool/llm_eval.dart [baseUrl] [model] [-v] [--suite=intent|rules|edits]
//   dart run tool/llm_eval.dart http://localhost:11434/v1 gemma4:e4b
//
// -v dumps the raw provider request/response log (diagnose WHY a case fails);
// --suite= runs a single suite.
//
// Three suites: intent classification, rule translation (constraints), and
// chat-to-edit translation. A case passes when the parsed result exactly
// matches one of its accepted alternatives (semantically equivalent encodings
// are listed as alternatives — e.g. "freitags frei" may come back as dayOff
// OR as onlyDays over the other four days). The negation traps from real
// incidents live here: "kann nur mittwochs" must become onlyDays, never a
// forbidSlot/dayOff on Wednesday. Use the scorecard to compare models and
// prompt variants objectively before changing either.

import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:stundenplanner/planner/llm/constraint_spec.dart';
import 'package:stundenplanner/planner/llm/constraint_translator.dart';
import 'package:stundenplanner/planner/llm/edit_spec.dart';
import 'package:stundenplanner/planner/llm/llm_provider.dart';
import 'package:stundenplanner/planner/llm/openai_compatible_provider.dart';

// Mirrors the real school data shape: short-name teachers, Berufsschule
// classes, a 5×10 grid. Grid dims on the catalog are what the request builder
// states as "Zeitraster" and what the parsers range-check against.
const catalog = EntityCatalog(
  teacherNames: {'t-bau': 'BAU', 't-kl': 'KL', 't-ho': 'HO', 't-sco': 'SCO'},
  classNames: {'k-eit': 'EIT', 'k-ebt': 'EBT'},
  roomNames: {'r-sport': 'Sporthalle', 'r-c103': 'C103'},
  fachNames: {'f-eng': 'Englisch', 'f-ft': 'Fachtheorie'},
  blueprintLabels: {'bp-1': 'EIT · BAU'},
  numDays: 5,
  slotsPerDay: 10,
);

class RuleCase {
  const RuleCase(
    this.name,
    this.text,
    this.accept, {
    this.expectUnresolved = false,
  });
  final String name;
  final String text;

  /// Accepted alternatives — the parse must exactly match one (multiset).
  final List<List<ConstraintSpec>> accept;

  /// Expected outcome is "no specs, lands in unresolved" (unknown entity).
  final bool expectUnresolved;
}

class EditCase {
  const EditCase(this.name, this.text, this.accept);
  final String name;
  final String text;
  final List<List<EditSpec>> accept;
}

class IntentCase {
  const IntentCase(this.text, this.expected);
  final String text;
  final ChatIntentKind expected;
}

const ruleCases = [
  // — the real-world regression: "nur mittwochs" was negated into forbidSlot —
  RuleCase(
    'nur-mittwochs (Negationsfalle)',
    'Kollege BAU kann nur Mittwochs unterrichten',
    [
      [
        OnlyDaysSpec(resourceId: 't-bau', days: {2}),
      ],
    ],
  ),
  RuleCase(
    'nur-zwei-tage (Negationsfalle)',
    'KL unterrichtet nur donnerstags und freitags',
    [
      [
        OnlyDaysSpec(resourceId: 't-kl', days: {3, 4}),
      ],
    ],
  ),
  RuleCase('tag-frei', 'BAU hat freitags frei', [
    [DayOffSpec(resourceId: 't-bau', day: 4)],
    [
      OnlyDaysSpec(resourceId: 't-bau', days: {0, 1, 2, 3}),
    ],
  ]),
  RuleCase('ganztags-frei', 'HO muss mittwochs ganztags frei haben', [
    [DayOffSpec(resourceId: 't-ho', day: 2)],
    [
      OnlyDaysSpec(resourceId: 't-ho', days: {0, 1, 3, 4}),
    ],
    // Slot-explicit form is only right if it spans the FULL 10-slot day.
    [
      ForbidSlotSpec(
        resourceId: 't-ho',
        slots: {0, 1, 2, 3, 4, 5, 6, 7, 8, 9},
        days: {2},
      ),
    ],
  ]),
  // "nicht im Haus" is a full-day-absence idiom that never says "frei" — a weak
  // model reflexively reaches for forbidSlot (real incident: it emitted an
  // invalid forbidSlot with a `min` field and no `slots`). Must be dayOff.
  RuleCase(
    'nicht-im-haus (dayOff-Idiom)',
    'Kollege BAU ist montags nicht im Haus',
    [
      [DayOffSpec(resourceId: 't-bau', day: 0)],
      [
        OnlyDaysSpec(resourceId: 't-bau', days: {1, 2, 3, 4}),
      ],
      [
        ForbidSlotSpec(
          resourceId: 't-bau',
          slots: {0, 1, 2, 3, 4, 5, 6, 7, 8, 9},
          days: {0},
        ),
      ],
    ],
  ),
  // Elliptical unavailability: "kann montags nicht" trails off but idiomatically
  // means "kann montags nicht unterrichten" = full-day off (real incident: the
  // model refused it as "unvollständig"). No named slots → dayOff, not forbidSlot.
  RuleCase(
    'kann-nicht-elliptisch (dayOff-Idiom)',
    'Kollege BAU kann montags nicht',
    [
      [DayOffSpec(resourceId: 't-bau', day: 0)],
      [
        OnlyDaysSpec(resourceId: 't-bau', days: {1, 2, 3, 4}),
      ],
      [
        ForbidSlotSpec(
          resourceId: 't-bau',
          slots: {0, 1, 2, 3, 4, 5, 6, 7, 8, 9},
          days: {0},
        ),
      ],
    ],
  ),
  // "kann nicht am Montag eingesetzt werden" — whole-day absence. Real incident:
  // 14b emitted forbidSlot with days=[0] and no slots; the parser recovers that
  // shape to dayOff, so this passes whether the model emits dayOff or the
  // days-only forbidSlot.
  RuleCase(
    'nicht-eingesetzt (dayOff-Idiom)',
    'Kollege BAU kann nicht am Montag eingesetzt werden',
    [
      [DayOffSpec(resourceId: 't-bau', day: 0)],
      [
        OnlyDaysSpec(resourceId: 't-bau', days: {1, 2, 3, 4}),
      ],
      [
        ForbidSlotSpec(
          resourceId: 't-bau',
          slots: {0, 1, 2, 3, 4, 5, 6, 7, 8, 9},
          days: {0},
        ),
      ],
    ],
  ),
  RuleCase(
    'slots-verboten',
    'HO darf montags nicht in der 1. und 2. Stunde unterrichten',
    [
      [
        ForbidSlotSpec(resourceId: 't-ho', slots: {0, 1}, days: {0}),
      ],
    ],
  ),
  RuleCase('spaetester-slot', 'BAU dienstags nicht später als die 4. Stunde', [
    [
      LatestSlotSpec(resourceId: 't-bau', latestSlot: 3, days: {1}),
    ],
    [
      ForbidSlotSpec(resourceId: 't-bau', slots: {4, 5, 6, 7, 8, 9}, days: {1}),
    ],
  ]),
  RuleCase(
    'fruehester-slot',
    'Die Klasse EIT hat montags keinen Unterricht vor der 3. Stunde',
    [
      [
        EarliestSlotSpec(resourceId: 'k-eit', earliestSlot: 2, days: {0}),
      ],
      [
        ForbidSlotSpec(resourceId: 'k-eit', slots: {0, 1}, days: {0}),
      ],
    ],
  ),
  RuleCase(
    'letzter-slot-ab-formulierung',
    'Am Freitag keinen Unterricht ab der 7. Stunde',
    [
      // No named class/teacher → whole school (resourceId omitted = null).
      [
        LatestSlotSpec(latestSlot: 5, days: {4}),
      ],
    ],
  ),
  RuleCase(
    'keine-freistunden-klasse',
    'Klasse EIT soll keine Freistunden haben',
    [
      [NoGapsSpec(classId: 'k-eit')],
    ],
  ),
  RuleCase('keine-freistunden-alle', 'Schüler sollen keine Freistunden haben', [
    [NoGapsSpec()],
  ]),
  RuleCase('max-pro-tag', 'HO höchstens 4 Stunden pro Tag', [
    [MaxPerDaySpec(resourceId: 't-ho', max: 4)],
  ]),
  RuleCase(
    'max-freistunden-alle',
    'Lehrer haben höchstens 2 Freistunden pro Tag',
    [
      [MaxGapsPerDaySpec(maxGaps: 2)],
    ],
  ),
  RuleCase(
    'min-pro-tag',
    'Eine Klasse darf nicht weniger als 4 Stunden pro Tag haben',
    [
      [MinPerDaySpec(min: 4)],
    ],
  ),
  RuleCase(
    'raum-verfuegbarkeit',
    'Die Sporthalle steht nur dienstags in der 3. und 4. Stunde zur Verfügung',
    [
      [
        RoomAvailabilitySpec(roomId: 'r-sport', days: {1}, slots: {2, 3}),
      ],
    ],
  ),
  // Compound three-group sentence: weak models lose the slot↔day mapping across
  // clauses, drop `slots` entirely and invent max/min (specs=0). Regression guard.
  RuleCase(
    'raum-verfuegbarkeit-mehrtag',
    'Die Sporthalle steht nur Montag in der 1. und 2., Dienstag in der 3. und 4. und Mittwoch in der 5. und 6. Stunde zur Verfügung',
    [
      [
        RoomAvailabilitySpec(roomId: 'r-sport', days: {0}, slots: {0, 1}),
        RoomAvailabilitySpec(roomId: 'r-sport', days: {1}, slots: {2, 3}),
        RoomAvailabilitySpec(roomId: 'r-sport', days: {2}, slots: {4, 5}),
      ],
    ],
  ),
  // "Block" is NOT in our vocabulary (Stunde/Slot only). The recovery sub-call
  // must REFUSE an unknown time term, not invent slots → no specs (it lands in
  // unsupported as "nicht interpretierbar"). Guards against re-teaching Block.
  RuleCase(
    'raum-verfuegbarkeit-block-unbekannt',
    'Die Sporthalle steht nur dienstags im 3. Block zur Verfügung',
    [[]],
  ),
  RuleCase(
    'erste-stunde-klasse',
    'Klasse EIT beginnt jeden Tag in der 1. Stunde',
    [
      [StartsAtFirstSlotSpec(classId: 'k-eit')],
    ],
  ),
  RuleCase(
    'erste-stunde-ausnahme',
    'Alle Klassen beginnen in der 1. Stunde, außer der EBT',
    [
      [
        StartsAtFirstSlotSpec(exceptClassIds: {'k-ebt'}),
      ],
    ],
  ),
  RuleCase(
    'doppelstunden',
    'Der Unterricht soll in Doppelstunden stattfinden',
    [
      [DoppelstundenSpec()],
    ],
  ),
  RuleCase('weich-frueh', 'Klasse EBT möglichst früh am Tag', [
    [PreferEarlySlotsSpec(classId: 'k-ebt')],
  ]),
  RuleCase('weich-tag-meiden', 'KL möglichst nicht freitags', [
    [AvoidDaySpec(resourceId: 't-kl', day: 4)],
    [DayOffSpec(resourceId: 't-kl', day: 4, soft: true)],
  ]),
  RuleCase(
    'weich-verteilen',
    'Verteile die Stunden möglichst gleichmäßig auf die Tage',
    [
      [SpreadEvenlySpec()],
    ],
  ),
  RuleCase(
    'unbekannter-name',
    'Herr Wagner kann nur montags unterrichten',
    [],
    expectUnresolved: true,
  ),
  // "Stunden als Block" — the six THEMENSPEICHER formulations.
  RuleCase(
    'block-lehrer-am-stueck',
    'Die Stunden von BAU in der EBT müssen direkt hintereinander sein',
    [
      [BlockSpec(classId: 'k-ebt', teacherIds: {'t-bau'}, mode: BlockMode.all)],
    ],
  ),
  RuleCase(
    'block-anzahl',
    'Von den Stunden von BAU in der EBT müssen 4 direkt nacheinander sein',
    [
      [
        BlockSpec(
            classId: 'k-ebt',
            teacherIds: {'t-bau'},
            mode: BlockMode.count,
            count: 4),
      ],
    ],
  ),
  RuleCase(
    'block-bloecke',
    'Die Stunden von BAU in der EBT müssen in 4er Blöcken stattfinden',
    [
      [
        BlockSpec(
            classId: 'k-ebt',
            teacherIds: {'t-bau'},
            mode: BlockMode.blocks,
            count: 4),
      ],
    ],
  ),
  RuleCase(
    'block-fach',
    'Die Englisch Stunden in der EBT müssen zusammen stattfinden',
    [
      [BlockSpec(classId: 'k-ebt', fachId: 'f-eng', mode: BlockMode.all)],
    ],
  ),
  RuleCase(
    'block-zwei-lehrer',
    'Die Stunden in der EBT, die BAU und KL gemeinsam geben, müssen direkt aneinander anschließen',
    [
      [
        BlockSpec(
            classId: 'k-ebt',
            teacherIds: {'t-bau', 't-kl'},
            mode: BlockMode.all),
      ],
    ],
  ),
  RuleCase(
    'block-fach-ohne-klasse',
    'Die Fachtheoriestunden von BAU müssen direkt hintereinander folgen',
    [
      [BlockSpec(teacherIds: {'t-bau'}, fachId: 'f-ft', mode: BlockMode.all)],
    ],
  ),
  // "möglichst" → the wish form (weich); the sidebar can still flip it to hart.
  RuleCase(
    'block-weich',
    'Die Stunden von BAU in der EBT möglichst am Stück',
    [
      [
        BlockSpec(
            classId: 'k-ebt',
            teacherIds: {'t-bau'},
            mode: BlockMode.all,
            soft: true),
      ],
    ],
  ),
];

const editCases = [
  EditCase(
    'move',
    'Verschiebe die Stunde der EIT von Montag 1. auf Dienstag 3. Stunde',
    [
      [
        MoveSpec(
          classId: 'k-eit',
          fromDay: 0,
          fromSlot: 0,
          toDay: 1,
          toSlot: 2,
        ),
      ],
    ],
  ),
  EditCase('swap', 'Tausche bei der EBT Montag 1. mit Mittwoch 2. Stunde', [
    [SwapSpec(classId: 'k-ebt', fromDay: 0, fromSlot: 0, toDay: 2, toSlot: 1)],
  ]),
  EditCase(
    'delete-letzte-stunde',
    'Lösche die Stunde der EIT am Freitag in der 10. Stunde',
    [
      [DeleteSpec(classId: 'k-eit', day: 4, slot: 9)],
    ],
  ),
  EditCase(
    'add',
    'Füge der EBT donnerstags in der 5. Stunde eine Stunde bei BAU hinzu',
    [
      [AddSpec(classId: 'k-ebt', teacherId: 't-bau', day: 3, slot: 4)],
    ],
  ),
];

const intentCases = [
  IntentCase(
    'Kollege BAU kann nur Mittwochs unterrichten',
    ChatIntentKind.rule,
  ),
  IntentCase('KL soll freitags frei haben', ChatIntentKind.rule),
  IntentCase(
    'Verschiebe die Stunde der EIT von Montag 1. auf Dienstag 3.',
    ChatIntentKind.edit,
  ),
  IntentCase('Lösche die Stunde der EBT am Freitag', ChatIntentKind.edit),
  IntentCase('Wie viele Regeln sind aktiv?', ChatIntentKind.question),
  IntentCase('Warum hat BAU mittwochs frei?', ChatIntentKind.question),
];

String _canonSpecs(Iterable<ConstraintSpec> specs) =>
    (specs.map((s) => jsonEncode(s.toJson())).toList()..sort()).join('\n');

String _canonEdits(Iterable<EditSpec> edits) =>
    (edits.map((e) => jsonEncode(e.toJson())).toList()..sort()).join('\n');

String _labels(Iterable<ConstraintSpec> specs) =>
    specs.isEmpty ? '(leer)' : specs.map((s) => s.label(catalog)).join(' | ');

String _editLabels(Iterable<EditSpec> edits) =>
    edits.isEmpty ? '(leer)' : edits.map((e) => e.label(catalog)).join(' | ');

Future<void> main(List<String> args) async {
  final verbose = args.contains('-v');
  final suiteArg = args
      .firstWhere((a) => a.startsWith('--suite='), orElse: () => '')
      .replaceFirst('--suite=', '');
  final positional = args
      .where((a) => a != '-v' && !a.startsWith('--suite='))
      .toList();
  final baseUrl = positional.isNotEmpty
      ? positional[0]
      : 'http://localhost:11434/v1';
  final model = positional.length > 1 ? positional[1] : 'qwen2.5:7b';

  if (verbose) {
    Logger.root.level = Level.ALL;
    Logger.root.onRecord.listen((r) => print('    · ${r.message}'));
  }
  bool runSuite(String name) => suiteArg.isEmpty || suiteArg == name;

  final provider = OpenAiCompatibleProvider(
    config: LlmConfig(
      kind: LlmProviderKind.openAiCompatible,
      baseUrl: baseUrl,
      model: model,
    ),
  );
  final translator = ConstraintTranslator(provider);

  print('=== LLM-Eval  endpoint=$baseUrl  model=$model ===\n');
  final sw = Stopwatch()..start();
  var intentPass = 0, rulePass = 0, editPass = 0;
  final failures = <String>[];

  var intentRun = 0, ruleRun = 0, editRun = 0;
  try {
    if (runSuite('intent')) {
      intentRun = intentCases.length;
      print('--- Intent (${intentCases.length} Fälle) ---');
      for (final c in intentCases) {
        final t = Stopwatch()..start();
        ChatIntentKind? got;
        String? err;
        try {
          got = await translator.classifyIntent(c.text);
        } on LlmException catch (e) {
          err = e.message;
        }
        final ok = got == c.expected;
        if (ok) intentPass++;
        print(
          '${ok ? '  ✓' : '  ✗'} [${t.elapsedMilliseconds}ms] "${c.text}"'
          '${ok ? '' : ' → erwartet ${c.expected.name}, bekommen ${got?.name ?? err ?? '?'}'}',
        );
        if (!ok) failures.add('intent: "${c.text}"');
      }
    }

    if (runSuite('rules')) {
      ruleRun = ruleCases.length;
      print('\n--- Regeln (${ruleCases.length} Fälle) ---');
      for (final c in ruleCases) {
        final t = Stopwatch()..start();
        String detail;
        var ok = false;
        try {
          final r = await translator.translate(
            nlText: c.text,
            catalog: catalog,
          );
          if (c.expectUnresolved) {
            ok = r.specs.isEmpty && r.unresolved.isNotEmpty;
            detail = ok
                ? 'korrekt unresolved: ${r.unresolved.join('; ')}'
                : 'erwartet unresolved, bekommen: ${_labels(r.specs)}';
          } else {
            final got = _canonSpecs(r.specs);
            ok = c.accept.any((alt) => _canonSpecs(alt) == got);
            detail = ok
                ? _labels(r.specs)
                : 'erwartet ${_labels(c.accept.first)}  //  bekommen ${_labels(r.specs)}'
                      '${r.unsupported.isEmpty ? '' : '  unsupported=${r.unsupported}'}'
                      '${r.unresolved.isEmpty ? '' : '  unresolved=${r.unresolved}'}';
          }
        } on LlmException catch (e) {
          detail = 'LlmException: ${e.message}';
        }
        if (ok) rulePass++;
        print(
          '${ok ? '  ✓' : '  ✗'} [${t.elapsedMilliseconds}ms] ${c.name}: $detail',
        );
        if (!ok) failures.add('rule: ${c.name}');
      }
    }

    if (runSuite('edits')) {
      editRun = editCases.length;
      print('\n--- Edits (${editCases.length} Fälle) ---');
      for (final c in editCases) {
        final t = Stopwatch()..start();
        String detail;
        var ok = false;
        try {
          final r = await translator.translateEdits(
            nlText: c.text,
            catalog: catalog,
          );
          final got = _canonEdits(r.edits);
          ok = c.accept.any((alt) => _canonEdits(alt) == got);
          detail = ok
              ? _editLabels(r.edits)
              : 'erwartet ${_editLabels(c.accept.first)}  //  bekommen ${_editLabels(r.edits)}'
                    '${r.unsupported.isEmpty ? '' : '  unsupported=${r.unsupported}'}'
                    // Labels can render identically while the JSON differs
                    // (e.g. a hallucinated fach) — show the raw shape on fail.
                    '\n      got-json: ${got.replaceAll('\n', ' ')}';
        } on LlmException catch (e) {
          detail = 'LlmException: ${e.message}';
        }
        if (ok) editPass++;
        print(
          '${ok ? '  ✓' : '  ✗'} [${t.elapsedMilliseconds}ms] ${c.name}: $detail',
        );
        if (!ok) failures.add('edit: ${c.name}');
      }
    }
  } finally {
    provider.close();
  }

  final total = intentRun + ruleRun + editRun;
  final pass = intentPass + rulePass + editPass;
  print('\n=== Scorecard  model=$model ===');
  print('  Intent: $intentPass/$intentRun');
  print('  Regeln: $rulePass/$ruleRun');
  print('  Edits:  $editPass/$editRun');
  print(
    '  Gesamt: $pass/$total  (${(100 * pass / total).toStringAsFixed(0)}%)'
    '  in ${(sw.elapsedMilliseconds / 1000).toStringAsFixed(0)}s',
  );
  if (failures.isNotEmpty) {
    print('  Fehlgeschlagen: ${failures.join(', ')}');
  }
  exitCode = failures.isEmpty ? 0 : 1;
}
