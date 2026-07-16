import 'package:flutter/material.dart';

/// Defines one column of an [EditableTable]: header label and width.
class EditableTableColumn {
  const EditableTableColumn({required this.header, required this.width});
  final String header;
  final TableColumnWidth width;
}

/// A scrollable table with a pinned header row and an optional "new item" row
/// appended after all data rows.
///
/// Column widths are shared between the header and all data rows via a
/// [Map<int, TableColumnWidth>] built from [columns], so fixed and flex widths
/// stay perfectly aligned regardless of content.
///
/// The caller is responsible for all editing state. [rowBuilder] returns the
/// cell widgets for row [i]; [newRowCells] are the cells for the append row.
class EditableTable extends StatelessWidget {
  const EditableTable({
    super.key,
    required this.columns,
    required this.rowCount,
    required this.rowBuilder,
    this.newRowCells,
    this.rowDecoration,
  });

  final List<EditableTableColumn> columns;
  final int rowCount;
  final List<Widget> Function(BuildContext context, int index) rowBuilder;
  final List<Widget>? newRowCells;

  /// Optional per-row decoration (e.g. highlight the row being edited).
  /// Called with the data-row index; not called for the new-row slot.
  final BoxDecoration? Function(int index)? rowDecoration;

  Map<int, TableColumnWidth> get _colWidths => {
    for (var i = 0; i < columns.length; i++) i: columns[i].width,
  };

  @override
  Widget build(BuildContext context) {
    final colWidths = _colWidths;
    return CustomScrollView(
      slivers: [
        SliverPersistentHeader(
          pinned: true,
          delegate: _HeaderDelegate(columns: columns, colWidths: colWidths),
        ),
        SliverList.builder(
          itemCount: rowCount,
          itemBuilder: (context, i) {
            return _TableRow(
              colWidths: colWidths,
              cells: rowBuilder(context, i),
              isNew: false,
              decoration: rowDecoration?.call(i),
            );
          },
        ),
        // New-row lives outside the SliverList so its element (and therefore
        // its TextField's platform text-input connection) is never disturbed
        // when the existing-row count changes.
        if (newRowCells != null)
          SliverToBoxAdapter(
            child: _TableRow(
              colWidths: colWidths,
              cells: newRowCells!,
              isNew: true,
              decoration: null,
            ),
          ),
      ],
    );
  }
}

class _TableRow extends StatelessWidget {
  const _TableRow({
    required this.colWidths,
    required this.cells,
    required this.isNew,
    this.decoration,
  });

  final Map<int, TableColumnWidth> colWidths;
  final List<Widget> cells;
  final bool isNew;
  final BoxDecoration? decoration;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final effectiveColor = decoration?.color ??
        (isNew
            ? theme.colorScheme.surfaceContainerLowest
            : theme.colorScheme.surface);
    return DecoratedBox(
      decoration: (decoration ?? const BoxDecoration()).copyWith(
        color: effectiveColor,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Table(
            columnWidths: colWidths,
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            children: [TableRow(children: cells)],
          ),
          Divider(height: 1, thickness: 0.5, color: theme.dividerColor),
        ],
      ),
    );
  }
}

class _HeaderDelegate extends SliverPersistentHeaderDelegate {
  const _HeaderDelegate({required this.columns, required this.colWidths});

  final List<EditableTableColumn> columns;
  final Map<int, TableColumnWidth> colWidths;

  @override
  double get minExtent => 40;
  @override
  double get maxExtent => 40;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      elevation: overlapsContent ? 2 : 0,
      child: Column(
        children: [
          Expanded(
            child: Table(
              columnWidths: colWidths,
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              children: [
                TableRow(
                  children: [
                    for (final col in columns)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          col.header,
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: theme.dividerColor),
        ],
      ),
    );
  }

  @override
  bool shouldRebuild(_HeaderDelegate old) => columns != old.columns;
}
