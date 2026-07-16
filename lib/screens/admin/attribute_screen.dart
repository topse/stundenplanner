import 'dart:async';

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:watch_it/watch_it.dart';

import '../../db/repositories/attribute_category_repository.dart';
import '../../db/repositories/attribute_repository.dart';
import '../../models/models.dart';
import '../../widgets/conflict_tolerant_save.dart';
import '../../widgets/editable_table.dart';

const _weekdayShort = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa'];

const _kCategoryColumns = [
  EditableTableColumn(header: 'Kategorie', width: FlexColumnWidth(1)),
  EditableTableColumn(header: '', width: FixedColumnWidth(48)),
];

const _kAttributeColumns = [
  EditableTableColumn(header: 'Name', width: FlexColumnWidth(2)),
  EditableTableColumn(header: 'Faktor', width: FixedColumnWidth(96)),
  EditableTableColumn(header: '', width: FixedColumnWidth(48)),
];

/// Description of one example reference site for an attribute, used to
/// fill the disabled-delete-button tooltip.
class _RefExample {
  const _RefExample({
    required this.klasseName,
    required this.day,
    required this.slot,
  });

  final String klasseName;
  final int day;
  final int slot;

  String formatted() {
    final dow = (day >= 1 && day <= _weekdayShort.length)
        ? _weekdayShort[day - 1]
        : 'Tag $day';
    return 'Verwendet z. B. in Klasse $klasseName, $dow $slot.';
  }
}

class AttributeScreen extends StatefulWidget {
  const AttributeScreen({super.key});

  @override
  State<AttributeScreen> createState() => _AttributeScreenState();
}

class _AttributeScreenState extends State<AttributeScreen> {
  late final AttributeCategoryRepository _categoryRepo;
  late final AttributeRepository _attributeRepo;
  late final DartCouchDb _db;

  StreamSubscription<List<AttributeCategory>>? _categoriesSub;
  StreamSubscription<List<Attribute>>? _attributesSub;
  StreamSubscription<ViewResult?>? _stundenSub;
  StreamSubscription<ViewResult?>? _klassenSub;

  List<AttributeCategory> _categories = const [];
  List<Attribute> _attributes = const [];
  Map<String, Klasse> _klassenById = const {};
  List<Stunde> _stunden = const [];

  /// attributeId → first stunde reference example. Recomputed on every
  /// stunde / klasse stream emission.
  Map<String, _RefExample> _refByAttributeId = const {};

  String? _selectedCategoryId;

  @override
  void initState() {
    super.initState();
    _db = di<DartCouchDb>();
    _categoryRepo = AttributeCategoryRepository(_db);
    _attributeRepo = AttributeRepository(_db);

    _categoriesSub = _categoryRepo.watchAll().listen((cats) {
      setState(() {
        _categories = cats;
        _selectedCategoryId ??= cats.isNotEmpty ? cats.first.id : null;
        // If the selected category was deleted, fall back to the first.
        if (_selectedCategoryId != null &&
            !cats.any((c) => c.id == _selectedCategoryId)) {
          _selectedCategoryId = cats.isNotEmpty ? cats.first.id : null;
        }
      });
    });

    _attributesSub = _attributeRepo.watchAll().listen((attrs) {
      setState(() => _attributes = attrs);
    });

    _stundenSub = _db
        .useView('stundenplanner/stundenByKlasse', includeDocs: true)
        .listen((result) {
      final stunden = <Stunde>[];
      if (result != null) {
        for (final row in result.rows) {
          if (row.doc is Stunde) stunden.add(row.doc as Stunde);
        }
      }
      setState(() {
        _stunden = stunden;
        _recomputeRefs();
      });
    });

    _klassenSub = _db
        .useView('stundenplanner/klassenByName', includeDocs: true)
        .listen((result) {
      final byId = <String, Klasse>{};
      if (result != null) {
        for (final row in result.rows) {
          final doc = row.doc;
          if (doc is Klasse && doc.id != null) byId[doc.id!] = doc;
        }
      }
      setState(() {
        _klassenById = byId;
        _recomputeRefs();
      });
    });
  }

