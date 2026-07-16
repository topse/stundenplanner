import 'package:dart_couch/dart_couch.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:watch_it/watch_it.dart';

import '../../db/repositories/fach_repository.dart';
import '../../models/models.dart';
import '../../widgets/conflict_tolerant_save.dart';
import '../../widgets/editable_table.dart';

// ─── Column layout ──────────────────────────────────────────────────────────

const _kColumns = [
  EditableTableColumn(header: 'Name', width: FlexColumnWidth(3)),
  EditableTableColumn(header: 'Kürzel', width: FixedColumnWidth(90)),
  EditableTableColumn(header: '', width: FixedColumnWidth(48)), // delete
];

// ─── Row controller ──────────────────────────────────────────────────────────

class _RowCtrl {
  _RowCtrl({required this.fach})
      : nameCtrl = TextEditingController(text: fach?.name ?? ''),
        shortNameCtrl = TextEditingController(text: fach?.shortName ?? '');

  Fach? fach;

  final TextEditingController nameCtrl;
  final TextEditingController shortNameCtrl;

  final FocusNode nameFocus = FocusNode();
  final FocusNode shortNameFocus = FocusNode();

  bool dirty = false;
  bool isEditing = false;

  bool get isNewRow => fach == null;

  bool get hasFocus => nameFocus.hasFocus || shortNameFocus.hasFocus;

  bool get isValid =>
      nameCtrl.text.trim().isNotEmpty && shortNameCtrl.text.trim().isNotEmpty;

  Fach buildFach() {
    final base = fach ?? Fach(name: '', shortName: '');
    return base.copyWith(
      name: nameCtrl.text.trim(),
      shortName: shortNameCtrl.text.trim(),
    );
  }

  void syncFrom(Fach f) {
    if (!nameFocus.hasFocus) nameCtrl.text = f.name;
    if (!shortNameFocus.hasFocus) shortNameCtrl.text = f.shortName;
    fach = f;
    dirty = false;
  }

  void dispose() {
    nameCtrl.dispose();
    shortNameCtrl.dispose();
    nameFocus.dispose();
    shortNameFocus.dispose();
  }
}

// ─── Screen ─────────────────────────────────────────────────────────────────

class FaecherScreen extends StatefulWidget {
  const FaecherScreen({super.key});

  @override
  State<FaecherScreen> createState() => _FaecherScreenState();
}

class _FaecherScreenState extends State<FaecherScreen> {
  late final FachRepository _repo;
  late final Stream<List<Fach>> _stream;

  @override
  void initState() {
    super.initState();
    _repo = FachRepository(di<DartCouchDb>());
    _stream = _repo.watchAll();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Fächer')),
      body: StreamBuilder<List<Fach>>(
        stream: _stream,
        builder: (context, snap) {
          final faecher = snap.data;
          if (faecher == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return _FaecherTableBody(faecher: faecher, repo: _repo);
        },
      ),
    );
  }
}

// ─── Table body ──────────────────────────────────────────────────────────────

class _FaecherTableBody extends StatefulWidget {
  const _FaecherTableBody({required this.faecher, required this.repo});

  final List<Fach> faecher;
  final FachRepository repo;

  @override
  State<_FaecherTableBody> createState() => _FaecherTableBodyState();
}

class _FaecherTableBodyState extends State<_FaecherTableBody> {
  final List<_RowCtrl> _rows = [];
  late _RowCtrl _newRow;

  @override
  void initState() {
    super.initState();
    for (final f in widget.faecher) {
      _rows.add(_makeExistingCtrl(f));
    }
    _newRow = _makeNewRowCtrl();
  }

