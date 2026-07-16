import 'package:flutter/material.dart';

import '../models/models.dart';
import '../wall/timetable_data_model.dart';

/// Shared "Attribute" picker: a category-grouped checkbox dialog over the
/// project's [Attribute] set. Returns the chosen attribute ids, or `null` on
/// cancel. Reused by the wall Plättchen context menu *and* the Pre-Plan class
/// sidebar so attribute selection looks and behaves identically everywhere.
Future<List<String>?> showAttributePicker({
  required BuildContext context,
  required TimetableDataModel model,
  required List<String> initialIds,
}) {
  return showDialog<List<String>>(
    context: context,
    builder: (ctx) => _AttributePickerDialog(model: model, initialIds: initialIds),
  );
}

class _AttributePickerDialog extends StatefulWidget {
  const _AttributePickerDialog({
    required this.model,
    required this.initialIds,
  });

  final TimetableDataModel model;
  final List<String> initialIds;

  @override
  State<_AttributePickerDialog> createState() => _AttributePickerDialogState();
}

class _AttributePickerDialogState extends State<_AttributePickerDialog> {
  late Set<String> _selected;

  @override
  void initState() {
    super.initState();
    _selected = {...widget.initialIds};
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Attribute'),
      content: SizedBox(
        width: 360,
        child: ValueListenableBuilder<List<AttributeCategory>>(
          valueListenable: widget.model.attributeCategoryListListenable,
          builder: (context, categories, _) {
            return ValueListenableBuilder<List<Attribute>>(
              valueListenable: widget.model.attributeListListenable,
              builder: (context, attributes, _) {
                if (categories.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      'Keine Attribute definiert. Im Menü „Attribute" '
                      'können Kategorien und Einträge angelegt werden.',
                      style: theme.textTheme.bodyMedium,
                    ),
                  );
                }
                final byCategory = <String, List<Attribute>>{};
                for (final a in attributes) {
                  byCategory.putIfAbsent(a.categoryId, () => []).add(a);
                }
                return ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 420),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final cat in categories) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
                            child: Text(
                              cat.name,
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          ),
                          for (final a in byCategory[cat.id] ?? const [])
                            CheckboxListTile(
                              dense: true,
                              controlAffinity: ListTileControlAffinity.leading,
                              value: _selected.contains(a.id),
                              onChanged: (v) {
                                setState(() {
                                  if (v == true) {
                                    _selected.add(a.id!);
                                  } else {
                                    _selected.remove(a.id);
                                  }
                                });
                              },
                              title: Text(a.name),
                              subtitle: Text('Faktor ${_formatFactor(a.factor)}'),
                            ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, null),
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _selected.toList()),
          child: const Text('Übernehmen'),
        ),
      ],
    );
  }

  static String _formatFactor(double f) {
    final s = f.toStringAsFixed(2);
    return s.endsWith('0') ? s.substring(0, s.length - 1) : s;
  }
}
