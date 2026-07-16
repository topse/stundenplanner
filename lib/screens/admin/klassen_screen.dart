import 'package:dart_couch/dart_couch.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:watch_it/watch_it.dart';

import '../../db/repositories/klasse_repository.dart';
import '../../db/repositories/raum_repository.dart';
import '../../models/models.dart';
import '../../widgets/color_picker.dart';
import '../../widgets/conflict_tolerant_save.dart';
import '../../widgets/editable_table.dart';
import 'lehrer_screen.dart' show formatHoursDe, parseHoursDe;

// ─── Column layout ──────────────────────────────────────────────────────────

const _kColumns = [
  EditableTableColumn(header: '', width: FixedColumnWidth(52)), // colour dot
  EditableTableColumn(header: 'Name', width: FlexColumnWidth(2)),
  EditableTableColumn(header: 'Klassenraum', width: FlexColumnWidth(2)),
  EditableTableColumn(header: 'Faktor', width: FixedColumnWidth(80)),
  EditableTableColumn(header: '', width: FixedColumnWidth(48)), // delete
];

// ─── Row controller ─────────────────────────────────────────────────────────

class _RowCtrl {
  _RowCtrl({
    required this.klasse,
    required this.color,
    required this.klassenRaumId,
    required double lehrerStundenFaktor,
  }) : nameCtrl = TextEditingController(text: klasse?.name ?? ''),
       faktorCtrl = TextEditingController(text: formatHoursDe(lehrerStundenFaktor));

  Klasse? klasse;
  int color;
  String? klassenRaumId;

  final TextEditingController nameCtrl;
  final TextEditingController faktorCtrl;
  final FocusNode nameFocus = FocusNode();
  final FocusNode faktorFocus = FocusNode();

  bool dirty = false;
  bool isEditing = false;

  bool get isNewRow => klasse == null;
  bool get hasFocus => nameFocus.hasFocus || faktorFocus.hasFocus;
  bool get isValid => nameCtrl.text.trim().isNotEmpty;

  double get parsedFaktor => parseHoursDe(faktorCtrl.text) ?? 1.0;

  Klasse buildKlasse() {
    final base = klasse ?? Klasse(name: '', color: color);
    return base.copyWith(
      name: nameCtrl.text.trim(),
      color: color,
      klassenRaumId: klassenRaumId,
      lehrerStundenFaktor: parsedFaktor,
    );
  }

  void syncFrom(Klasse k) {
    if (!nameFocus.hasFocus) nameCtrl.text = k.name;
    if (!faktorFocus.hasFocus) {
      faktorCtrl.text = formatHoursDe(k.lehrerStundenFaktor);
    }
    color = k.color;
    klassenRaumId = k.klassenRaumId;
    klasse = k;
    dirty = false;
  }

  void dispose() {
    nameCtrl.dispose();
    faktorCtrl.dispose();
    nameFocus.dispose();
    faktorFocus.dispose();
  }
}

// ─── Screen ─────────────────────────────────────────────────────────────────

class KlassenScreen extends StatefulWidget {
  const KlassenScreen({super.key});

  @override
  State<KlassenScreen> createState() => _KlassenScreenState();
}

class _KlassenScreenState extends State<KlassenScreen> {
  late final KlasseRepository _klasseRepo;
  late final RaumRepository _raumRepo;
  late final Stream<List<Klasse>> _klasseStream;
  late final Stream<List<Raum>> _raumStream;

  @override
  void initState() {
    super.initState();
    final db = di<DartCouchDb>();
    _klasseRepo = KlasseRepository(db);
    _raumRepo = RaumRepository(db);
    _klasseStream = _klasseRepo.watchOrdered();
    _raumStream = _raumRepo.watchAll();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Klassen')),
      body: StreamBuilder<List<Raum>>(
        stream: _raumStream,
        builder: (context, raumSnap) {
          return StreamBuilder<List<Klasse>>(
            stream: _klasseStream,
            builder: (context, snap) {
              final klassen = snap.data;
              if (klassen == null) {
                return const Center(child: CircularProgressIndicator());
              }
              return _KlassenTableBody(
                klassen: klassen,
                allRaeume: raumSnap.data ?? [],
                klasseRepo: _klasseRepo,
              );
            },
          );
        },
      ),
    );
  }
}

