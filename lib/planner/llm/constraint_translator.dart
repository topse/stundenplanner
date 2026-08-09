import 'package:logging/logging.dart';

import 'constraint_parser.dart';
import 'constraint_spec.dart';
import 'llm_prompts.dart';
import 'llm_provider.dart';
import 'edit_spec.dart';

final _log = Logger('Llm.ConstraintTranslator');

/// The sidebar chat's three intents, as classified by [ConstraintTranslator
/// .classifyIntent] (plan.md Item 5).
enum ChatIntentKind { rule, edit, question }

/// Orchestrates the LLM call sites that bracket the solver
/// (CLAUDE.md §"Automatic plan generation"): natural-language rules → typed constraints
/// (call site 1) and infeasibility core → German prose (call site 2). The LLM
/// only translates/narrates — its structured output is always re-validated
/// through [parseConstraintSpecs], so a hallucinated or off-vocabulary
/// constraint can never reach the solver.
class ConstraintTranslator {
  ConstraintTranslator(this.provider);

  final LlmProvider provider;

  /// Classify one chat message into rule / edit / question (plan.md Item 5) —
  /// a tiny strict-schema call so the sidebar's "Auto" mode can route the
  /// message to the right handler. [history] lets a follow-up inherit the
  /// prior turn's intent. Returns null for an off-vocabulary answer (the
  /// caller falls back to asking the user), throws [LlmException] on provider
  /// failure.
  Future<ChatIntentKind?> classifyIntent(
    String text, {
    List<LlmTurn> history = const [],
  }) async {
    _log.info('classifyIntent: text=${text.length}c history=${history.length}');
    final result = await provider.complete(LlmRequest(
      system: intentClassificationSystemPrompt,
      userMessage: text,
      history: history,
      schema: intentClassificationJsonSchema(),
      schemaName: 'chat_intent',
      // The useful answer is ~10 tokens, but thinking models (Qwen3,
      // DeepSeek-R1, …) spend their budget on a reasoning channel first — a
      // 64-token cap starved them before any JSON reached `content`.
      maxTokens: 1024,
    ));
    final kind = switch (result.json?['intent']) {
      'rule' => ChatIntentKind.rule,
      'edit' => ChatIntentKind.edit,
      'question' => ChatIntentKind.question,
      _ => null,
    };
    _log.info('classifyIntent → ${kind?.name ?? 'unrecognized'}');
    return kind;
  }

  /// Translate [nlText] into validated [ConstraintSpec]s via the decomposed
  /// pipeline (CLAUDE.md §"Automatic plan generation"): **router** splits the
  /// message into individually-typed rules → a tiny **focused extractor** per
  /// rule pulls its params → **deterministic resolution** maps entity *names* to
  /// ids in code. The model never sees ids, so it can't hallucinate one; an
  /// ambiguous name ("SA" → two teachers) is surfaced in
  /// [ConstraintParseResult.ambiguous] for the UI to disambiguate, never
  /// guessed. Each rule's params become a raw constraint map that is re-validated
  /// through [parseConstraintSpecs] (the single trust boundary). [history] is
  /// fed to the router so follow-ups ("und dienstags auch") resolve in context.
  Future<ConstraintParseResult> translate({
    required String nlText,
    required EntityCatalog catalog,
    List<LlmTurn> history = const [],
  }) async {
    _log.info('translate: nlText=${nlText.length}c '
        'classes=${catalog.classNames.length} teachers=${catalog.teacherNames.length} '
        'history=${history.length}');
    final sw = Stopwatch()..start();

    final rules = await _route(nlText, history);

    final rawConstraints = <Map<String, dynamic>>[];
    final unsupported = <String>[];
    final unresolved = <String>[];
    final ambiguous = <AmbiguousName>[];

    for (final rule in rules) {
      // Doppelstunden from chat means "all blueprints" — no params to extract.
      if (rule.type == ConstraintSpec.doppelstunden) {
        rawConstraints.add({'type': ConstraintSpec.doppelstunden});
        continue;
      }
      final shape = _typeShape[rule.type];
      if (shape == null) {
        unsupported.add(rule.type == 'unbekannt'
            ? 'nicht interpretierbar: "${rule.text}"'
            : 'nicht unterstützter Typ: ${rule.type}');
        continue;
      }
      // Deterministic backstop: refuse unknown time slang ("3. Block") in
      // day/slot rules regardless of the model, so refusal is 100% reliable.
      if (shape == _Shape.slot ||
          shape == _Shape.latest ||
          shape == _Shape.earliest) {
        final term = _unknownTimeTerm(rule.text);
        if (term != null) {
          unsupported.add('Zeitangabe nicht interpretierbar: "$term"');
          continue;
        }
      }
      final params = await _extract(shape, rule.text, catalog);
      if (params == null) {
        unsupported.add('${rule.type}: Extraktion fehlgeschlagen');
        continue;
      }
      _buildRule(rule.type, rule.soft, params, catalog, rawConstraints,
          unresolved, unsupported, ambiguous);
    }

    // Final structural validation (ranges, id existence, typed construction).
    final parsed = parseConstraintSpecs(rawConstraints, catalog);

    final mergedUnsupported =
        <String>{...unsupported, ...parsed.unsupported}.toList();
    final mergedUnresolved =
        <String>{...unresolved, ...parsed.unresolved}.toList();

    _log.info('translate done in ${sw.elapsedMilliseconds}ms: '
        'rules=${rules.length} specs=${parsed.specs.length} '
        'unsupported=${mergedUnsupported.length} unresolved=${mergedUnresolved.length} '
        'ambiguous=${ambiguous.length}');

    return ConstraintParseResult(
      specs: parsed.specs,
      unsupported: mergedUnsupported,
      unresolved: mergedUnresolved,
      ambiguous: ambiguous,
    );
  }

