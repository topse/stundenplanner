import 'package:dart_couch/dart_couch.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:watch_it/watch_it.dart';

import '../../db/repositories/fach_repository.dart';
import '../../db/repositories/lehrer_repository.dart';
import '../../models/models.dart';
import '../../widgets/color_picker.dart';
import '../../widgets/conflict_tolerant_save.dart';
import '../../widgets/editable_table.dart';
import '../../widgets/multi_select_dialog.dart';

String formatHoursDe(double h) {
  if (h == h.truncateToDouble()) return h.toInt().toString();
  return h.toString().replaceAll('.', ',');
}

double? parseHoursDe(String raw) =>
    double.tryParse(raw.trim().replaceAll(',', '.'));

/// Generate a **unique** uppercase Kürzel from [nachname] (folding in [vorname]
/// on collision), avoiding every value in [existing] (compared case-insensitively).
///
/// Kürzel must be distinct — the wall renders teachers by shortName, and the
/// LLM constraint translator resolves names against them (ambiguous ones are
/// bounced back to the planner). Strategy, in order:
///  1. The first up-to-5 letters of the Nachname (the plain default).
///  2. On collision, fold in the Vorname: keep the length but swap the
///     Nachname's tail letter-by-letter for the Vorname's head
///     ("MÜLLE" → "MÜLLA" → "MÜLAN" → …), so a colliding pair still reads as
///     the same family with different first names.
///  3. If every letter variant is taken, replace the last letter with an
///     incrementing number ("MÜLL2", "MÜLL3", …).
/// Returns '' when the Nachname has no usable letters. Always terminates (3).
String generateShortName({
  required String nachname,
  required String vorname,
  required Set<String> existing,
}) {
  String clean(String s) =>
      s.replaceAll(RegExp(r'[^a-zA-ZäöüÄÖÜß]'), '').toUpperCase();
  final nach = clean(nachname);
  if (nach.isEmpty) return '';
  final vor = clean(vorname);
  final taken = {for (final e in existing) e.trim().toUpperCase()};

  final baseLen = nach.length.clamp(1, 5);
  final base = nach.substring(0, baseLen);

  // 1) plain Nachname base.
  if (!taken.contains(base)) return base;

  // 2) fold in the Vorname — cut one more Nachname letter, add one Vorname letter.
  for (var k = 1; k <= baseLen - 1 && k <= vor.length; k++) {
    final cand = nach.substring(0, baseLen - k) + vor.substring(0, k);
    if (!taken.contains(cand)) return cand;
  }

  // 3) numbers as the last letter (guaranteed to terminate).
  final prefix = baseLen > 1 ? base.substring(0, baseLen - 1) : base;
  for (var n = 2;; n++) {
    final cand = '$prefix$n';
    if (!taken.contains(cand)) return cand;
  }
}

// ─── Column layout ──────────────────────────────────────────────────────────

const _kColumns = [
  EditableTableColumn(header: '', width: FixedColumnWidth(52)), // color dot
  EditableTableColumn(header: 'Nachname', width: FlexColumnWidth(2)),
  EditableTableColumn(header: 'Vorname', width: FlexColumnWidth(2)),
  EditableTableColumn(header: 'Kürzel', width: FixedColumnWidth(90)),
  EditableTableColumn(header: 'Std/Wo', width: FixedColumnWidth(80)),
  EditableTableColumn(header: 'Fächer', width: FlexColumnWidth(3)),
  EditableTableColumn(header: '', width: FixedColumnWidth(48)), // delete
];

// ─── Row controller ──────────────────────────────────────────────────────────

class _RowCtrl {
  _RowCtrl({
    required this.lehrer,
    required this.color,
    required Set<String> fachIds,
  }) : fachIds = Set.of(fachIds),
       nameCtrl = TextEditingController(text: lehrer?.name ?? ''),
       vornameCtrl = TextEditingController(text: lehrer?.vorname ?? ''),
       shortNameCtrl = TextEditingController(text: lehrer?.shortName ?? ''),
       hoursCtrl = TextEditingController(
         text: lehrer != null ? formatHoursDe(lehrer.weeklyHours) : '',
       );

