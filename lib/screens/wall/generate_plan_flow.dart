/// The shared solve / edit / rule helpers behind the interactive
/// `PlannerSidebar` (CLAUDE.md §"Automatic plan generation"): translate + confirm
/// rules ([translateAndConfirmRules]), the solve → infeasibility → diff-confirm
/// → apply tail ([solvePreviewApply]), chat-to-edit ([applyEditFromText]) and
/// the streaming rule Q&A ([answerConstraintQuestion]). Each keeps the
/// data-consistency diff-confirm (§⚑2) regardless of caller.
///
/// All German, all touch-friendly (no keyboard required).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../planner/llm/constraint_parser.dart';
import '../../planner/llm/constraint_spec.dart';
import '../../planner/llm/constraint_translator.dart';
import '../../planner/llm/llm_config_service.dart';
import '../../planner/llm/llm_provider.dart';
import '../../models/stunde.dart';
import '../../planner/llm/edit_spec.dart';
import '../../planner/plan_generation_service.dart';
import '../../planner/plan_request.dart';
import '../../planner/solver/timetable_model.dart';

/// Translate [text] into rule specs and show the confirmation dialog (the
/// planner sidebar's "Regel" intent). Returns the specs the planner accepted
/// for saving, or `null` if the LLM failed, nothing was understood, or the
/// user cancelled.
Future<List<ConstraintSpec>?> translateAndConfirmRules({
  required BuildContext context,
  required PlanGenerationService service,
  required LlmConfig llmConfig,
  required EntityCatalog catalog,
  required String text,
  List<LlmTurn> history = const [],
}) async {
  String? llmError;
  final parse = await _withProgress(
    context,
    'Regeln werden interpretiert…',
    () async {
      final provider = LlmConfigService.buildProvider(llmConfig);
      try {
        return await ConstraintTranslator(provider)
            .translate(nlText: text, catalog: catalog, history: history);
      } on LlmException catch (e) {
        llmError = e.message;
        return null;
      } finally {
        provider.close();
      }
    },
  );
  if (!context.mounted) return null;
  if (llmError != null) {
    await _info(context, 'Fehler',
        'Die Regeln konnten nicht interpretiert werden:\n\n$llmError');
    return null;
  }
  if (parse == null) return null;
  final accepted = await _confirmConstraints(context, parse, catalog);
  if (accepted != true) return null;
  return parse.specs;
}

/// One solve pass for `specs` under `catalog`: returns the proposal plus the
/// exact solver input (needed for infeasibility analysis), or null when the
/// run was aborted. The planner sidebar supplies an inline-progress driver
/// with cancel (plan.md Item 2); without one [solvePreviewApply] falls back to
/// its modal progress dialog. The relax loop re-invokes the driver after each
/// rule relaxation, so cancel works on every pass.
typedef SolveDriver = Future<({PlanProposal proposal, SolverInput input})?>
    Function(List<ConstraintSpec> specs, EntityCatalog catalog);

/// Wall ghost-preview hook (plan.md Item 7): render the proposal's solution
/// variants as ghosts on the wall (with a floating Anwenden/Abbrechen bar that
/// pages through them when the solver found several) and resolve with the
/// planner's decision — the **chosen variant's planned docs** on Anwenden
/// (resolved at click time, so a live-streamed better solution arriving late
/// can never shift the pick), `null` on Abbrechen/Esc. [notes] are free-text
/// context lines for the bar (the chat-edit flow passes its edit labels +
/// "nicht umgesetzt" items). When the caller supplies no hook, the flows fall
/// back to their modal count dialogs (unit tests, callers without a wall),
/// which always pick the best variant (`proposal.planned`).
typedef PreviewConfirm = Future<List<Stunde>?> Function(
    PlanProposal proposal, List<String> notes);

/// How a [solvePreviewApply] run ended — structured for the sidebar's
/// transcript (plan.md Item 4). [PlanFlowResultKind.aborted] covers every
/// user-cancelled exit (dialog dismissed, solve abgebrochen, unmounted).
enum PlanFlowResultKind { applied, nothingToPlan, infeasible, aborted }

typedef PlanFlowResult = ({PlanFlowResultKind kind, int planned, int deleted});

PlanFlowResult _flowResult(
  PlanFlowResultKind kind, {
  int planned = 0,
  int deleted = 0,
}) =>
    (kind: kind, planned: planned, deleted: deleted);