// ─── Table body ─────────────────────────────────────────────────────────────

class _KlassenTableBody extends StatefulWidget {
  const _KlassenTableBody({
    required this.klassen,
    required this.allRaeume,
    required this.klasseRepo,
  });

  final List<Klasse> klassen;
  final List<Raum> allRaeume;
  final KlasseRepository klasseRepo;

  @override
  State<_KlassenTableBody> createState() => _KlassenTableBodyState();
}

class _KlassenTableBodyState extends State<_KlassenTableBody> {
  final List<_RowCtrl> _rows = [];
  late _RowCtrl _newRow;

  // Persists across rebuilds so each new row starts where the last left
  // off in the preset palette — keeps adjacent additions visually distinct.
  static int _lastColor = kPresetColors.first;

  @override
  void initState() {
    super.initState();
    for (final k in widget.klassen) {
      _rows.add(_makeExistingCtrl(k));
    }
    _newRow = _makeNewRowCtrl();
  }

  @override
  void didUpdateWidget(_KlassenTableBody old) {
    super.didUpdateWidget(old);
    if (!identical(old.klassen, widget.klassen)) _reconcile(widget.klassen);
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.dispose();
    }
    _newRow.dispose();
    super.dispose();
  }

  // ── Reconcile incoming stream data ────────────────────────────────────────

  void _reconcile(List<Klasse> incoming) {
    final byId = {for (final r in _rows) r.klasse?.id: r};

    _rows.removeWhere((r) {
      final id = r.klasse?.id;
      if (id != null && !incoming.any((k) => k.id == id)) {
        r.dispose();
        return true;
      }
      return false;
    });

    for (final k in incoming) {
      final existing = byId[k.id];
      if (existing != null) {
        existing.syncFrom(k);
      } else {
        _rows.add(_makeExistingCtrl(k));
      }
    }

    final order = {for (var i = 0; i < incoming.length; i++) incoming[i].id: i};
    _rows.sort(
      (a, b) => (order[a.klasse?.id] ?? 0).compareTo(order[b.klasse?.id] ?? 0),
    );
  }

  // ── Controller factories ──────────────────────────────────────────────────

  _RowCtrl _makeExistingCtrl(Klasse k) {
    final ctrl = _RowCtrl(
      klasse: k,
      color: k.color,
      klassenRaumId: k.klassenRaumId,
      lehrerStundenFaktor: k.lehrerStundenFaktor,
    );
    _attachExistingListeners(ctrl);
    return ctrl;
  }

  _RowCtrl _makeNewRowCtrl() {
    final ctrl = _RowCtrl(
      klasse: null,
      color: _lastColor,
      klassenRaumId: null,
      lehrerStundenFaktor: 1.0,
    );
    _attachNewRowListeners(ctrl);
    return ctrl;
  }

  void _attachExistingListeners(_RowCtrl ctrl) {
    ctrl.nameCtrl.addListener(() => ctrl.dirty = true);
    ctrl.faktorCtrl.addListener(() => ctrl.dirty = true);

    KeyEventResult handleEscape(FocusNode _, KeyEvent event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        _discardEdit(ctrl);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    ctrl.nameFocus.onKeyEvent = handleEscape;
    ctrl.faktorFocus.onKeyEvent = handleEscape;

    void onFocusChange() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!ctrl.hasFocus && ctrl.isEditing) {
          if (ctrl.dirty && ctrl.isValid) {
            _saveAndExitEdit(ctrl);
          } else {
            _discardEdit(ctrl);
          }
        }
      });
    }

    ctrl.nameFocus.addListener(onFocusChange);
    ctrl.faktorFocus.addListener(onFocusChange);
  }

  void _attachNewRowListeners(_RowCtrl ctrl) {
    KeyEventResult handleEscape(FocusNode _, KeyEvent event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        _resetNewRow();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    ctrl.nameFocus.onKeyEvent = handleEscape;
    ctrl.faktorFocus.onKeyEvent = handleEscape;

    void onFocusChange() {
      if (!ctrl.hasFocus) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!ctrl.hasFocus && ctrl.isValid) _commitNewRow(ctrl);
        });
      }
    }

    ctrl.nameFocus.addListener(onFocusChange);
    ctrl.faktorFocus.addListener(onFocusChange);
  }

  void _resetNewRow() {
    setState(() {
      _newRow.dispose();
      _newRow = _makeNewRowCtrl();
    });
    FocusScope.of(context).unfocus();
  }

  // ── Save / commit / delete ────────────────────────────────────────────────

  Future<void> _saveRow(_RowCtrl ctrl) async {
    if (!ctrl.isValid) return;
    ctrl.dirty = false;
    await saveToleratingConflict(
      context,
      () => widget.klasseRepo.upsert(ctrl.buildKlasse()),
    );
  }

  Future<void> _saveAndExitEdit(_RowCtrl ctrl) async {
    if (!ctrl.isValid) return;
    ctrl.dirty = false;
    setState(() => ctrl.isEditing = false);
    await saveToleratingConflict(
      context,
      () => widget.klasseRepo.upsert(ctrl.buildKlasse()),
    );
  }

  void _discardEdit(_RowCtrl ctrl) {
    final k = ctrl.klasse;
    if (k == null) return;
    ctrl.nameCtrl.text = k.name;
    ctrl.faktorCtrl.text = formatHoursDe(k.lehrerStundenFaktor);
    ctrl.color = k.color;
    ctrl.klassenRaumId = k.klassenRaumId;
    ctrl.dirty = false;
    setState(() => ctrl.isEditing = false);
    FocusScope.of(context).unfocus();
  }

  void _startEditing(_RowCtrl ctrl) {
    for (final r in _rows) {
      if (r.isEditing && !identical(r, ctrl)) {
        if (r.dirty && r.isValid) {
          _saveAndExitEdit(r);
        } else {
          setState(() => r.isEditing = false);
        }
      }
    }
    setState(() => ctrl.isEditing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ctrl.nameFocus.requestFocus();
    });
  }

  Future<void> _commitNewRow(_RowCtrl ctrl) async {
    if (!ctrl.isValid) return;
    _lastColor = ctrl.color;
    final klasse = ctrl.buildKlasse();
    setState(() {
      _newRow.dispose();
      _newRow = _makeNewRowCtrl();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _newRow.nameFocus.requestFocus();
    });
    await saveToleratingConflict(context, () => widget.klasseRepo.upsert(klasse));
  }

  Future<void> _deleteRow(_RowCtrl ctrl) async {
    final klasse = ctrl.klasse;
    if (klasse?.id == null) return;
    final count = await widget.klasseRepo.referencingStundenCount(klasse!.id!);
    if (!mounted) return;
    if (count > 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Klasse löschen?'),
          content: Text(
            '„${klasse.name}" hat $count '
            '${count == 1 ? 'Stunde' : 'Stunden'} eingeplant.\n'
            'Sollen die Klasse und alle zugehörigen Stunden gelöscht werden?',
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
              child: const Text('Klasse + Stunden löschen'),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted) {
        await saveToleratingConflict(
          context,
          () => widget.klasseRepo.delete(klasse),
        );
      }
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Klasse löschen?'),
        content: Text('„${klasse.name}" wirklich löschen?'),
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
    if (confirmed == true && mounted) {
      await saveToleratingConflict(context, () => widget.klasseRepo.delete(klasse));
    }
  }

  // ── Cell helpers ──────────────────────────────────────────────────────────

  Future<void> _pickColor(_RowCtrl ctrl, {required bool isNew}) async {
    final chosen = await showColorPickerDialog(context, initial: ctrl.color);
    if (chosen == null || !mounted) return;
    setState(() => ctrl.color = chosen);
    _lastColor = ctrl.color;
    if (!isNew) {
      ctrl.dirty = true;
      await _saveRow(ctrl);
    }
  }

  Future<void> _pickKlassenRaum(_RowCtrl ctrl, {required bool isNew}) async {
    final result = await showDialog<String?>(
      context: context,
      builder: (_) => _KlassenRaumPickerDialog(
        raeume: widget.allRaeume,
        currentRaumId: ctrl.klassenRaumId,
      ),
    );
    if (result == null || !mounted) return;
    // The dialog returns '' to clear the assignment; normalise to null
    // before persisting so we don't keep stale doc refs.
    final raumId = result.isEmpty ? null : result;
    if (raumId == ctrl.klassenRaumId) return;
    setState(() => ctrl.klassenRaumId = raumId);
    if (!isNew) {
      ctrl.dirty = true;
      await _saveRow(ctrl);
    }
  }

  String _raumLabel(String? raumId) {
    if (raumId == null) return '';
    for (final r in widget.allRaeume) {
      if (r.id == raumId) return r.name;
    }
    return ''; // stale ref — treat as cleared
  }

  TableCell _colorCell(_RowCtrl ctrl, {required bool isNew}) {
    return TableCell(
      verticalAlignment: TableCellVerticalAlignment.middle,
      child: Center(
        child: GestureDetector(
          onTap: () => _pickColor(ctrl, isNew: isNew),
          child: Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: Color(ctrl.color),
              shape: BoxShape.circle,
              border: Color(ctrl.color).computeLuminance() > 0.9
                  ? Border.all(color: Colors.grey.shade400)
                  : null,
            ),
          ),
        ),
      ),
    );
  }

  TableCell _raumCellExisting(BuildContext context, _RowCtrl ctrl) {
    final label = _raumLabel(ctrl.klassenRaumId);
    final isEmpty = label.isEmpty;
    return TableCell(
      verticalAlignment: TableCellVerticalAlignment.middle,
      child: ExcludeFocus(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: OutlinedButton(
            onPressed: () => _pickKlassenRaum(ctrl, isNew: false),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              alignment: Alignment.centerLeft,
              foregroundColor: isEmpty
                  ? Theme.of(context).hintColor
                  : Theme.of(context).colorScheme.onSurface,
            ),
            child: Text(
              isEmpty ? 'kein Raum' : label,
              style: const TextStyle(fontSize: 13),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
    );
  }

  TableCell _raumCellNew(BuildContext context, _RowCtrl ctrl) {
    final label = _raumLabel(ctrl.klassenRaumId);
    return TableCell(
      verticalAlignment: TableCellVerticalAlignment.middle,
      child: ExcludeFocus(
        child: InkWell(
          onTap: () => _pickKlassenRaum(ctrl, isNew: true),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Text(
              label.isEmpty ? 'Raum wählen…' : label,
              style: TextStyle(
                fontSize: 13,
                color: label.isEmpty ? Theme.of(context).hintColor : null,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _faktorCell(_RowCtrl ctrl, {required bool isEditing}) {
    if (!isEditing) {
      return TableCell(
        verticalAlignment: TableCellVerticalAlignment.middle,
        child: InkWell(
          onTap: () => _startEditing(ctrl),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Text(
              formatHoursDe(ctrl.parsedFaktor),
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ),
      );
    }
    return _TextCell(
      controller: ctrl.faktorCtrl,
      focusNode: ctrl.faktorFocus,
      onEnter: () => _saveAndExitEdit(ctrl),
    );
  }

  TableCell _viewCell(String text, _RowCtrl ctrl) {
    return TableCell(
      verticalAlignment: TableCellVerticalAlignment.middle,
      child: InkWell(
        onTap: () => _startEditing(ctrl),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Text(
            text,
            style: const TextStyle(fontSize: 13),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }

  // ── Row builders ──────────────────────────────────────────────────────────

  List<Widget> _buildExistingRowCells(BuildContext context, _RowCtrl ctrl) {
    if (!ctrl.isEditing) {
      return [
        _colorCell(ctrl, isNew: false),
        _viewCell(ctrl.nameCtrl.text, ctrl),
        _raumCellExisting(context, ctrl),
        _faktorCell(ctrl, isEditing: false),
        TableCell(
          verticalAlignment: TableCellVerticalAlignment.middle,
          child: ExcludeFocus(
            child: IconButton(
              icon: const Icon(Icons.delete_outline, size: 18),
              tooltip: 'Löschen',
              onPressed: () => _deleteRow(ctrl),
            ),
          ),
        ),
      ];
    }

    return [
      _colorCell(ctrl, isNew: false),
      _TextCell(
        controller: ctrl.nameCtrl,
        focusNode: ctrl.nameFocus,
        onEnter: () => _saveAndExitEdit(ctrl),
      ),
      _raumCellExisting(context, ctrl),
      _faktorCell(ctrl, isEditing: true),
      TableCell(
        verticalAlignment: TableCellVerticalAlignment.middle,
        child: ExcludeFocus(
          child: IconButton(
            icon: const Icon(Icons.delete_outline, size: 18),
            tooltip: 'Löschen',
            onPressed: () => _deleteRow(ctrl),
          ),
        ),
      ),
    ];
  }

  List<Widget> _buildNewRowCells(BuildContext context, _RowCtrl ctrl) {
    return [
      _colorCell(ctrl, isNew: true),
      _TextCell(
        controller: ctrl.nameCtrl,
        focusNode: ctrl.nameFocus,
        hint: '<< Name >>',
        onEnter: () => _commitNewRow(ctrl),
      ),
      _raumCellNew(context, ctrl),
      _faktorCell(ctrl, isEditing: true),
      const TableCell(
        verticalAlignment: TableCellVerticalAlignment.middle,
        child: SizedBox.shrink(),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return EditableTable(
      columns: _kColumns,
      rowCount: _rows.length,
      rowBuilder: (ctx, i) => _buildExistingRowCells(ctx, _rows[i]),
      newRowCells: _buildNewRowCells(context, _newRow),
      rowDecoration: (i) => _rows[i].isEditing
          ? BoxDecoration(
              color: theme.colorScheme.primaryContainer.withValues(alpha: 0.25),
            )
          : null,
    );
  }
}

// ─── Text cell ──────────────────────────────────────────────────────────────

class _TextCell extends StatelessWidget {
  const _TextCell({
    required this.controller,
    required this.focusNode,
    this.hint,
    this.onEnter,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String? hint;
  final VoidCallback? onEnter;

  @override
  Widget build(BuildContext context) {
    final primaryColor = Theme.of(context).colorScheme.primary;
    return TableCell(
      verticalAlignment: TableCellVerticalAlignment.middle,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(
          hintText: hint,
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
        onSubmitted: (_) => onEnter?.call(),
      ),
    );
  }
}

// ─── Klassenraum picker dialog ──────────────────────────────────────────────

/// Single-pick raum dialog. Returns the chosen raumId, `''` for the
/// explicit "kein Raum" choice, or `null` when dismissed. Mirrors the
/// shape of the wall's `_KlassenRaumPickerDialog` — duplicated rather
/// than shared because the wall's version reaches into watch_it'd state
/// while this one consumes a passed-in raum list.
class _KlassenRaumPickerDialog extends StatefulWidget {
  const _KlassenRaumPickerDialog({
    required this.raeume,
    required this.currentRaumId,
  });

  final List<Raum> raeume;
  final String? currentRaumId;

  @override
  State<_KlassenRaumPickerDialog> createState() =>
      _KlassenRaumPickerDialogState();
}

class _KlassenRaumPickerDialogState extends State<_KlassenRaumPickerDialog> {
  final TextEditingController _filterCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _filterCtrl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filter = _filterCtrl.text.trim().toLowerCase();
    final sorted = [...widget.raeume]
      ..sort((a, b) => a.name.compareTo(b.name));
    final filtered = filter.isEmpty
        ? sorted
        : sorted.where((r) => r.name.toLowerCase().contains(filter)).toList();

    return AlertDialog(
      title: const Text('Klassenraum'),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _filterCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'Filtern',
                prefixIcon: Icon(Icons.search),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: ListView(
                shrinkWrap: true,
                children: [
                  if (filter.isEmpty)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.block_outlined),
                      title: const Text('kein Raum'),
                      selected: widget.currentRaumId == null,
                      onTap: () => Navigator.pop(context, ''),
                    ),
                  for (final raum in filtered)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.meeting_room_outlined),
                      title: Text(raum.name),
                      selected: raum.id == widget.currentRaumId,
                      onTap: () => Navigator.pop(context, raum.id),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Abbrechen'),
        ),
      ],
    );
  }
}