  @override
  void didUpdateWidget(_FaecherTableBody old) {
    super.didUpdateWidget(old);
    if (identical(old.faecher, widget.faecher)) return;
    _reconcile(widget.faecher);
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

  void _reconcile(List<Fach> incoming) {
    final byId = {for (final r in _rows) r.fach?.id: r};

    _rows.removeWhere((r) {
      final id = r.fach?.id;
      if (id != null && !incoming.any((f) => f.id == id)) {
        r.dispose();
        return true;
      }
      return false;
    });

    for (final f in incoming) {
      final existing = byId[f.id];
      if (existing != null) {
        existing.syncFrom(f);
      } else {
        _rows.add(_makeExistingCtrl(f));
      }
    }

    final order = {for (var i = 0; i < incoming.length; i++) incoming[i].id: i};
    _rows.sort(
      (a, b) => (order[a.fach?.id] ?? 0).compareTo(order[b.fach?.id] ?? 0),
    );
  }

  // ── Controller factories ───────────────────────────────────────────────────

  _RowCtrl _makeExistingCtrl(Fach f) {
    final ctrl = _RowCtrl(fach: f);
    _attachExistingListeners(ctrl);
    return ctrl;
  }

  _RowCtrl _makeNewRowCtrl() {
    final ctrl = _RowCtrl(fach: null);
    _attachNewRowListeners(ctrl);
    return ctrl;
  }

  void _attachExistingListeners(_RowCtrl ctrl) {
    for (final c in [ctrl.nameCtrl, ctrl.shortNameCtrl]) {
      c.addListener(() => ctrl.dirty = true);
    }
    ctrl.shortNameCtrl.addListener(() {
      if (mounted) setState(() {});
    });

    KeyEventResult handleEscape(FocusNode _, KeyEvent event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        _discardEdit(ctrl);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    ctrl.nameFocus.onKeyEvent = handleEscape;
    ctrl.shortNameFocus.onKeyEvent = handleEscape;

    void onFocusChange() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!ctrl.hasFocus && ctrl.isEditing) {
          if (ctrl.dirty && ctrl.isValid && !_isDuplicateShortName(ctrl)) {
            _saveAndExitEdit(ctrl);
          } else {
            _discardEdit(ctrl);
          }
        }
      });
    }

    ctrl.nameFocus.addListener(onFocusChange);
    ctrl.shortNameFocus.addListener(onFocusChange);
  }

  void _attachNewRowListeners(_RowCtrl ctrl) {
    ctrl.shortNameCtrl.addListener(() {
      if (mounted) setState(() {});
    });

    KeyEventResult handleEscape(FocusNode _, KeyEvent event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        _resetNewRow();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    ctrl.nameFocus.onKeyEvent = handleEscape;
    ctrl.shortNameFocus.onKeyEvent = handleEscape;

    ctrl.shortNameFocus.addListener(() {
      if (!ctrl.shortNameFocus.hasFocus) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!ctrl.hasFocus && ctrl.isValid && !_isDuplicateShortName(ctrl)) {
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

  // ── Short-name uniqueness ──────────────────────────────────────────────────

  Set<String> _existingShortNames({_RowCtrl? exclude}) => {
    for (final r in _rows)
      if (!identical(r, exclude) && (r.fach?.shortName.isNotEmpty ?? false))
        r.fach!.shortName.trim().toUpperCase(),
  };

  bool _isDuplicateShortName(_RowCtrl ctrl) {
    final v = ctrl.shortNameCtrl.text.trim().toUpperCase();
    return v.isNotEmpty && _existingShortNames(exclude: ctrl).contains(v);
  }

  // ── Save / commit / delete ─────────────────────────────────────────────────

  Future<void> _saveAndExitEdit(_RowCtrl ctrl) async {
    if (!ctrl.isValid || _isDuplicateShortName(ctrl)) return;
    ctrl.dirty = false;
    setState(() => ctrl.isEditing = false);
    await saveToleratingConflict(context, () => widget.repo.upsert(ctrl.buildFach()));
  }

  void _discardEdit(_RowCtrl ctrl) {
    final f = ctrl.fach;
    if (f == null) return;
    ctrl.nameCtrl.text = f.name;
    ctrl.shortNameCtrl.text = f.shortName;
    ctrl.dirty = false;
    setState(() => ctrl.isEditing = false);
    FocusScope.of(context).unfocus();
  }

  void _startEditing(_RowCtrl ctrl, FocusNode focusTo) {
    for (final r in _rows) {
      if (r.isEditing && !identical(r, ctrl)) {
        if (r.dirty && r.isValid && !_isDuplicateShortName(r)) {
          _saveAndExitEdit(r);
        } else {
          setState(() => r.isEditing = false);
        }
      }
    }
    setState(() => ctrl.isEditing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) focusTo.requestFocus();
    });
  }

  Future<void> _commitNewRow(_RowCtrl ctrl) async {
    if (!ctrl.isValid || _isDuplicateShortName(ctrl)) return;
    final fach = ctrl.buildFach();
    setState(() {
      _newRow.dispose();
      _newRow = _makeNewRowCtrl();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _newRow.nameFocus.requestFocus();
    });
    await saveToleratingConflict(context, () => widget.repo.upsert(fach));
  }

  Future<void> _deleteRow(_RowCtrl ctrl) async {
    final fach = ctrl.fach;
    if (fach?.id == null) return;
    final refs = await widget.repo.referenceCounts(fach!.id!);
    if (!mounted) return;
    if (!refs.isEmpty) {
      final lines = <String>[];
      if (refs.stunden > 0) {
        lines.add(
          '• ${refs.stunden} ${refs.stunden == 1 ? 'Stunde' : 'Stunden'} '
          'im Stundenplan',
        );
      }
      if (refs.lehrer > 0) {
        lines.add(
          '• ${refs.lehrer} ${refs.lehrer == 1 ? 'Lehrer' : 'Lehrer'} '
          'im Profil',
        );
      }
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Fach wird verwendet'),
          content: Text(
            '„${fach.name}" wird verwendet von:\n${lines.join('\n')}\n\n'
            'Bitte zuerst entfernen oder ersetzen.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Fach löschen?'),
        content: Text('„${fach.name}" wirklich löschen?'),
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
      await saveToleratingConflict(context, () => widget.repo.delete(fach));
    }
  }

  // ── Cell builders ──────────────────────────────────────────────────────────

  List<Widget> _buildExistingRowCells(BuildContext context, _RowCtrl ctrl) {
    if (!ctrl.isEditing) {
      return [
        TableCell(
          verticalAlignment: TableCellVerticalAlignment.middle,
          child: InkWell(
            onTap: () => _startEditing(ctrl, ctrl.nameFocus),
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
          child: InkWell(
            onTap: () => _startEditing(ctrl, ctrl.shortNameFocus),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              child: Text(
                ctrl.shortNameCtrl.text,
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

    void onEnter() => _saveAndExitEdit(ctrl);
    return [
      _TextCell(
        controller: ctrl.nameCtrl,
        focusNode: ctrl.nameFocus,
        nextFocus: ctrl.shortNameFocus,
        onEnter: onEnter,
      ),
      _TextCell(
        controller: ctrl.shortNameCtrl,
        focusNode: ctrl.shortNameFocus,
        nextFocus: null,
        textCapitalization: TextCapitalization.characters,
        onEnter: onEnter,
        hasError: _isDuplicateShortName(ctrl),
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
        nextFocus: ctrl.shortNameFocus,
        hint: '<< Name >>',
      ),
      _TextCell(
        controller: ctrl.shortNameCtrl,
        focusNode: ctrl.shortNameFocus,
        nextFocus: null,
        hint: 'z.B. E',
        textCapitalization: TextCapitalization.characters,
        onEnter: () => _commitNewRow(ctrl),
        hasError: _isDuplicateShortName(ctrl),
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
    required this.nextFocus,
    this.hint,
    this.textCapitalization = TextCapitalization.none,
    this.onEnter,
    this.hasError = false,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final FocusNode? nextFocus;
  final String? hint;
  final TextCapitalization textCapitalization;
  final VoidCallback? onEnter;
  final bool hasError;

  @override
  Widget build(BuildContext context) {
    final errorColor = Theme.of(context).colorScheme.error;
    final primaryColor = Theme.of(context).colorScheme.primary;
    return TableCell(
      verticalAlignment: TableCellVerticalAlignment.middle,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        textCapitalization: textCapitalization,
        textInputAction: nextFocus != null
            ? TextInputAction.next
            : TextInputAction.done,
        decoration: InputDecoration(
          hintText: hint,
          border: InputBorder.none,
          enabledBorder: hasError
              ? UnderlineInputBorder(
                  borderSide: BorderSide(color: errorColor),
                )
              : InputBorder.none,
          focusedBorder: hasError
              ? UnderlineInputBorder(
                  borderSide: BorderSide(color: errorColor, width: 2),
                )
              : UnderlineInputBorder(
                  borderSide: BorderSide(color: primaryColor, width: 2),
                ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 8,
            vertical: 10,
          ),
          isDense: true,
        ),
        style: TextStyle(fontSize: 13, color: hasError ? errorColor : null),
        onSubmitted: (_) {
          if (onEnter != null) {
            onEnter!();
          } else {
            nextFocus?.requestFocus();
          }
        },
      ),
    );
  }
}