/// Shared solve → infeasibility → diff-confirm → apply tail behind the planner
/// sidebar's "Berechnen" button.
///
/// The run's constraints = [specs] — the **active preset's** enabled working set
/// (THEMENSPEICHER "automatic plan calculation"; presets replace the former
/// always-on model). On infeasibility it names the conflicting rules (§3.5) and
/// offers **disabling exactly a named rule** ([onRulesDisabled] flips it off in
/// the working set, then re-solves — plan.md Item 1) or a rules-free retry;
/// otherwise it previews the diff and applies on confirm (one undo entry).
/// Returns how the run ended (for the sidebar transcript, plan.md Item 4) —
/// `applied` carries the placed/deleted counts. Keeps the data-consistency
/// diff-confirm (§⚑2) regardless of caller.
Future<PlanFlowResult> solvePreviewApply({
  required BuildContext context,
  required PlanGenerationService service,
  required Set<String> selected,
  required GenerateMode mode,
  List<ConstraintSpec> specs = const [],
  void Function(List<ConstraintSpec> disabled)? onRulesDisabled,
  LlmConfig? llmConfig,
  SolveDriver? solveDriver,
  PreviewConfirm? previewConfirm,
}) async {
  const aborted = (kind: PlanFlowResultKind.aborted, planned: 0, deleted: 0);
  var allSpecs = <ConstraintSpec>[...specs];
  // Real catalog (incl. rooms) so infeasibility labels read nicely.
  final catalog = service.buildCatalog(selected);
  final driver = solveDriver ??
      (specs, cat) => _runSolve(context, service, selected, mode, specs, cat);

  var result = await driver(allSpecs, catalog);
  if (result == null || !context.mounted) return aborted;
  var proposal = result.proposal;

  if (proposal.nothingToPlan) {
    await _info(
      context,
      'Nichts zu planen',
      mode == GenerateMode.replace
          ? 'Für die gewählten Klassen gibt es keine Vorplanung zum Platzieren.'
          : 'Für die gewählten Klassen ist bereits alles Geplante auf der Wand platziert.',
    );
    return _flowResult(PlanFlowResultKind.nothingToPlan);
  }

  // Infeasibility relax loop (plan.md Item 1): each pass either disables one
  // named rule (flipping it off in the working set, then re-solving with the
  // reduced set) or drops all rules for this run — both strictly shrink the
  // active rule set, so the loop terminates. A structural over-subscription
  // (core empty) exits with the generic message.
  while (!proposal.feasible) {
    // Fast necessary-condition first: an over-subscribed resource (a room /
    // teacher / class needed by more lessons than the rules leave slots for) is
    // provably infeasible and pinpointed instantly — no solve, no LLM. This is
    // what turns "Konflikt wird analysiert…" from a multi-minute freeze into an
    // immediate, definite reason (the deletion search below can't diagnose an
    // over-subscription — proving the minus-that-rule problem feasible is
    // heavy-tail-hard). Only when it finds nothing do we run the search.
    final String explanation;
    final List<String> core;
    final capacity = service.capacityDiagnosis(result!.input, catalog);
    if (capacity != null) {
      if (capacity.ruleLabels.isEmpty) {
        // Over-subscribed regardless of rules — nothing to relax, but a
        // definite reason (better than the generic structural message).
        await _info(context, 'Kein gültiger Plan', capacity.reason);
        return _flowResult(PlanFlowResultKind.infeasible);
      }
      core = capacity.ruleLabels;
      explanation = capacity.reason;
    } else {
      List<String>? searched = const <String>[];
      if (allSpecs.isNotEmpty) {
        // The deletion search can be slow on a heavy-tail instance, so run it
        // off-thread behind a cancellable, progress-reporting dialog: after a
        // few seconds it offers "warten oder abbrechen" with a determinate bar.
        final progress = ValueNotifier<double?>(null);
        final cancelToken = AnalyzeCancelToken();
        searched = await _withProgress<List<String>?>(
          context,
          'Konflikt wird analysiert…',
          () => service.infeasibleCoreInput(
            result!.input,
            onProgress: (done, total) =>
                progress.value = total == 0 ? null : done / total,
            cancelToken: cancelToken,
          ),
          progress: progress,
          onCancel: cancelToken.cancel,
          extendedMessage: 'Die Suche nach dem Problem dauert länger. '
              'Sie können warten oder abbrechen.',
        );
        progress.dispose();
      }
      if (searched == null || !context.mounted) return aborted; // cancel/unmount
      final searchedCore = searched; // final → promotable inside the closure
      if (searchedCore.isEmpty) {
        await _info(context, 'Kein gültiger Plan', _structuralInfeasibleMessage);
        return _flowResult(PlanFlowResultKind.infeasible);
      }
      final ex = await _withProgress(
        context,
        'Erklärung wird erstellt…',
        () => service.explainInfeasibility(searchedCore, llmConfig),
      );
      if (ex == null || !context.mounted) return aborted;
      core = searchedCore;
      explanation = ex;
    }

    final choice = await _confirmRelax(
        context, explanation, core, constraintSpecsByLabel(allSpecs, catalog));
    if (choice == null || !context.mounted) return aborted;

    switch (choice) {
      case _PlanWithoutRules():
        // One-run relaxation only — doesn't disable anything in the preset.
        allSpecs = const [];
      case _DisableRule(:final ruleSpecs):
        // Flip the offending rule(s) off in the working set (the sidebar marks
        // the preset "geändert"; the change persists on Speichern), then drop
        // them from this run's set and re-solve.
        onRulesDisabled?.call(ruleSpecs);
        allSpecs = [for (final s in allSpecs) if (!ruleSpecs.contains(s)) s];
    }

    result = await driver(allSpecs, catalog);
    if (result == null || !context.mounted) return aborted;
    proposal = result.proposal;
  }

  // Wall ghost preview when the caller wires one (plan.md Item 7); the
  // count-only dialog stays as fallback (it always picks the best variant).
  // Either way the accepted variant goes through the same one-undo-entry
  // apply (§⚑2). Apply happens even if the *sidebar* context unmounted while
  // the wall bar was open — the planner pressed Anwenden, so the write is
  // what they asked for.
  final List<Stunde>? chosen = previewConfirm != null
      ? await previewConfirm(proposal, const [])
      : ((await _confirmDiff(context, proposal, mode)) == true
          ? proposal.planned
          : null);
  if (chosen == null) return aborted;
  proposal = proposal.withPlanned(chosen);

  await service.apply(proposal);
  final applied = _flowResult(
    PlanFlowResultKind.applied,
    planned: proposal.planned.length,
    deleted: proposal.replacing.length,
  );
  if (!context.mounted) return applied;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text('Plan erstellt: ${proposal.planned.length} Stunden platziert.')),
  );
  return applied;
}