  @override
  void dispose() {
    _categoriesSub?.cancel();
    _attributesSub?.cancel();
    _stundenSub?.cancel();
    _klassenSub?.cancel();
    super.dispose();
  }

  void _recomputeRefs() {
    final next = <String, _RefExample>{};
    // Iterate in deterministic order (ascending by klasse name, day, slot)
    // so the "example" we surface stays stable across rebuilds — picking
    // a different reference each frame would make the tooltip feel jittery
    // when the user moves stunden around.
    final ordered = [..._stunden]
      ..sort((a, b) {
        final ka = _klassenById[a.klasseId]?.name ?? '￿';
        final kb = _klassenById[b.klasseId]?.name ?? '￿';
        final c = ka.compareTo(kb);
        if (c != 0) return c;
        final d = a.day.compareTo(b.day);
        if (d != 0) return d;
        return a.slot.compareTo(b.slot);
      });
    for (final s in ordered) {
      if (s.attributeIds.isEmpty) continue;
      final klasseName = _klassenById[s.klasseId]?.name ?? '?';
      final example = _RefExample(
        klasseName: klasseName,
        day: s.day,
        slot: s.slot,
      );
      for (final aid in s.attributeIds) {
        next.putIfAbsent(aid, () => example);
      }
    }
    _refByAttributeId = next;
  }

  /// Returns the first reference example for any attribute whose
  /// `categoryId == [categoryId]`, scanning in the same deterministic order
  /// used by [_recomputeRefs].
  _RefExample? _refForCategory(String categoryId) {
    final ids = {
      for (final a in _attributes)
        if (a.categoryId == categoryId && a.id != null) a.id!,
    };
    for (final entry in _refByAttributeId.entries) {
      if (ids.contains(entry.key)) return entry.value;
    }
    return null;
  }

  // ── Category writes ─────────────────────────────────────────────────────

  Future<void> _upsertCategory(AttributeCategory category) async {
    await saveToleratingConflict(context, () => _categoryRepo.upsert(category));
  }

