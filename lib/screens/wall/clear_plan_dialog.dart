import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

import '../../models/models.dart';
import '../../wall/app_events.dart';
import '../../wall/timetable_data_model.dart';
import '../../widgets/multi_select_dialog.dart';

/// "Plan leeren" — pick one or more klassen, then delete all their placed
/// stunden. Two-step flow so a destructive action always passes a guard:
///
///  1. a [MultiSelectDialog] of klassen (search + Alle/Leeren + per-row
///     placed-stunde count) with a footer checkbox **Fixierte Stunden
///     einschließen** (off by default, so planner-locked stunden survive);
///  2. a "Sind Sie wirklich sicher?" confirmation naming the exact count.
///
/// The delete routes through [TimetableDataModel.clearStundenForKlassen], so it
/// is a **single undo entry** (Strg+Z restores the whole plan). Coupling groups
/// are removed whole — a coupled partner in an unselected klasse goes too.
Future<void> showClearPlanDialog(
  BuildContext context,
  TimetableDataModel model,
) async {
  // Snapshot the klasse columns in their current order, with a placed-stunde
  // count per klasse for the row subtitle.
  final klassen = <Klasse>[
    for (final id in model.klasseOrder.value) ?model.klasseFor(id).value,
  ];
  final countByKlasse = <String, int>{};
  for (final s in model.allStunden) {
    countByKlasse[s.klasseId] = (countByKlasse[s.klasseId] ?? 0) + 1;
  }

  if (klassen.isEmpty) {
    di<AppEvents>().show('Keine Klassen vorhanden.');
    return;
  }

  final includeFixed = ValueNotifier<bool>(false);
  final selected = await showMultiSelectDialog<Klasse>(
    context: context,
    title: 'Plan leeren',
    items: klassen,
    selected: const {},
    idOf: (k) => k.id!,
    labelOf: (k) => k.name,
    searchableOf: (k) => k.name,
    subtitleOf: (k) {
      final n = countByKlasse[k.id] ?? 0;
      return n == 1 ? '1 Stunde' : '$n Stunden';
    },
    searchHint: 'Klasse suchen…',
    confirmLabel: 'Weiter…',
    footer: ValueListenableBuilder<bool>(
      valueListenable: includeFixed,
      builder: (_, value, _) => CheckboxListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: value,
        onChanged: (v) => includeFixed.value = v ?? false,
        title: const Text('Fixierte Stunden einschließen'),
        subtitle: const Text(
          'Sonst bleiben für den Planer fixierte Stunden erhalten.',
        ),
      ),
    ),
  );

  if (selected == null || selected.isEmpty) {
    includeFixed.dispose();
    return;
  }

  final withFixed = includeFixed.value;
  includeFixed.dispose();

  final targets =
      model.stundenToClearForKlassen(selected, includeFixed: withFixed);
  if (targets.isEmpty) {
    di<AppEvents>().show('Keine Stunden zum Löschen in der Auswahl.');
    return;
  }

  if (!context.mounted) return;
  final klassenCount = selected.length;
  final stundenLabel =
      targets.length == 1 ? '1 Stunde' : '${targets.length} Stunden';
  final klassenLabel =
      klassenCount == 1 ? '1 Klasse' : '$klassenCount Klassen';

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Sind Sie wirklich sicher?'),
      content: Text(
        '$stundenLabel aus $klassenLabel werden gelöscht.\n\n'
        'Das lässt sich mit Strg+Z rückgängig machen.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(ctx).colorScheme.error,
            foregroundColor: Theme.of(ctx).colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Ausführen'),
        ),
      ],
    ),
  );
  if (confirmed != true) return;

  await model.clearStundenForKlassen(selected, includeFixed: withFixed);
  di<AppEvents>().show('$stundenLabel gelöscht — mit Strg+Z rückgängig machbar.');
}