/// Chat-to-edit core (§7): interpret [text] into edit deltas, re-solve with
/// minimal disturbance (honouring the active preset's rules [specs] — see
/// `PlanGenerationService.resolveEditOps`), confirm the diff, and apply (one
/// undo entry). Called from the planner sidebar's chat; the caller has already
/// verified [llmConfig] is non-null.
///
/// Returns the applied edits' German labels + counts for the sidebar
/// transcript (plan.md Item 4), or null when nothing was applied (error,
/// nothing recognized, infeasible, or user-cancelled — each already surfaced
/// by its own dialog here).
Future<({List<String> editLabels, int planned, int deleted})?>
    applyEditFromText({
  required BuildContext context,
  required PlanGenerationService service,
  required String text,
  required LlmConfig llmConfig,
  List<ConstraintSpec> specs = const [],
  List<LlmTurn> history = const [],
  PreviewConfirm? previewConfirm,
}) async {
  final catalog = service.buildFullCatalog();
  String? llmError;
  final parse = await _withProgress(
    context,
    'Änderung wird interpretiert…',
    () async {
      final provider = LlmConfigService.buildProvider(llmConfig);
      try {
        return await ConstraintTranslator(provider)
            .translateEdits(nlText: text, catalog: catalog, history: history);
      } on LlmException catch (e) {
        llmError = e.message;
        return null;
      } finally {
        provider.close();
      }
    },
  );
  if (!context.mounted) return null;
  if (llmError != null) {
    await _info(context, 'Fehler',
        'Die Änderung konnte nicht interpretiert werden:\n\n$llmError');
    return null;
  }
  if (parse == null) return null;

  if (parse.edits.isEmpty) {
    await _info(
      context,
      'Nichts zu ändern',
      _rejectionText(parse.unsupported, parse.unresolved,
          fallback: 'Es wurde keine Änderung erkannt.'),
    );
    return null;
  }

  final resolved = await _withProgress(
    context,
    'Plan wird neu berechnet…',
    () => service.resolveEditOps(parse.edits, constraintSpecs: specs),
  );
  if (resolved == null || !context.mounted) return null;

  final proposal = resolved.proposal;
  final allUnresolved = [...parse.unresolved, ...resolved.unresolved];
  if (resolved.applied.isEmpty) {
    await _info(
      context,
      'Nichts zu ändern',
      _rejectionText(parse.unsupported, allUnresolved,
          fallback: 'Die genannten Stunden wurden nicht gefunden.'),
    );
    return null;
  }
  if (!proposal.feasible) {
    await _info(
        context,
        'Nicht möglich',
        'Die gewünschte Änderung lässt sich nicht ohne Konflikt mit dem '
            'Plan oder den aktiven Regeln umsetzen.');
    return null;
  }
  if (proposal.nothingToPlan) {
    await _info(context, 'Keine Änderung',
        'Der Plan ist bereits im gewünschten Zustand.');
    return null;
  }

  // Wall ghost preview when wired (plan.md Item 7): the bar carries the edit
  // labels + anything not umgesetzt as note lines, so dismissing the modal
  // doesn't lose that feedback. Fallback stays the edit-diff dialog. Edit
  // re-solves produce a single variant, so the choice is always `planned`.
  final List<Stunde>? chosen;
  if (previewConfirm != null) {
    chosen = await previewConfirm(proposal, [
      for (final e in resolved.applied) e.label(catalog),
      for (final u in [...parse.unsupported, ...allUnresolved])
        'Nicht umgesetzt: $u',
    ]);
  } else {
    chosen = (await _confirmEditDiff(
              context,
              resolved.applied,
              catalog,
              proposal.planned.length,
              proposal.replacing.length,
              parse.unsupported,
              allUnresolved,
            )) ==
            true
        ? proposal.planned
        : null;
  }
  if (chosen == null) return null;

  await service.apply(proposal.withPlanned(chosen));
  final outcome = (
    editLabels: [for (final e in resolved.applied) e.label(catalog)],
    planned: proposal.planned.length,
    deleted: proposal.replacing.length,
  );
  if (!context.mounted) return outcome;
  final parts = <String>[
    if (proposal.planned.isNotEmpty) '${proposal.planned.length} Stunden platziert',
    if (proposal.replacing.isNotEmpty) '${proposal.replacing.length} gelöscht',
  ];
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text('Plan geändert: ${parts.join(', ')}.')),
  );
  return outcome;
}