  Future<void> _deleteCategory(AttributeCategory category) async {
    final id = category.id;
    if (id == null) return;
    final children = _attributes.where((a) => a.categoryId == id).toList();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Kategorie löschen?'),
        content: Text(
          children.isEmpty
              ? '„${category.name}" wirklich löschen?'
              : '„${category.name}" und ${children.length} '
                  '${children.length == 1 ? 'Eintrag' : 'Einträge'} '
                  'wirklich löschen?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: const Text('Löschen'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    // Cascade: delete children first, then the category itself. A conflict
    // mid-cascade aborts before the category is removed, leaving a consistent
    // (category + remaining children) state; the streams re-sync.
    await saveToleratingConflict(context, () async {
      for (final child in children) {
        await _attributeRepo.delete(child);
      }
      await _categoryRepo.delete(category);
    });
  }

  // ── Attribute writes ────────────────────────────────────────────────────

  Future<void> _upsertAttribute(Attribute attribute) async {
    await saveToleratingConflict(context, () => _attributeRepo.upsert(attribute));
  }

  Future<void> _deleteAttribute(Attribute attribute) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eintrag löschen?'),
        content: Text('„${attribute.name}" wirklich löschen?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: const Text('Löschen'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await saveToleratingConflict(context, () => _attributeRepo.delete(attribute));
  }

  // ── Build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selectedCategory = _selectedCategoryId == null
        ? null
        : _categories.firstWhere(
            (c) => c.id == _selectedCategoryId,
            orElse: () => _categories.isNotEmpty
                ? _categories.first
                : AttributeCategory(name: '', order: 0),
          );
    final entries = selectedCategory == null
        ? const <Attribute>[]
        : (_attributes
                .where((a) => a.categoryId == selectedCategory.id)
                .toList()
              ..sort((a, b) => a.order.compareTo(b.order)));
    return Scaffold(
      appBar: AppBar(title: const Text('Attribute')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top: categories list (occupies the upper third).
          Flexible(
            flex: 2,
            child: _CategoryList(
              categories: _categories,
              selectedCategoryId: _selectedCategoryId,
              onSelect: (id) => setState(() => _selectedCategoryId = id),
              onUpsert: _upsertCategory,
              onDelete: _deleteCategory,
              isInUse: (cat) => _refForCategory(cat.id ?? '') != null,
              inUseExample: (cat) => _refForCategory(cat.id ?? ''),
            ),
          ),
          Container(height: 1, color: theme.dividerColor),
          // Header strip identifying the table below.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Text(
                  selectedCategory == null
                      ? 'Einträge'
                      : 'Einträge — ${selectedCategory.name}',
                  style: theme.textTheme.titleSmall,
                ),
              ],
            ),
          ),
          // Bottom: attributes table (occupies the lower two-thirds).
          Flexible(
            flex: 3,
            child: selectedCategory == null
                ? Center(
                    child: Text(
                      'Keine Kategorie ausgewählt.',
                      style: theme.textTheme.bodyMedium,
                    ),
                  )
                : _AttributeTable(
                    category: selectedCategory,
                    entries: entries,
                    onUpsert: _upsertAttribute,
                    onDelete: _deleteAttribute,
                    isInUse: (attr) =>
                        _refByAttributeId.containsKey(attr.id ?? ''),
                    inUseExample: (attr) => _refByAttributeId[attr.id ?? ''],
                  ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Category list
// ═══════════════════════════════════════════════════════════════════════════

class _CategoryList extends StatefulWidget {
  const _CategoryList({
    required this.categories,
    required this.selectedCategoryId,
    required this.onSelect,
    required this.onUpsert,
    required this.onDelete,
    required this.isInUse,
    required this.inUseExample,
  });

  final List<AttributeCategory> categories;
  final String? selectedCategoryId;
  final ValueChanged<String?> onSelect;
  final Future<void> Function(AttributeCategory) onUpsert;
  final Future<void> Function(AttributeCategory) onDelete;
  final bool Function(AttributeCategory) isInUse;
  final _RefExample? Function(AttributeCategory) inUseExample;

  @override
  State<_CategoryList> createState() => _CategoryListState();
}

class _CategoryListState extends State<_CategoryList> {
  final _newRowName = TextEditingController();
  final _newRowFocus = FocusNode();
  final Map<String, TextEditingController> _editCtrls = {};
  String? _editingId;

  @override
  void initState() {
    super.initState();
    _newRowFocus.onKeyEvent = _newRowEscape;
    _newRowFocus.addListener(_onNewRowFocusChange);
  }

  @override
  void dispose() {
    _newRowName.dispose();
    _newRowFocus.dispose();
    for (final c in _editCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  KeyEventResult _newRowEscape(FocusNode _, KeyEvent e) {
    if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
      _newRowName.clear();
      FocusScope.of(context).unfocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _onNewRowFocusChange() {
    if (_newRowFocus.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_newRowFocus.hasFocus) return;
      final name = _newRowName.text.trim();
      if (name.isEmpty) return;
      _commitNewRow(name);
    });
  }

  Future<void> _commitNewRow(String name) async {
    final maxOrder = widget.categories.isEmpty
        ? 0.0
        : widget.categories
            .map((c) => c.order)
            .reduce((a, b) => a > b ? a : b);
    final cat = AttributeCategory(name: name, order: maxOrder + 1);
    _newRowName.clear();
    await widget.onUpsert(cat);
  }

  TextEditingController _ctrlFor(AttributeCategory cat) {
    final id = cat.id;
    if (id == null) {
      return TextEditingController(text: cat.name);
    }
    final existing = _editCtrls[id];
    if (existing != null) {
      if (_editingId != id && existing.text != cat.name) {
        existing.text = cat.name;
      }
      return existing;
    }
    final ctrl = TextEditingController(text: cat.name);
    _editCtrls[id] = ctrl;
    return ctrl;
  }

  Future<void> _commitEdit(AttributeCategory cat, String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || trimmed == cat.name) {
      // No-op: revert visible text.
      _ctrlFor(cat).text = cat.name;
      setState(() => _editingId = null);
      return;
    }
    setState(() => _editingId = null);
    await widget.onUpsert(cat.copyWith(name: trimmed));
  }

  @override
  Widget build(BuildContext context) {
    return EditableTable(
      columns: _kCategoryColumns,
      rowCount: widget.categories.length,
      rowBuilder: (ctx, i) => _buildRow(ctx, widget.categories[i]),
      newRowCells: _buildNewRow(context),
      rowDecoration: (i) {
        final cat = widget.categories[i];
        if (cat.id == widget.selectedCategoryId) {
          return BoxDecoration(
            color: Theme.of(context)
                .colorScheme
                .primaryContainer
                .withValues(alpha: 0.35),
          );
        }
        return null;
      },
    );
  }

  List<Widget> _buildRow(BuildContext ctx, AttributeCategory cat) {
    final theme = Theme.of(ctx);
    final isEditing = _editingId == cat.id;
    final inUse = widget.isInUse(cat);
    final example = widget.inUseExample(cat);

    final nameCell = TableCell(
      verticalAlignment: TableCellVerticalAlignment.middle,
      child: isEditing
          ? _TextField(
              controller: _ctrlFor(cat),
              autofocus: true,
              hintText: cat.name,
              onSubmitted: (s) => _commitEdit(cat, s),
              onLostFocus: () => _commitEdit(cat, _ctrlFor(cat).text),
            )
          : InkWell(
              onTap: () {
                widget.onSelect(cat.id);
                setState(() => _editingId = cat.id);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                child: Text(
                  cat.name,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ),
    );

    final deleteCell = TableCell(
      verticalAlignment: TableCellVerticalAlignment.middle,
      child: ExcludeFocus(
        child: Tooltip(
          message: inUse && example != null
              ? example.formatted()
              : 'Löschen',
          child: IconButton(
            icon: const Icon(Icons.delete_outline, size: 18),
            onPressed: inUse ? null : () => widget.onDelete(cat),
          ),
        ),
      ),
    );

    return [nameCell, deleteCell];
  }

  List<Widget> _buildNewRow(BuildContext ctx) {
    return [
      TableCell(
        verticalAlignment: TableCellVerticalAlignment.middle,
        child: _TextField(
          controller: _newRowName,
          focusNode: _newRowFocus,
          hintText: '<< Neue Kategorie >>',
          onSubmitted: (s) {
            final name = s.trim();
            if (name.isEmpty) return;
            _commitNewRow(name);
          },
        ),
      ),
      const TableCell(
        verticalAlignment: TableCellVerticalAlignment.middle,
        child: SizedBox.shrink(),
      ),
    ];
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Attribute table
// ═══════════════════════════════════════════════════════════════════════════

class _AttributeTable extends StatefulWidget {
  const _AttributeTable({
    required this.category,
    required this.entries,
    required this.onUpsert,
    required this.onDelete,
    required this.isInUse,
    required this.inUseExample,
  });

  final AttributeCategory category;
  final List<Attribute> entries;
  final Future<void> Function(Attribute) onUpsert;
  final Future<void> Function(Attribute) onDelete;
  final bool Function(Attribute) isInUse;
  final _RefExample? Function(Attribute) inUseExample;

  @override
  State<_AttributeTable> createState() => _AttributeTableState();
}

class _AttributeTableState extends State<_AttributeTable> {
  final _newName = TextEditingController();
  final _newFactor = TextEditingController();
  final _newNameFocus = FocusNode();
  final _newFactorFocus = FocusNode();

  final Map<String, TextEditingController> _nameCtrls = {};
  final Map<String, TextEditingController> _factorCtrls = {};
  String? _editingId;

  @override
  void initState() {
    super.initState();
    _newNameFocus.addListener(_maybeCommitNewRow);
    _newFactorFocus.addListener(_maybeCommitNewRow);
  }

  @override
  void dispose() {
    _newName.dispose();
    _newFactor.dispose();
    _newNameFocus.dispose();
    _newFactorFocus.dispose();
    for (final c in _nameCtrls.values) {
      c.dispose();
    }
    for (final c in _factorCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(_AttributeTable old) {
    super.didUpdateWidget(old);
    // Switching the category resets the new-row inputs.
    if (old.category.id != widget.category.id) {
      _newName.clear();
      _newFactor.clear();
      _editingId = null;
    }
  }

  void _maybeCommitNewRow() {
    if (_newNameFocus.hasFocus || _newFactorFocus.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_newNameFocus.hasFocus || _newFactorFocus.hasFocus) return;
      final name = _newName.text.trim();
      final factor = _parseFactor(_newFactor.text);
      if (name.isEmpty || factor == null) return;
      _commitNewRow(name, factor);
    });
  }

  double? _parseFactor(String raw) {
    final cleaned = raw.replaceAll(',', '.').trim();
    if (cleaned.isEmpty) return null;
    return double.tryParse(cleaned);
  }

  Future<void> _commitNewRow(String name, double factor) async {
    final maxOrder = widget.entries.isEmpty
        ? 0.0
        : widget.entries
            .map((a) => a.order)
            .reduce((a, b) => a > b ? a : b);
    final attr = Attribute(
      categoryId: widget.category.id!,
      name: name,
      factor: factor,
      order: maxOrder + 1,
    );
    _newName.clear();
    _newFactor.clear();
    await widget.onUpsert(attr);
  }

  TextEditingController _nameCtrlFor(Attribute a) {
    final id = a.id!;
    final existing = _nameCtrls[id];
    if (existing != null) {
      if (_editingId != id && existing.text != a.name) {
        existing.text = a.name;
      }
      return existing;
    }
    final ctrl = TextEditingController(text: a.name);
    _nameCtrls[id] = ctrl;
    return ctrl;
  }

  TextEditingController _factorCtrlFor(Attribute a) {
    final id = a.id!;
    final existing = _factorCtrls[id];
    if (existing != null) {
      if (_editingId != id && existing.text != _formatFactor(a.factor)) {
        existing.text = _formatFactor(a.factor);
      }
      return existing;
    }
    final ctrl = TextEditingController(text: _formatFactor(a.factor));
    _factorCtrls[id] = ctrl;
    return ctrl;
  }

  static String _formatFactor(double f) {
    final s = f.toStringAsFixed(2);
    // Trim trailing zeros for display.
    return s.endsWith('0') ? s.substring(0, s.length - 1) : s;
  }

  Future<void> _commitEdit(Attribute a) async {
    final name = _nameCtrlFor(a).text.trim();
    final factor = _parseFactor(_factorCtrlFor(a).text);
    if (name.isEmpty || factor == null) {
      _nameCtrlFor(a).text = a.name;
      _factorCtrlFor(a).text = _formatFactor(a.factor);
      setState(() => _editingId = null);
      return;
    }
    setState(() => _editingId = null);
    if (name == a.name && factor == a.factor) return;
    await widget.onUpsert(a.copyWith(name: name, factor: factor));
  }

  @override
  Widget build(BuildContext context) {
    return EditableTable(
      columns: _kAttributeColumns,
      rowCount: widget.entries.length,
      rowBuilder: (ctx, i) => _buildRow(ctx, widget.entries[i]),
      newRowCells: _buildNewRow(context),
    );
  }

  List<Widget> _buildRow(BuildContext ctx, Attribute a) {
    final theme = Theme.of(ctx);
    final isEditing = _editingId == a.id;
    final inUse = widget.isInUse(a);
    final example = widget.inUseExample(a);

    final nameCell = TableCell(
      verticalAlignment: TableCellVerticalAlignment.middle,
      child: isEditing
          ? _TextField(
              controller: _nameCtrlFor(a),
              autofocus: true,
              onSubmitted: (_) => _commitEdit(a),
              onLostFocus: () => _commitEdit(a),
            )
          : InkWell(
              onTap: () => setState(() => _editingId = a.id),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                child: Text(a.name, style: theme.textTheme.bodyMedium),
              ),
            ),
    );

    final factorCell = TableCell(
      verticalAlignment: TableCellVerticalAlignment.middle,
      child: isEditing
          ? _TextField(
              controller: _factorCtrlFor(a),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onSubmitted: (_) => _commitEdit(a),
              onLostFocus: () => _commitEdit(a),
            )
          : InkWell(
              onTap: () => setState(() => _editingId = a.id),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                child: Text(
                  _formatFactor(a.factor),
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ),
    );

    final deleteCell = TableCell(
      verticalAlignment: TableCellVerticalAlignment.middle,
      child: ExcludeFocus(
        child: Tooltip(
          message: inUse && example != null
              ? example.formatted()
              : 'Löschen',
          child: IconButton(
            icon: const Icon(Icons.delete_outline, size: 18),
            onPressed: inUse ? null : () => widget.onDelete(a),
          ),
        ),
      ),
    );

    return [nameCell, factorCell, deleteCell];
  }

  List<Widget> _buildNewRow(BuildContext ctx) {
    return [
      TableCell(
        verticalAlignment: TableCellVerticalAlignment.middle,
        child: _TextField(
          controller: _newName,
          focusNode: _newNameFocus,
          hintText: '<< Neuer Eintrag >>',
        ),
      ),
      TableCell(
        verticalAlignment: TableCellVerticalAlignment.middle,
        child: _TextField(
          controller: _newFactor,
          focusNode: _newFactorFocus,
          hintText: '0.5',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
      ),
      const TableCell(
        verticalAlignment: TableCellVerticalAlignment.middle,
        child: SizedBox.shrink(),
      ),
    ];
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Shared text-field cell
// ═══════════════════════════════════════════════════════════════════════════

class _TextField extends StatefulWidget {
  const _TextField({
    required this.controller,
    this.focusNode,
    this.hintText,
    this.autofocus = false,
    this.keyboardType,
    this.onSubmitted,
    this.onLostFocus,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String? hintText;
  final bool autofocus;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onLostFocus;

  @override
  State<_TextField> createState() => _TextFieldState();
}

class _TextFieldState extends State<_TextField> {
  late final FocusNode _focusNode;
  bool _ownsFocusNode = false;

  @override
  void initState() {
    super.initState();
    if (widget.focusNode != null) {
      _focusNode = widget.focusNode!;
    } else {
      _focusNode = FocusNode();
      _ownsFocusNode = true;
    }
    if (widget.onLostFocus != null) {
      _focusNode.addListener(_handleFocus);
    }
  }

  @override
  void dispose() {
    if (widget.onLostFocus != null) {
      _focusNode.removeListener(_handleFocus);
    }
    if (_ownsFocusNode) _focusNode.dispose();
    super.dispose();
  }

  void _handleFocus() {
    if (_focusNode.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_focusNode.hasFocus) return;
      widget.onLostFocus?.call();
    });
  }

  @override
  Widget build(BuildContext context) {
    final primaryColor = Theme.of(context).colorScheme.primary;
    return TextField(
      controller: widget.controller,
      focusNode: _focusNode,
      autofocus: widget.autofocus,
      textInputAction: TextInputAction.done,
      keyboardType: widget.keyboardType,
      decoration: InputDecoration(
        hintText: widget.hintText,
        border: InputBorder.none,
        focusedBorder: UnderlineInputBorder(
          borderSide: BorderSide(color: primaryColor, width: 2),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 8,
          vertical: 10,
        ),
        isDense: true,
      ),
      style: const TextStyle(fontSize: 13),
      onSubmitted: widget.onSubmitted,
    );
  }
}