  /// Stage 1 — segment the message into individually-typed rules (soft/hard
  /// flag included). Small prompt, no catalog: pure classification.
  Future<List<({String type, String text, bool soft})>> _route(
      String nlText, List<LlmTurn> history) async {
    final result = await provider.complete(LlmRequest(
      system: constraintRouterSystemPrompt,
      userMessage: nlText,
      history: history,
      schema: constraintRouterJsonSchema(),
      schemaName: 'rules',
      schemaStrict: false,
      maxTokens: 1024,
    ));
    final json = result.json;
    final out = <({String type, String text, bool soft})>[];
    if (json != null && json['rules'] is List) {
      for (final r in json['rules'] as List) {
        if (r is Map && r['type'] is String && r['text'] is String) {
          out.add((
            type: r['type'] as String,
            text: r['text'] as String,
            soft: r['soft'] == true,
          ));
        }
      }
    }
    return out;
  }

  /// Stage 2 — run the focused extractor for [shape] on one rule clause.
  Future<Map<String, dynamic>?> _extract(
      _Shape shape, String text, EntityCatalog catalog) async {
    final (system, schema, name, grid) = switch (shape) {
      _Shape.slot =>
        (slotExtractionSystemPrompt, slotExtractionJsonSchema(), 'slot', true),
      _Shape.day =>
        (dayExtractionSystemPrompt, dayExtractionJsonSchema(), 'day', false),
      _Shape.latest => (latestExtractionSystemPrompt,
          latestExtractionJsonSchema(), 'latest', true),
      _Shape.earliest => (earliestExtractionSystemPrompt,
          earliestExtractionJsonSchema(), 'earliest', true),
      _Shape.count => (countExtractionSystemPrompt, countExtractionJsonSchema(),
          'count', false),
      _Shape.target => (targetExtractionSystemPrompt,
          targetExtractionJsonSchema(), 'target', false),
      _Shape.block => (blockExtractionSystemPrompt,
          blockExtractionJsonSchema(), 'block', false),
    };
    final result = await provider.complete(LlmRequest(
      system: system,
      userMessage: buildRuleExtractUserMessage(catalog, text, includeGrid: grid),
      schema: schema,
      schemaName: name,
      schemaStrict: false,
      maxTokens: 1024,
    ));
    return result.json;
  }

