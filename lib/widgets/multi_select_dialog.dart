import 'package:flutter/material.dart';

/// Generic checkbox-list dialog with optional free-text search and an
/// optional "alle abwählen" affordance.
///
/// Returns the chosen ids on confirm, or `null` on cancel.
///
/// Existing call-sites that match this shape:
///   * Lehrer sidebar — Fächer filter
///   * Admin Lehrer screen — Fächer picker
///   * Wall filter bar — Lehrer / Räume / Klassen pickers
///
/// Keep generic: pass `idOf`, `labelOf`, and (optionally) `searchableOf` so
/// the dialog never needs to know the underlying domain model.
Future<Set<String>?> showMultiSelectDialog<T>({
  required BuildContext context,
  required String title,
  required List<T> items,
  required Set<String> selected,
  required String Function(T) idOf,
  required String Function(T) labelOf,
  String Function(T)? searchableOf,
  String? Function(T)? subtitleOf,
  String? searchHint,
  String emptyHint = 'Nichts gefunden',
  bool showSearch = true,
  Widget? footer,
  String confirmLabel = 'Bestätigen',
}) {
  return showDialog<Set<String>>(
    context: context,
    builder: (ctx) => MultiSelectDialog<T>(
      title: title,
      items: items,
      selected: selected,
      idOf: idOf,
      labelOf: labelOf,
      searchableOf: searchableOf,
      subtitleOf: subtitleOf,
      searchHint: searchHint,
      emptyHint: emptyHint,
      showSearch: showSearch,
      footer: footer,
      confirmLabel: confirmLabel,
    ),
  );
}

class MultiSelectDialog<T> extends StatefulWidget {
  const MultiSelectDialog({
    required this.title,
    required this.items,
    required this.selected,
    required this.idOf,
    required this.labelOf,
    this.searchableOf,
    this.subtitleOf,
    this.searchHint,
    this.emptyHint = 'Nichts gefunden',
    this.showSearch = true,
    this.footer,
    this.confirmLabel = 'Bestätigen',
    super.key,
  });

  final String title;
  final List<T> items;
  final Set<String> selected;
  final String Function(T) idOf;
  final String Function(T) labelOf;

  /// Lower-cased searchable text. Defaults to [labelOf] when null.
  final String Function(T)? searchableOf;

  /// Optional secondary line under each row (e.g. full name).
  final String? Function(T)? subtitleOf;

  final String? searchHint;
  final String emptyHint;
  final bool showSearch;

  /// Optional widget rendered below the list and above the action buttons —
  /// e.g. an extra control like a mode dropdown. The dialog only renders it;
  /// its state is owned by the caller.
  final Widget? footer;

  /// Label of the confirm (right-hand) action button.
  final String confirmLabel;

  @override
  State<MultiSelectDialog<T>> createState() => _MultiSelectDialogState<T>();
}

class _MultiSelectDialogState<T> extends State<MultiSelectDialog<T>> {
  late Set<String> _checked;
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _checked = Set<String>.from(widget.selected);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String _searchable(T item) =>
      (widget.searchableOf ?? widget.labelOf)(item).toLowerCase();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text(widget.title)),
          if (_checked.length < widget.items.length)
            TextButton.icon(
              icon: const Icon(Icons.select_all, size: 16),
              label: const Text('Alle'),
              onPressed: () => setState(
                () => _checked = {for (final it in widget.items) widget.idOf(it)},
              ),
            ),
          if (_checked.isNotEmpty)
            TextButton.icon(
              icon: const Icon(Icons.clear_all, size: 16),
              label: const Text('Leeren'),
              onPressed: () => setState(() => _checked = {}),
            ),
        ],
      ),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 420,
              child: ValueListenableBuilder<TextEditingValue>(
          valueListenable: _searchCtrl,
          builder: (context, searchValue, _) {
            final query = searchValue.text.trim().toLowerCase();
            final visible = query.isEmpty
                ? widget.items
                : widget.items
                    .where((item) => _searchable(item).contains(query))
                    .toList();
            return Column(
              children: [
                if (widget.showSearch)
                  TextField(
                    controller: _searchCtrl,
                    autofocus: true,
                    decoration: InputDecoration(
                      hintText: widget.searchHint ?? 'Suchen…',
                      prefixIcon: const Icon(Icons.search, size: 18),
                      suffixIcon: searchValue.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close, size: 16),
                              onPressed: _searchCtrl.clear,
                            ),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 8,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                if (widget.showSearch) const SizedBox(height: 8),
                Expanded(
                  child: visible.isEmpty
                      ? Center(
                          child: Text(
                            widget.emptyHint,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : ListView.builder(
                          itemCount: visible.length,
                          itemBuilder: (context, i) {
                            final item = visible[i];
                            final id = widget.idOf(item);
                            final subtitle = widget.subtitleOf?.call(item);
                            return CheckboxListTile(
                              dense: true,
                              controlAffinity:
                                  ListTileControlAffinity.leading,
                              value: _checked.contains(id),
                              title: Text(widget.labelOf(item)),
                              subtitle: subtitle == null || subtitle.isEmpty
                                  ? null
                                  : Text(subtitle),
                              onChanged: (v) {
                                setState(() {
                                  if (v == true) {
                                    _checked = {..._checked, id};
                                  } else {
                                    _checked = _checked
                                        .where((x) => x != id)
                                        .toSet();
                                  }
                                });
                              },
                            );
                          },
                        ),
                ),
              ],
            );
          },
              ),
            ),
            if (widget.footer != null) ...[
              const SizedBox(height: 12),
              widget.footer!,
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _checked),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