Future<bool?> _confirmEditDiff(
  BuildContext context,
  List<EditSpec> edits,
  EntityCatalog catalog,
  int plannedCount,
  int deletedCount,
  List<String> unsupported,
  List<String> unresolved,
) {
  final scheme = Theme.of(context).colorScheme;
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Änderung übernehmen?'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Änderungen:', style: Theme.of(ctx).textTheme.titleSmall),
              const SizedBox(height: 4),
              for (final e in edits)
                _bullet(ctx, e.label(catalog), _editIcon(e), scheme.primary),
              const SizedBox(height: 8),
              Text(
                '$plannedCount Stunden platziert/verschoben'
                '${deletedCount > 0 ? ', $deletedCount gelöscht' : ''} '
                '(inkl. ausweichender Stunden).',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              if (unsupported.isNotEmpty || unresolved.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('Nicht umgesetzt:',
                    style: Theme.of(ctx).textTheme.titleSmall),
                const SizedBox(height: 4),
                for (final u in [...unsupported, ...unresolved])
                  _bullet(ctx, u, Icons.help_outline, scheme.error),
              ],
              const SizedBox(height: 8),
              Text(
                'Du kannst dies mit Rückgängig (Strg+Z) in einem Schritt '
                'zurücknehmen.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Anwenden'),
        ),
      ],
    ),
  );
}

IconData _editIcon(EditSpec e) => switch (e) {
      MoveSpec() => Icons.east,
      SwapSpec() => Icons.swap_horiz,
      DeleteSpec() => Icons.delete_outline,
      AddSpec() => Icons.add,
    };