  /// Stage 3 — resolve names→ids (deterministic, ambiguity-aware) and build the
  /// raw constraint map(s) for [parseConstraintSpecs]. `soft` (from the router)
  /// marks the domain-filter rules as a wish; hard-only/soft-only types ignore
  /// it (the parser builds the right variant).
  void _buildRule(
    String type,
    bool soft,
    Map<String, dynamic> p,
    EntityCatalog catalog,
    List<Map<String, dynamic>> raw,
    List<String> unresolved,
    List<String> unsupported,
    List<AmbiguousName> ambiguous,
  ) {
    for (final u in _stringList(p['unbekannt'])) {
      if (u.trim().isEmpty) continue; // ignore a stray empty entry
      unsupported.add('Zeitangabe nicht interpretierbar: "$u"');
    }
    final target = (p['target'] as String? ?? '').trim();

    // Resolve `target` via [matcher]. `allowAll`: an empty/"everyone" target
    // yields '' (the for-all sentinel); otherwise a miss. Ambiguity + unknown
    // names are recorded (and return null) so nothing is ever guessed.
    String? resolve(List<String> Function(String) matcher,
        {bool allowAll = false}) {
      if (target.isEmpty || catalog.isGenericAll(target)) {
        return allowAll ? '' : null;
      }
      final ids = matcher(target);
      if (ids.length == 1) return ids.first;
      if (ids.length > 1) {
        ambiguous.add(AmbiguousName(name: target, candidateIds: ids));
        return null;
      }
      unresolved.add(target);
      return null;
    }

    switch (type) {
      case ConstraintSpec.forbidSlot:
      case ConstraintSpec.roomAvailability:
        final isRoom = type == ConstraintSpec.roomAvailability;
        final id = isRoom
            ? resolve(catalog.matchingRoomIds)
            : resolve(catalog.matchingResourceIds);
        if (id == null || id.isEmpty) return;
        final key = isRoom ? 'room' : 'resource';
        for (final e in _entries(p['entries'])) {
          if (!catalog.dayInRange(e.day)) {
            unsupported.add('$type: Tag außerhalb des Zeitrasters');
            continue;
          }
          // The extractor emits 1-based Stunde numbers verbatim; convert to
          // 0-based slots here so the model never does the (unreliable) −1.
          final slots = (e.stunden
              .map((s) => s - 1)
              .where(catalog.slotInRange)
              .toSet()
              .toList()
            ..sort());
          if (slots.isEmpty) continue;
          raw.add({
            'type': type,
            key: id,
            'days': [e.day],
            'slots': slots,
            if (soft) 'soft': true,
          });
        }
      case ConstraintSpec.dayOff:
      case ConstraintSpec.onlyDays:
      case ConstraintSpec.avoidDay:
        final id = resolve(catalog.matchingResourceIds);
        if (id == null || id.isEmpty) return;
        final days =
            (_intList(p['days']).where(catalog.dayInRange).toSet().toList()
              ..sort());
        if (days.isEmpty) {
          unsupported.add('$type: keine gültigen Tage');
          return;
        }
        if (type == ConstraintSpec.onlyDays) {
          raw.add({
            'type': 'onlyDays',
            'resource': id,
            'days': days,
            if (soft) 'soft': true,
          });
        } else {
          for (final d in days) {
            raw.add({
              'type': type,
              'resource': id,
              'day': d,
              if (soft) 'soft': true,
            });
          }
        }
      case ConstraintSpec.latestSlot:
        // No/generic target → whole school (id == '').
        final id = resolve(catalog.matchingResourceIds, allowAll: true);
        if (id == null) return;
        // Extractor emits the 1-based Stunde; convert to a 0-based slot here.
        final latestStunde = p['latestStunde'];
        final ls = latestStunde is int ? latestStunde - 1 : null;
        if (ls == null || !catalog.slotInRange(ls)) {
          unsupported.add('latestSlot: außerhalb des Zeitrasters');
          return;
        }
        final days =
            (_intList(p['days']).where(catalog.dayInRange).toSet().toList()
              ..sort());
        raw.add({
          'type': 'latestSlot',
          if (id.isNotEmpty) 'resource': id,
          'latestSlot': ls,
          if (days.isNotEmpty) 'days': days,
          if (soft) 'soft': true,
        });
      case ConstraintSpec.earliestSlot:
        // No/generic target → whole school (id == '').
        final id = resolve(catalog.matchingResourceIds, allowAll: true);
        if (id == null) return;
        // Extractor emits the 1-based Stunde; convert to a 0-based slot here.
        final earliestStunde = p['earliestStunde'];
        final es = earliestStunde is int ? earliestStunde - 1 : null;
        if (es == null || !catalog.slotInRange(es)) {
          unsupported.add('earliestSlot: außerhalb des Zeitrasters');
          return;
        }
        final days =
            (_intList(p['days']).where(catalog.dayInRange).toSet().toList()
              ..sort());
        raw.add({
          'type': 'earliestSlot',
          if (id.isNotEmpty) 'resource': id,
          'earliestSlot': es,
          if (days.isNotEmpty) 'days': days,
          if (soft) 'soft': true,
        });
      case ConstraintSpec.maxPerDay:
        final num = p['number'];
        if (num is! int) {
          unsupported.add('$type: keine Zahl');
          return;
        }
        final id = resolve(catalog.matchingResourceIds);
        if (id == null || id.isEmpty) return;
        raw.add({
          'type': 'maxPerDay',
          'resource': id,
          'max': num,
          if (soft) 'soft': true,
        });
      case ConstraintSpec.minPerDay:
        final num = p['number'];
        if (num is! int) {
          unsupported.add('$type: keine Zahl');
          return;
        }
        final id = resolve(catalog.matchingClassIds, allowAll: true);
        if (id == null) return;
        raw.add({
          'type': 'minPerDay',
          'min': num,
          if (id.isNotEmpty) 'class': id,
        });
      case ConstraintSpec.maxGapsPerDay:
        final num = p['number'];
        if (num is! int) {
          unsupported.add('$type: keine Zahl');
          return;
        }
        final id = resolve(catalog.matchingResourceIds, allowAll: true);
        if (id == null) return;
        raw.add({
          'type': 'maxGapsPerDay',
          'maxGaps': num,
          if (id.isNotEmpty) 'resource': id,
        });
      case ConstraintSpec.noGaps:
      case ConstraintSpec.startsAtFirstSlot:
        final id = resolve(catalog.matchingClassIds, allowAll: true);
        if (id == null) return;
        // "alle Klassen … außer der EBT" — resolve each named exception to a
        // class id (ambiguity/unknown surfaced, never guessed). Only
        // startsAtFirstSlot carries exceptions.
        final except = <String>[];
        if (type == ConstraintSpec.startsAtFirstSlot) {
          for (final n in _stringList(p['except'])) {
            if (n.trim().isEmpty) continue;
            final ids = catalog.matchingClassIds(n);
            if (ids.length == 1) {
              except.add(ids.first);
            } else if (ids.length > 1) {
              ambiguous.add(AmbiguousName(name: n, candidateIds: ids));
            } else {
              unresolved.add(n);
            }
          }
        }
        raw.add({
          'type': type,
          if (id.isNotEmpty) 'class': id,
          if (except.isNotEmpty) 'except': except,
        });
      case ConstraintSpec.preferEarlySlots:
      case ConstraintSpec.spreadEvenly:
        if (target.isEmpty || catalog.isGenericAll(target)) {
          raw.add({'type': type});
        } else {
          final cids = catalog.matchingClassIds(target);
          final tids = catalog.matchingTeacherIds(target);
          if (cids.length == 1) {
            raw.add({'type': type, 'class': cids.first});
          } else if (tids.length == 1) {
            raw.add({'type': type, 'teacher': tids.first});
          } else if (cids.length > 1 || tids.length > 1) {
            ambiguous.add(
                AmbiguousName(name: target, candidateIds: [...cids, ...tids]));
          } else {
            unresolved.add(target);
          }
        }
      case ConstraintSpec.block:
        final modeStr = p['mode'];
        if (modeStr is! String) {
          unsupported.add('block: keine Anordnung erkannt');
          return;
        }

        // Resolve a single named entity via [matcher]; records ambiguity /
        // unknown (setting [ok] false) so nothing is ever guessed.
        var ok = true;
        void resolveOne(String raw, List<String> Function(String) matcher,
            void Function(String) assign) {
          final name = raw.trim();
          if (name.isEmpty || catalog.isGenericAll(name)) return;
          final ids = matcher(name);
          if (ids.length == 1) {
            assign(ids.first);
          } else if (ids.length > 1) {
            ambiguous.add(AmbiguousName(name: name, candidateIds: ids));
            ok = false;
          } else {
            unresolved.add(name);
            ok = false;
          }
        }

        String? classId;
        resolveOne(p['class'] as String? ?? '', catalog.matchingClassIds,
            (id) => classId = id);
        String? fachId;
        resolveOne(p['fach'] as String? ?? '', catalog.matchingFachIds,
            (id) => fachId = id);
        final teacherIds = <String>[];
        for (final t in _stringList(p['teachers'])) {
          resolveOne(t, catalog.matchingTeacherIds, teacherIds.add);
        }
        if (!ok) return; // ambiguous/unknown already recorded

        if (classId == null && teacherIds.isEmpty && fachId == null) {
          unsupported.add('block: kein Bezug (Klasse/Lehrkraft/Fach) erkannt');
          return;
        }
        final count = p['count'];
        raw.add({
          'type': ConstraintSpec.block,
          'class': ?classId,
          if (teacherIds.isNotEmpty) 'teachers': teacherIds,
          'fach': ?fachId,
          'mode': modeStr,
          if (count is int) 'count': count,
          // Wish wording ("möglichst am Stück") → weich; the sidebar toggle can
          // still flip it afterwards (block ∈ softToggleableTypes).
          if (soft) 'soft': true,
        });
      default:
        unsupported.add('nicht unterstützter Typ: $type');
    }
  }