  Lehrer? lehrer;
  int color;
  Set<String> fachIds;

  final TextEditingController nameCtrl;
  final TextEditingController vornameCtrl;
  final TextEditingController shortNameCtrl;
  final TextEditingController hoursCtrl;

  final FocusNode nameFocus = FocusNode();
  final FocusNode vornameFocus = FocusNode();
  final FocusNode shortNameFocus = FocusNode();
  final FocusNode hoursFocus = FocusNode();

  bool dirty = false;
  bool isEditing = false;
  bool get isNewRow => lehrer == null;

  bool get hasFocus =>
      nameFocus.hasFocus ||
      vornameFocus.hasFocus ||
      shortNameFocus.hasFocus ||
      hoursFocus.hasFocus;

  bool get isValid =>
      nameCtrl.text.trim().isNotEmpty && shortNameCtrl.text.trim().isNotEmpty;

  Lehrer buildLehrer() {
    final base =
        lehrer ??
        Lehrer(name: '', shortName: '', color: color, weeklyHours: 24.5);
    return base.copyWith(
      name: nameCtrl.text.trim(),
      vorname: vornameCtrl.text.trim(),
      shortName: shortNameCtrl.text.trim(),
      color: color,
      weeklyHours: parseHoursDe(hoursCtrl.text) ?? 24.5,
      fachIds: fachIds.toList(),
    );
  }

  // Sync values from a freshly-received Lehrer without disturbing focused fields.
  void syncFrom(Lehrer l) {
    if (!nameFocus.hasFocus) nameCtrl.text = l.name;
    if (!vornameFocus.hasFocus) vornameCtrl.text = l.vorname;
    if (!shortNameFocus.hasFocus) shortNameCtrl.text = l.shortName;
    if (!hoursFocus.hasFocus) hoursCtrl.text = formatHoursDe(l.weeklyHours);
    color = l.color;
    fachIds = Set.of(l.fachIds);
    lehrer = l;
    dirty = false;
  }

  void dispose() {
    nameCtrl.dispose();
    vornameCtrl.dispose();
    shortNameCtrl.dispose();
    hoursCtrl.dispose();
    nameFocus.dispose();
    vornameFocus.dispose();
    shortNameFocus.dispose();
    hoursFocus.dispose();
  }
}

// ─── Screen ─────────────────────────────────────────────────────────────────

class LehrerScreen extends StatefulWidget {
  const LehrerScreen({super.key});

  @override
  State<LehrerScreen> createState() => _LehrerScreenState();
}

class _LehrerScreenState extends State<LehrerScreen> {
  late final LehrerRepository _lehrerRepo;
  late final FachRepository _fachRepo;
  late final Stream<List<Lehrer>> _lehrerStream;
  late final Stream<List<Fach>> _fachStream;

  @override
  void initState() {
    super.initState();
    final db = di<DartCouchDb>();
    _lehrerRepo = LehrerRepository(db);
    _fachRepo = FachRepository(db);
    _lehrerStream = _lehrerRepo.watchAll();
    _fachStream = _fachRepo.watchAll();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Lehrer')),
      body: StreamBuilder<List<Fach>>(
        stream: _fachStream,
        builder: (context, fachSnap) {
          return StreamBuilder<List<Lehrer>>(
            stream: _lehrerStream,
            builder: (context, snap) {
              final lehrers = snap.data;
              if (lehrers == null) {
                return const Center(child: CircularProgressIndicator());
              }
              return _LehrerTableBody(
                lehrers: lehrers,
                allFaecher: fachSnap.data ?? [],
                lehrerRepo: _lehrerRepo,
              );
            },
          );
        },
      ),
    );
  }
}

// ─── Table body ──────────────────────────────────────────────────────────────

class _LehrerTableBody extends StatefulWidget {
  const _LehrerTableBody({
    required this.lehrers,
    required this.allFaecher,
    required this.lehrerRepo,
  });

  final List<Lehrer> lehrers;
  final List<Fach> allFaecher;
  final LehrerRepository lehrerRepo;

  @override
  State<_LehrerTableBody> createState() => _LehrerTableBodyState();
}