String _rejectionText(
  List<String> unsupported,
  List<String> unresolved, {
  required String fallback,
}) {
  final all = [...unsupported, ...unresolved];
  if (all.isEmpty) return fallback;
  return '$fallback\n\n${all.map((s) => '• $s').join('\n')}';
}

const _structuralInfeasibleMessage =
    'Es gibt keinen gültigen Stundenplan für die gewählten Klassen mit den '
    'aktuellen Vorgaben. Eine Lehrkraft, ein Raum oder eine Klasse ist '
    'mehr ausgelastet, als in die verfügbaren Stunden passt.\n\n'
    'Versuche, weniger Klassen gleichzeitig zu planen oder die Vorplanung '
    'zu reduzieren.';

/// Outcome of the relax dialog (plan.md Item 1): disable one named rule and
/// re-solve, or plan this run with no rules at all. `null` from the dialog =
/// abort the flow.
sealed class _RelaxChoice {
  const _RelaxChoice();
}

/// Disable the working-set rule(s) behind one core label. Usually a single
/// spec; several for a merged `roomAvailability` constraint (the compiler unions
/// all specs of one room into one constraint, so relaxing it means disabling
/// every contributing spec).
class _DisableRule extends _RelaxChoice {
  const _DisableRule(this.ruleSpecs);
  final List<ConstraintSpec> ruleSpecs;
}

class _PlanWithoutRules extends _RelaxChoice {
  const _PlanWithoutRules();
}

/// Shown when the rules are the reason no plan exists (§3.5): the German
/// [explanation] of the conflict plus the conflicting-rule list ([core]).
/// Each rule that maps to working-set spec(s) via [specsByLabel] gets its own
/// "Deaktivieren" action (plan.md Item 1); the all-or-nothing "Ohne Regeln
/// planen" stays as footer fallback for unmapped cores.
Future<_RelaxChoice?> _confirmRelax(
  BuildContext context,
  String explanation,
  List<String> core,
  Map<String, List<ConstraintSpec>> specsByLabel,
) {
  return showDialog<_RelaxChoice>(
    context: context,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      return AlertDialog(
        title: const Text('Regeln widersprechen sich'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(explanation),
                const SizedBox(height: 12),
                Text('Beteiligte Regeln:', style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                for (final label in core)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(label, style: theme.textTheme.bodySmall),
                        ),
                        if (specsByLabel[label] case final ruleSpecs?)
                          TextButton(
                            onPressed: () =>
                                Navigator.pop(ctx, _DisableRule(ruleSpecs)),
                            child: const Text('Deaktivieren'),
                          ),
                      ],
                    ),
                  ),
                const SizedBox(height: 8),
                Text(
                  'Deaktivieren schaltet die Regel aus (in der Regelliste '
                  'jederzeit wieder aktivierbar) und rechnet sofort neu.',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Abbrechen'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, const _PlanWithoutRules()),
            child: const Text('Ohne Regeln planen'),
          ),
        ],
      );
    },
  );
}

/// Confirmation of the translated rules before they are **stored** (§4
/// call-site 1, sidebar "Regel"): the understood constraints, plus anything the
/// model couldn't map (`unsupported`) or resolve to a known name
/// (`unresolved`). Returns `true` (save these rules) or `null` (discard). When
/// nothing was understood there is nothing to save, so the dialog only offers
/// Schließen — the unsupported/unresolved lists are the feedback.
Future<bool?> _confirmConstraints(
  BuildContext context,
  ConstraintParseResult parse,
  EntityCatalog catalog,
) {
  final scheme = Theme.of(context).colorScheme;
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Regeln bestätigen'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (parse.specs.isEmpty)
                Text(
                  'Keine umsetzbaren Regeln erkannt.',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                )
              else ...[
                Text('Verstanden:',
                    style: Theme.of(ctx).textTheme.titleSmall),
                const SizedBox(height: 4),
                for (final s in parse.specs)
                  _bullet(ctx, s.label(catalog), Icons.check, scheme.primary),
              ],
              if (parse.unsupported.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('Nicht umgesetzt:',
                    style: Theme.of(ctx).textTheme.titleSmall),
                const SizedBox(height: 4),
                for (final u in parse.unsupported)
                  _bullet(ctx, u, Icons.help_outline, scheme.error),
              ],
              if (parse.unresolved.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('Unbekannte Namen:',
                    style: Theme.of(ctx).textTheme.titleSmall),
                const SizedBox(height: 4),
                for (final u in parse.unresolved)
                  _bullet(ctx, u, Icons.person_off_outlined, scheme.error),
              ],
              if (parse.ambiguous.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('Mehrdeutige Namen:',
                    style: Theme.of(ctx).textTheme.titleSmall),
                const SizedBox(height: 4),
                for (final a in parse.ambiguous)
                  _bullet(
                    ctx,
                    '„${a.name}" kann ${_candidateLabels(catalog, a.candidateIds).join(' oder ')} '
                        'sein – bitte im Chat mit vollständigem Namen wiederholen.',
                    Icons.people_outline,
                    scheme.error,
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (parse.specs.isEmpty)
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Schließen'),
          )
        else ...[
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Regeln speichern'),
          ),
        ],
      ],
    ),
  );
}