  /// Chat-to-edit (§7, call site 3): translate [nlText] into validated
  /// [EditSpec]s (move / swap / delete / add), resolving ids against [catalog].
  /// Same trust boundary as [translate] — the model's output is re-parsed
  /// locally so a malformed or off-vocabulary edit can't reach the solver — and
  /// the model's own `unsupported` / `unresolved` notes are merged in.
  Future<EditParseResult> translateEdits({
    required String nlText,
    required EntityCatalog catalog,
    List<LlmTurn> history = const [],
  }) async {
    _log.info('translateEdits: nlText=${nlText.length}c history=${history.length}');
    final sw = Stopwatch()..start();
    final result = await provider.complete(LlmRequest(
      system: editSystemPrompt,
      userMessage: buildCatalogUserMessage(catalog, nlText),
      history: history,
      schema: editVocabularyJsonSchema(),
      // Variant/union vocabulary → non-strict (see schemaStrict doc).
      schemaStrict: false,
    ));
    final json = result.json;
    if (json == null) {
      throw LlmException('Modell lieferte kein strukturiertes Ergebnis.');
    }
    final rawEdits = json['edits'];
    final parsed = parseEditSpecs(
      rawEdits is List ? rawEdits : const [],
      catalog,
    );
    _log.info('translateEdits done in ${sw.elapsedMilliseconds}ms: '
        'edits=${parsed.edits.length} unsupported=${parsed.unsupported.length} '
        'unresolved=${parsed.unresolved.length}');
    return EditParseResult(
      edits: parsed.edits,
      unsupported: <String>{
        ...parsed.unsupported,
        ..._stringList(json['unsupported']),
      }.toList(),
      unresolved: <String>{
        ...parsed.unresolved,
        ..._stringList(json['unresolved']),
      }.toList(),
    );
  }