class _LehrerTableBodyState extends State<_LehrerTableBody> {
  final List<_RowCtrl> _rows = [];
  late _RowCtrl _newRow;

  // Persists across rebuilds so every new row starts with the last chosen color.
  static int _lastColor = kPresetColors.first;

  @override
  void initState() {
    super.initState();
    for (final l in widget.lehrers) {
      _rows.add(_makeExistingCtrl(l));
    }
    _newRow = _makeNewRowCtrl();
  }

  @override
  void didUpdateWidget(_LehrerTableBody old) {
    super.didUpdateWidget(old);
    if (identical(old.lehrers, widget.lehrers)) return;
    _reconcile(widget.lehrers);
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

  void _reconcile(List<Lehrer> incoming) {
    final byId = {for (final r in _rows) r.lehrer?.id: r};

    // Remove rows whose lehrer was deleted.
    _rows.removeWhere((r) {
      final id = r.lehrer?.id;
      if (id != null && !incoming.any((l) => l.id == id)) {
        r.dispose();
        return true;
      }
      return false;
    });

    // Update existing or insert newly-appeared lehrers.
    for (final l in incoming) {
      final existing = byId[l.id];
      if (existing != null) {
        existing.syncFrom(l);
      } else {
        _rows.add(_makeExistingCtrl(l));
      }
    }

    // Keep order in sync with stream.
    final order = {for (var i = 0; i < incoming.length; i++) incoming[i].id: i};
    _rows.sort(
      (a, b) => (order[a.lehrer?.id] ?? 0).compareTo(order[b.lehrer?.id] ?? 0),
    );
  }

  // ── Controller factories ───────────────────────────────────────────────────

  _RowCtrl _makeExistingCtrl(Lehrer l) {
    final ctrl = _RowCtrl(
      lehrer: l,
      color: l.color,
      fachIds: Set.of(l.fachIds),
    );
    _attachExistingListeners(ctrl);
    return ctrl;
  }

  _RowCtrl _makeNewRowCtrl() {
    final ctrl = _RowCtrl(lehrer: null, color: _lastColor, fachIds: {});
    _attachNewRowListeners(ctrl);
    return ctrl;
  }

  void _attachExistingListeners(_RowCtrl ctrl) {
    for (final c in [
      ctrl.nameCtrl,
      ctrl.vornameCtrl,
      ctrl.shortNameCtrl,
      ctrl.hoursCtrl,
    ]) {
      c.addListener(() => ctrl.dirty = true);
    }
    // Rebuild on every shortName keystroke so the error indicator stays live.
    ctrl.shortNameCtrl.addListener(() {
      if (mounted) setState(() {});
    });

    ctrl.shortNameFocus.addListener(() {
      if (ctrl.shortNameFocus.hasFocus && ctrl.shortNameCtrl.text.isEmpty) {
        _autofillShortName(ctrl);
      }
    });

    ctrl.hoursFocus.addListener(() {
      if (ctrl.hoursFocus.hasFocus && ctrl.hoursCtrl.text.isEmpty) {
        _autofillHours(ctrl);
      }
    });

    // Escape key: discard edits on any text field in this row.
    KeyEventResult handleEscape(FocusNode _, KeyEvent event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        _discardEdit(ctrl);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    ctrl.nameFocus.onKeyEvent = handleEscape;
    ctrl.vornameFocus.onKeyEvent = handleEscape;
    ctrl.shortNameFocus.onKeyEvent = handleEscape;
    ctrl.hoursFocus.onKeyEvent = handleEscape;

    // Save + exit edit mode when focus leaves all text cells in this row.
    // If shortName is a duplicate, discard instead of saving.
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
    ctrl.vornameFocus.addListener(onFocusChange);
    ctrl.shortNameFocus.addListener(onFocusChange);
    ctrl.hoursFocus.addListener(onFocusChange);
  }

  void _resetNewRow() {
    setState(() {
      _newRow.dispose();
      _newRow = _makeNewRowCtrl();
    });
    FocusScope.of(context).unfocus();
  }

  void _attachNewRowListeners(_RowCtrl ctrl) {
    // Rebuild on every shortName keystroke so the error indicator stays live.
    ctrl.shortNameCtrl.addListener(() {
      if (mounted) setState(() {});
    });

    // Escape: discard everything typed in the new row.
    KeyEventResult handleEscape(FocusNode _, KeyEvent event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        _resetNewRow();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    ctrl.nameFocus.onKeyEvent = handleEscape;
    ctrl.vornameFocus.onKeyEvent = handleEscape;
    ctrl.shortNameFocus.onKeyEvent = handleEscape;
    ctrl.hoursFocus.onKeyEvent = handleEscape;

    ctrl.shortNameFocus.addListener(() {
      if (ctrl.shortNameFocus.hasFocus && ctrl.shortNameCtrl.text.isEmpty) {
        _autofillShortName(ctrl);
      }
    });

    ctrl.hoursFocus.addListener(() {
      if (ctrl.hoursFocus.hasFocus && ctrl.hoursCtrl.text.isEmpty) {
        _autofillHours(ctrl);
      }
      // Commit when focus leaves the hours field (Tab or click away).
      if (!ctrl.hoursFocus.hasFocus) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!ctrl.hasFocus && ctrl.isValid && !_isDuplicateShortName(ctrl)) {
            _commitNewRow(ctrl);
          }
        });
      }
    });
  }

  // ── Short-name uniqueness ──────────────────────────────────────────────────

  /// All saved shortNames except [exclude]'s own, uppercased.
  Set<String> _existingShortNames({_RowCtrl? exclude}) => {
    for (final r in _rows)
      if (!identical(r, exclude) && (r.lehrer?.shortName.isNotEmpty ?? false))
        r.lehrer!.shortName.trim().toUpperCase(),
  };

  bool _isDuplicateShortName(_RowCtrl ctrl) {
    final v = ctrl.shortNameCtrl.text.trim().toUpperCase();
    return v.isNotEmpty && _existingShortNames(exclude: ctrl).contains(v);
  }

  // ── Autofill helpers ───────────────────────────────────────────────────────

  void _autofillShortName(_RowCtrl ctrl) {
    final value = generateShortName(
      nachname: ctrl.nameCtrl.text,
      vorname: ctrl.vornameCtrl.text,
      existing: _existingShortNames(exclude: ctrl),
    );
    if (value.isEmpty) return;
    _setShortName(ctrl, value);
  }

  void _setShortName(_RowCtrl ctrl, String value) {
    ctrl.shortNameCtrl.value = TextEditingValue(
      text: value,
      selection: TextSelection(baseOffset: 0, extentOffset: value.length),
    );
  }

  void _autofillHours(_RowCtrl ctrl) {
    ctrl.hoursCtrl.value = const TextEditingValue(
      text: '24,5',
      selection: TextSelection(baseOffset: 0, extentOffset: 4),
    );
  }

  // ── Save / commit / delete ─────────────────────────────────────────────────

  Future<void> _saveRow(_RowCtrl ctrl) async {
    if (!ctrl.isValid) return;
    ctrl.dirty = false;
    await saveToleratingConflict(
      context,
      () => widget.lehrerRepo.upsert(ctrl.buildLehrer()),
    );
  }

  Future<void> _saveAndExitEdit(_RowCtrl ctrl) async {
    if (!ctrl.isValid || _isDuplicateShortName(ctrl)) return;
    ctrl.dirty = false;
    setState(() => ctrl.isEditing = false);
    await saveToleratingConflict(
      context,
      () => widget.lehrerRepo.upsert(ctrl.buildLehrer()),
    );
  }

  void _discardEdit(_RowCtrl ctrl) {
    final l = ctrl.lehrer;
    if (l == null) return;
    ctrl.nameCtrl.text = l.name;
    ctrl.vornameCtrl.text = l.vorname;
    ctrl.shortNameCtrl.text = l.shortName;
    ctrl.hoursCtrl.text = formatHoursDe(l.weeklyHours);
    ctrl.color = l.color;
    ctrl.fachIds = Set.of(l.fachIds);
    ctrl.dirty = false;
    setState(() => ctrl.isEditing = false);
    FocusScope.of(context).unfocus();
  }

  void _startEditing(_RowCtrl ctrl, FocusNode focusTo) {
    // Commit or cancel any other row currently being edited.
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
    _lastColor = ctrl.color;
    final lehrer = ctrl.buildLehrer();
    setState(() {
      _newRow.dispose();
      _newRow = _makeNewRowCtrl();
    });
    // Focus the fresh new row so rapid entry continues without a click.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _newRow.nameFocus.requestFocus();
    });
    await saveToleratingConflict(context, () => widget.lehrerRepo.upsert(lehrer));
  }

  Future<void> _deleteRow(_RowCtrl ctrl) async {
    final lehrer = ctrl.lehrer;
    if (lehrer?.id == null) return;
    final count = await widget.lehrerRepo.referencingStundenCount(lehrer!.id!);
    if (!mounted) return;
    if (count > 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Lehrer löschen?'),
          content: Text(
            '„${lehrer.name}" ist in $count '
            '${count == 1 ? 'Stunde' : 'Stunden'} eingeplant.\n'
            'Sollen der Lehrer und alle zugehörigen Stunden gelöscht werden?',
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
              child: const Text('Lehrer + Stunden löschen'),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted) {
        await saveToleratingConflict(
          context,
          () => widget.lehrerRepo.deleteWithStunden(lehrer),
        );
      }
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Lehrer löschen?'),
        content: Text('„${lehrer.name}" wirklich löschen?'),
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
      await saveToleratingConflict(context, () => widget.lehrerRepo.delete(lehrer));
    }
  }

  // ── Color / Fächer pickers ─────────────────────────────────────────────────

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

  Future<void> _pickFaecher(_RowCtrl ctrl, {required bool isNew}) async {
    final result = await showMultiSelectDialog<Fach>(
      context: context,
      title: 'Fächer',
      items: widget.allFaecher,
      selected: ctrl.fachIds,
      idOf: (f) => f.id!,
      labelOf: (f) => '${f.name} (${f.shortName})',
      searchableOf: (f) => '${f.shortName} ${f.name}',
      searchHint: 'Fach suchen…',
      emptyHint: 'Kein Fach gefunden',
    );
    if (result == null || !mounted) return;
    setState(() => ctrl.fachIds = result);
    if (!isNew) {
      ctrl.dirty = true;
      await _saveRow(ctrl);
    }
  }

  // ── Cell builder ───────────────────────────────────────────────────────────

  /// Shared color-dot cell (always interactive, saves immediately).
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

  /// Fächer cell for existing rows: renders as an OutlinedButton so it is
  /// obviously clickable even when the row is in view mode.
  TableCell _faecherCellExisting(BuildContext context, _RowCtrl ctrl) {
    final fachLabel = widget.allFaecher
        .where((f) => ctrl.fachIds.contains(f.id))
        .map((f) => f.shortName)
        .join(', ');
    final isEmpty = fachLabel.isEmpty;
    return TableCell(
      verticalAlignment: TableCellVerticalAlignment.middle,
      child: ExcludeFocus(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: OutlinedButton(
            onPressed: () => _pickFaecher(ctrl, isNew: false),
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
              isEmpty ? 'Keine Fächer' : fachLabel,
              style: const TextStyle(fontSize: 13),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
    );
  }

  /// Fächer cell for the new row: plain InkWell with hint text.
  TableCell _faecherCellNew(BuildContext context, _RowCtrl ctrl) {
    final fachLabel = widget.allFaecher
        .where((f) => ctrl.fachIds.contains(f.id))
        .map((f) => f.shortName)
        .join(', ');
    return TableCell(
      verticalAlignment: TableCellVerticalAlignment.middle,
      child: ExcludeFocus(
        child: InkWell(
          onTap: () => _pickFaecher(ctrl, isNew: true),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Text(
              fachLabel.isEmpty ? 'Fächer wählen…' : fachLabel,
              style: TextStyle(
                fontSize: 13,
                color: fachLabel.isEmpty ? Theme.of(context).hintColor : null,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// View-mode text cell: tapping starts editing and focuses [focusTo].
  TableCell _viewCell(String text, _RowCtrl ctrl, FocusNode focusTo) {
    return TableCell(
      verticalAlignment: TableCellVerticalAlignment.middle,
      child: InkWell(
        onTap: () => _startEditing(ctrl, focusTo),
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

  List<Widget> _buildRowCells(BuildContext context, _RowCtrl ctrl, bool isNew) {
    if (!isNew) return _buildExistingRowCells(context, ctrl);
    return _buildNewRowCells(context, ctrl);
  }

  List<Widget> _buildExistingRowCells(BuildContext context, _RowCtrl ctrl) {
    if (!ctrl.isEditing) {
      // ── View mode ──────────────────────────────────────────────────────────
      return [
        _colorCell(ctrl, isNew: false),
        _viewCell(ctrl.nameCtrl.text, ctrl, ctrl.nameFocus),
        _viewCell(ctrl.vornameCtrl.text, ctrl, ctrl.vornameFocus),
        _viewCell(ctrl.shortNameCtrl.text, ctrl, ctrl.shortNameFocus),
        _viewCell(ctrl.hoursCtrl.text, ctrl, ctrl.hoursFocus),
        _faecherCellExisting(context, ctrl),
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

    // ── Edit mode ─────────────────────────────────────────────────────────
    // Enter on any text field saves and exits. Tab traverses within the row.
    void onEnter() => _saveAndExitEdit(ctrl);
    return [
      _colorCell(ctrl, isNew: false),
      _TextCell(
        controller: ctrl.nameCtrl,
        focusNode: ctrl.nameFocus,
        nextFocus: ctrl.vornameFocus,
        onEnter: onEnter,
      ),
      _TextCell(
        controller: ctrl.vornameCtrl,
        focusNode: ctrl.vornameFocus,
        nextFocus: ctrl.shortNameFocus,
        onEnter: onEnter,
      ),
      _TextCell(
        controller: ctrl.shortNameCtrl,
        focusNode: ctrl.shortNameFocus,
        nextFocus: ctrl.hoursFocus,
        textCapitalization: TextCapitalization.characters,
        onEnter: onEnter,
        hasError: _isDuplicateShortName(ctrl),
      ),
      _TextCell(
        controller: ctrl.hoursCtrl,
        focusNode: ctrl.hoursFocus,
        nextFocus: null,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onEnter: onEnter,
      ),
      _faecherCellExisting(context, ctrl),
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
        nextFocus: ctrl.vornameFocus,
        hint: '<< Nachname >>',
      ),
      _TextCell(
        controller: ctrl.vornameCtrl,
        focusNode: ctrl.vornameFocus,
        nextFocus: ctrl.shortNameFocus,
        hint: '<< Vorname >>',
      ),
      _TextCell(
        controller: ctrl.shortNameCtrl,
        focusNode: ctrl.shortNameFocus,
        nextFocus: ctrl.hoursFocus,
        hint: 'z.B. MUS',
        textCapitalization: TextCapitalization.characters,
        hasError: _isDuplicateShortName(ctrl),
      ),
      _TextCell(
        controller: ctrl.hoursCtrl,
        focusNode: ctrl.hoursFocus,
        nextFocus: null,
        //hint: '24,5',
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onEnter: () => _commitNewRow(ctrl),
      ),
      _faecherCellNew(context, ctrl),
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
      rowBuilder: (ctx, i) => _buildRowCells(ctx, _rows[i], false),
      newRowCells: _buildRowCells(context, _newRow, true),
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
    this.keyboardType,
    this.textCapitalization = TextCapitalization.none,
    this.onEnter,
    this.hasError = false,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final FocusNode? nextFocus;
  final String? hint;
  final TextInputType? keyboardType;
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
        keyboardType: keyboardType,
        textCapitalization: textCapitalization,
        textInputAction: nextFocus != null
            ? TextInputAction.next
            : TextInputAction.done,
        decoration: InputDecoration(
          hintText: hint,
          border: InputBorder.none,
          enabledBorder: hasError
              ? UnderlineInputBorder(borderSide: BorderSide(color: errorColor))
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

// (colour picker dialog lives in lib/widgets/color_picker.dart)