/// Human labels for a set of candidate ids behind one ambiguous name — used to
/// tell the planner *which* entities collided (a shortName alone can't, since
/// two teachers may share "SA"). Prefers the full "Vorname Nachname (Kürzel)".
List<String> _candidateLabels(EntityCatalog catalog, List<String> ids) =>
    [for (final id in ids) _entityLabel(catalog, id)];

String _entityLabel(EntityCatalog catalog, String id) {
  final short = catalog.teacherNames[id];
  final keys = catalog.teacherKeys[id];
  if (keys != null && keys.isNotEmpty) {
    final full = keys.length >= 3 ? keys.last : keys.first;
    return (short != null && short != full) ? '$full ($short)' : full;
  }
  return short ?? catalog.classNames[id] ?? catalog.roomNames[id] ?? id;
}

Widget _bullet(BuildContext context, String text, IconData icon, Color color) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
      ],
    ),
  );
}

Future<bool?> _confirmDiff(
  BuildContext context,
  PlanProposal proposal,
  GenerateMode mode,
) {
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Plan übernehmen?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${proposal.planned.length} Stunden werden platziert.'),
          if (mode == GenerateMode.replace && proposal.replacing.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '${proposal.replacing.length} bestehende Stunden werden zuvor gelöscht.',
              style: TextStyle(color: Theme.of(ctx).colorScheme.error),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            'Du kannst dies mit Rückgängig (Strg+Z) in einem Schritt zurücknehmen.',
            style: Theme.of(ctx).textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Anwenden'),
        ),
      ],
    ),
  );
}

/// `bestCost` sentinel the solver reports before any feasible plan is found —
/// above it there is no incumbent yet (mirrors `TimetableSolver._infinity`).
const _noIncumbentCost = kNoIncumbentCost;

/// Human progress line for a solve heartbeat — shared by the modal progress
/// dialog and the sidebar's inline progress row (plan.md Item 2). „beste
/// **bisherige** Lösung" is deliberate: the number is the best *found*, not a
/// proven optimum — only with [provenOptimal] (a certificate exists, see
/// `PlanVariant.provenOptimal`) does it flip to „Optimum erreicht".
String solveDetailText(int steps, int bestCost, {bool provenOptimal = false}) =>
    provenOptimal
        ? '$steps Schritte · Optimum erreicht: $bestCost — besser geht es nicht'
        : bestCost < _noIncumbentCost
            ? '$steps Schritte · beste bisherige Lösung: $bestCost'
            : '$steps Schritte · suche Lösung…';

/// Solve for [mode] behind the progress dialog, returning the proposal **and**
/// the solver problem (so infeasibility analysis can run on the same input).
/// Warm [GenerateMode.adjust] routes through `solveAdjust`; cold
/// [GenerateMode.replace] builds a request and `solve`s. Owns (and disposes) its
/// own progress-detail notifier
/// so every return path is clean.
Future<({PlanProposal proposal, SolverInput input})?> _runSolve(
  BuildContext context,
  PlanGenerationService service,
  Set<String> selected,
  GenerateMode mode,
  List<ConstraintSpec> specs,
  EntityCatalog catalog,
) async {
  final detail = ValueNotifier<String?>(null);
  void onProgress(int steps, int bestCost) =>
      detail.value = solveDetailText(steps, bestCost);
  try {
    return await _withProgress(
      context,
      'Plan wird berechnet…',
      () async {
        if (mode == GenerateMode.adjust) {
          return service.solveAdjust(
            selectedKlasseIds: selected,
            constraintSpecs: specs,
            catalog: catalog,
            onProgress: onProgress,
          );
        }
        final request = service.buildRequest(
          selectedKlasseIds: selected,
          mode: mode,
          constraintSpecs: specs,
          catalog: catalog,
        );
        final proposal = await service.solve(request, onProgress: onProgress);
        return (proposal: proposal, input: request.input);
      },
      detail: detail,
    );
  } finally {
    detail.dispose();
  }
}