  /// Sidebar chat "Frage" (call site 4): answer [question] about the active
  /// rules, grounded strictly in [rulesText] (one labelled rule per line) and
  /// — when given — [planText], an excerpt of the current placements
  /// (`buildPlanQaContext`, plan.md Item 9). Read-only — never edits the plan
  /// or invents rules/lessons. When [onDelta] is given the answer **streams**
  /// (each call carries the full text so far) so the UI can show it appear
  /// live; otherwise a single non-streaming call is made.
  Future<String> answerQuestion({
    required String rulesText,
    required String question,
    String? planText,
    List<LlmTurn> history = const [],
    void Function(String soFar)? onDelta,
  }) async {
    _log.info('answerQuestion: rules=${rulesText.length}c q=${question.length}c '
        'plan=${planText?.length ?? 0}c history=${history.length} '
        'stream=${onDelta != null}');
    final planPart = (planText == null || planText.isEmpty)
        ? ''
        : '\n\nAktueller Stundenplan (Auszug):\n$planText';
    final req = LlmRequest(
      system: constraintQuestionSystemPrompt,
      userMessage: 'Aktive Regeln:\n$rulesText$planPart\n\nFrage:\n$question',
      history: history,
    );
    return _textMaybeStreaming(req, onDelta);
  }

  /// Turn an infeasibility core (the conflicting constraints' German labels)
  /// into a plain-German explanation for the planner. Streams when [onDelta] is
  /// given (full text so far per call).
  Future<String> explainInfeasibility(
    List<String> conflictingLabels, {
    void Function(String soFar)? onDelta,
  }) async {
    _log.info('explainInfeasibility: ${conflictingLabels.length} labels '
        'stream=${onDelta != null}');
    final req = LlmRequest(
      system: infeasibilitySystemPrompt,
      userMessage: conflictingLabels.join('\n'),
    );
    return _textMaybeStreaming(req, onDelta);
  }

