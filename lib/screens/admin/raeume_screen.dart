import 'package:dart_couch/dart_couch.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:watch_it/watch_it.dart';

import '../../db/repositories/raum_repository.dart';
import '../../models/models.dart';
import '../../widgets/conflict_tolerant_save.dart';
import '../../widgets/editable_table.dart';

// ─── Column layout ──────────────────────────────────────────────────────────

const _kColumns = [
  EditableTableColumn(header: 'Name', width: FlexColumnWidth(1)),
  EditableTableColumn(header: '', width: FixedColumnWidth(48)), // delete
];

// ─── Row controller ──────────────────────────────────────────────────────────

class _RowCtrl {
  _RowCtrl({required this.raum})
    : nameCtrl = TextEditingController(text: raum?.name ?? '');

  Raum? raum;

  final TextEditingController nameCtrl;
  final FocusNode nameFocus = FocusNode();

  bool dirty = false;
  bool isEditing = false;

  bool get isNewRow => raum == null;
  bool get hasFocus => nameFocus.hasFocus;
  bool get isValid => nameCtrl.text.trim().isNotEmpty;

  Raum buildRaum() {
    final base = raum ?? Raum(name: '');
    return base.copyWith(name: nameCtrl.text.trim());
  }

  void syncFrom(Raum r) {
    if (!nameFocus.hasFocus) nameCtrl.text = r.name;
    raum = r;
    dirty = false;
  }

  void dispose() {
    nameCtrl.dispose();
    nameFocus.dispose();
  }
}

// ─── Screen ─────────────────────────────────────────────────────────────────

class RaeumeScreen extends StatefulWidget {
  const RaeumeScreen({super.key});

  @override
  State<RaeumeScreen> createState() => _RaeumeScreenState();
}

class _RaeumeScreenState extends State<RaeumeScreen> {
  late final RaumRepository _repo;
  late final Stream<List<Raum>> _stream;

  @override
  void initState() {
    super.initState();
    _repo = RaumRepository(di<DartCouchDb>());
    _stream = _repo.watchAll();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Räume')),
      body: StreamBuilder<List<Raum>>(
        stream: _stream,
        builder: (context, snap) {
          final raeume = snap.data;
          if (raeume == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return _RaeumeTableBody(raeume: raeume, repo: _repo);
        },
      ),
    );
  }
}

// ─── Table body ──────────────────────────────────────────────────────────────

class _RaeumeTableBody extends StatefulWidget {
  const _RaeumeTableBody({required this.raeume, required this.repo});

  final List<Raum> raeume;
  final RaumRepository repo;

  @override
  State<_RaeumeTableBody> createState() => _RaeumeTableBodyState();
}

class _RaeumeTableBodyState extends State<_RaeumeTableBody> {
  final List<_RowCtrl> _rows = [];
  late _RowCtrl _newRow;

  @override
  void initState() {
    super.initState();
    for (final r in widget.raeume) {
      _rows.add(_makeExistingCtrl(r));
    }
    _newRow = _makeNewRowCtrl();
  }

  @override
  void didUpdateWidget(_RaeumeTableBody old) {
    super.didUpdateWidget(old);
    if (identical(old.raeume, widget.raeume)) return;
    _reconcile(widget.raeume);
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.dispose();
    }
    _newRow.dispose();
    super.dispose();
  }

  // ── Reconcile incoming stream data with existing controllers ───────────────

  void _reconcile(List<Raum> incoming) {
    final byId = {for (final r in _rows) r.raum?.id: r};

    _rows.removeWhere((r) {
      final id = r.raum?.id;
      if (id != null && !incoming.any((raum) => raum.id == id)) {
        r.dispose();
        return true;
      }
      return false;
    });

    for (final raum in incoming) {
      final existing = byId[raum.id];
      if (existing != null) {
        existing.syncFrom(raum);
      } else {
        _rows.add(_makeExistingCtrl(raum));
      }
    }

    final order = {for (var i = 0; i < incoming.length; i++) incoming[i].id: i};
    _rows.sort(
      (a, b) => (order[a.raum?.id] ?? 0).compareTo(order[b.raum?.id] ?? 0),
    );
  }

  // ── Controller factories ───────────────────────────────────────────────────

  _RowCtrl _makeExistingCtrl(Raum raum) {
    final ctrl = _RowCtrl(raum: raum);
    _attachExistingListeners(ctrl);
    return ctrl;
  }

  _RowCtrl _makeNewRowCtrl() {
    final ctrl = _RowCtrl(raum: null);
    _attachNewRowListeners(ctrl);
    return ctrl;
  }

  void _attachExistingListeners(_RowCtrl ctrl) {
    ctrl.nameCtrl.addListener(() => ctrl.dirty = true);

    KeyEventResult handleEscape(FocusNode _, KeyEvent event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        _discardEdit(ctrl);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    ctrl.nameFocus.onKeyEvent = handleEscape;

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

    ctrl.nameFocus.addListener(() {
      if (!ctrl.nameFocus.hasFocus) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!ctrl.hasFocus && ctrl.isValid) {
            _commitNewRow(ctrl);
          }
        });
      }
    });
  }

  void _resetNewRow() {
    setState(() {
      _newRow.dispose();
      _newRow = _makeNewRowCtrl();
    });
    FocusScope.of(context).unfocus();
  }

  // ── Save / commit / delete ─────────────────────────────────────────────────

  Future<void> _saveAndExitEdit(_RowCtrl ctrl) async {
    if (!ctrl.isValid) return;
    ctrl.dirty = false;
    setState(() => ctrl.isEditing = false);
    await saveToleratingConflict(context, () => widget.repo.upsert(ctrl.buildRaum()));
  }

  void _discardEdit(_RowCtrl ctrl) {
    final raum = ctrl.raum;
    if (raum == null) return;
    ctrl.nameCtrl.text = raum.name;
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
    final raum = ctrl.buildRaum();
    setState(() {
      _newRow.dispose();
      _newRow = _makeNewRowCtrl();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _newRow.nameFocus.requestFocus();
    });
    await saveToleratingConflict(context, () => widget.repo.upsert(raum));
  }

  Future<void> _deleteRow(_RowCtrl ctrl) async {
    final raum = ctrl.raum;
    if (raum?.id == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Raum löschen?'),
        content: Text('„${raum!.name}" wirklich löschen?'),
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
      await saveToleratingConflict(context, () => widget.repo.delete(raum!));
    }
  }

  // ── Cell builders ──────────────────────────────────────────────────────────

  List<Widget> _buildExistingRowCells(BuildContext context, _RowCtrl ctrl) {
    if (!ctrl.isEditing) {
      return [
        TableCell(
          verticalAlignment: TableCellVerticalAlignment.middle,
          child: InkWell(
            onTap: () => _startEditing(ctrl),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              child: Text(
                ctrl.nameCtrl.text,
                style: const TextStyle(fontSize: 13),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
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
      _TextCell(
        controller: ctrl.nameCtrl,
        focusNode: ctrl.nameFocus,
        onEnter: () => _saveAndExitEdit(ctrl),
      ),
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
      _TextCell(
        controller: ctrl.nameCtrl,
        focusNode: ctrl.nameFocus,
        hint: '<< Name >>',
        onEnter: () => _commitNewRow(ctrl),
      ),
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

// ─── Text cell ───────────────────────────────────────────────────────────────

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