/// Show a blocking spinner while [task] runs, then dismiss it. Returns the
/// task result. The dialog shows a live elapsed-seconds ticker (so a long solve
/// never looks frozen) and, when [detail] is supplied, a second line the task
/// can update — e.g. the solver's step count via `service.solve(onProgress:)`.
///
/// When [onCancel] is supplied the dialog **escalates** after a few seconds to a
/// "taking a while — wait or cancel" layout with an Abbrechen button (that calls
/// [onCancel]) and, when [progress] is supplied, a determinate bar — so a slow
/// task lets the user decide to keep waiting or abort instead of freezing.
/// Public entry to the shared blocking "thinking" dialog (spinner + elapsed
/// counter, escalates to wait-or-cancel after 5 s) around [task]. Used by the
/// sidebar chat so pressing Enter gives immediate feedback during the first LLM
/// call (intent classification), which can take ~a minute while the model warms
/// up — without it the app looks frozen. [onCancel], when supplied, adds the
/// wait-or-cancel escalation.
Future<T?> runWithThinkingDialog<T>(
  BuildContext context,
  String message,
  Future<T> Function() task, {
  VoidCallback? onCancel,
}) =>
    _withProgress<T>(context, message, task, onCancel: onCancel);

Future<T?> _withProgress<T>(
  BuildContext context,
  String message,
  Future<T> Function() task, {
  ValueListenable<String?>? detail,
  ValueListenable<double?>? progress,
  VoidCallback? onCancel,
  String? extendedMessage,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: _ProgressDialog(
        message: message,
        detail: detail,
        progress: progress,
        onCancel: onCancel,
        extendedMessage: extendedMessage,
      ),
    ),
  );
  try {
    return await task();
  } finally {
    if (navigator.canPop()) navigator.pop();
  }
}

/// Blocking progress dialog with a self-ticking elapsed counter and an optional
/// live [detail] line. Stateful so the elapsed timer lives and is disposed with
/// the dialog, not the calling flow. After [_extendAfter] it switches to the
/// wait-or-cancel layout when [onCancel] is set.
class _ProgressDialog extends StatefulWidget {
  const _ProgressDialog({
    required this.message,
    this.detail,
    this.progress,
    this.onCancel,
    this.extendedMessage,
  });

  final String message;
  final ValueListenable<String?>? detail;
  final ValueListenable<double?>? progress;
  final VoidCallback? onCancel;
  final String? extendedMessage;

  @override
  State<_ProgressDialog> createState() => _ProgressDialogState();
}

class _ProgressDialogState extends State<_ProgressDialog> {
  static const _extendAfter = Duration(seconds: 5);
  final Stopwatch _sw = Stopwatch()..start();
  Timer? _timer;
  var _cancelling = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secs = _sw.elapsed.inSeconds;
    final extended = widget.onCancel != null && _sw.elapsed >= _extendAfter;
    return AlertDialog(
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(extended && widget.extendedMessage != null
                        ? widget.extendedMessage!
                        : widget.message),
                    const SizedBox(height: 4),
                    Text(
                      '${secs}s',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                    if (widget.detail != null)
                      ValueListenableBuilder<String?>(
                        valueListenable: widget.detail!,
                        builder: (context, text, _) => text == null
                            ? const SizedBox.shrink()
                            : Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(
                                  text,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant),
                                ),
                              ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (extended && widget.progress != null) ...[
            const SizedBox(height: 16),
            ValueListenableBuilder<double?>(
              valueListenable: widget.progress!,
              builder: (context, v, _) => LinearProgressIndicator(value: v),
            ),
          ],
        ],
      ),
      actions: extended
          ? [
              TextButton(
                onPressed: _cancelling
                    ? null
                    : () {
                        setState(() => _cancelling = true);
                        widget.onCancel!.call();
                      },
                child: const Text('Abbrechen'),
              ),
            ]
          : null,
    );
  }
}

Future<void> _info(BuildContext context, String title, String message) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}