  /// Run a schema-less [req] as a single call, or — when [onDelta] is set —
  /// stream it, forwarding the accumulated text on each chunk. Returns the full
  /// text either way.
  Future<String> _textMaybeStreaming(
    LlmRequest req,
    void Function(String soFar)? onDelta,
  ) async {
    if (onDelta == null) {
      return (await provider.complete(req)).text ?? '';
    }
    final buf = StringBuffer();
    await for (final chunk in provider.completeStream(req)) {
      buf.write(chunk);
      onDelta(buf.toString());
    }
    return buf.toString();
  }
}

List<String> _stringList(Object? v) =>
    v is List ? [for (final e in v) if (e is String) e] : const [];

List<int> _intList(Object? v) =>
    v is List ? [for (final e in v) if (e is int) e] : const [];

/// One day → its **1-based Stunde** list, as produced by the SLOT-shape
/// extractor's `entries`. The extractor emits the spoken Stunde numbers verbatim
/// ("5+6" → [5,6]); [_buildRule] converts them to 0-based slots (−1) so the model
/// never does the arithmetic. Missing/garbage entries are silently dropped (the
/// parser is the authority on what survives).
List<({int day, List<int> stunden})> _entries(Object? v) {
  if (v is! List) return const [];
  final out = <({int day, List<int> stunden})>[];
  for (final e in v) {
    if (e is Map && e['day'] is int) {
      out.add((day: e['day'] as int, stunden: _intList(e['stunden'])));
    }
  }
  return out;
}

/// The extractor "shape" a constraint type is routed to (Stage 2). Types sharing
/// a shape (forbidSlot/roomAvailability → slot; dayOff/onlyDays/avoidDay → day)
/// reuse one focused extractor prompt+schema.
enum _Shape { slot, day, latest, earliest, count, target, block }

const _typeShape = <String, _Shape>{
  ConstraintSpec.forbidSlot: _Shape.slot,
  ConstraintSpec.roomAvailability: _Shape.slot,
  ConstraintSpec.dayOff: _Shape.day,
  ConstraintSpec.onlyDays: _Shape.day,
  ConstraintSpec.avoidDay: _Shape.day,
  ConstraintSpec.latestSlot: _Shape.latest,
  ConstraintSpec.earliestSlot: _Shape.earliest,
  ConstraintSpec.maxPerDay: _Shape.count,
  ConstraintSpec.minPerDay: _Shape.count,
  ConstraintSpec.maxGapsPerDay: _Shape.count,
  ConstraintSpec.noGaps: _Shape.target,
  ConstraintSpec.startsAtFirstSlot: _Shape.target,
  ConstraintSpec.preferEarlySlots: _Shape.target,
  ConstraintSpec.spreadEvenly: _Shape.target,
  ConstraintSpec.block: _Shape.block,
};

/// Time-slang we deterministically refuse in slot/latest rules regardless of the
/// model (CLAUDE.md: "Ich weiß nicht, was ein Block ist"). Returns the offending
/// term, or null. Kept in code so refusal is 100% reliable on weak local models.
const _unknownTimeTerms = [
  'block',
  'doppelstunde',
  'modul',
  'große pause',
  'grosse pause',
];

String? _unknownTimeTerm(String text) {
  final t = text.toLowerCase();
  for (final term in _unknownTimeTerms) {
    if (t.contains(term)) return term;
  }
  return null;
}
