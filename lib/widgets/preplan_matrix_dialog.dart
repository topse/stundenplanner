import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../wall/drag_session.dart';
import '../wall/preplan_logic.dart';
import '../wall/preplan_model.dart';
import '../wall/timetable_data_model.dart';
import '../wall/wall_filter.dart';
import 'class_sidebar.dart';
import 'faktor_edit_dialog.dart';
import 'wall_viewport.dart';

/// Full-screen Pre-Plan (Vorplanung) matrix: rows = classes, columns =
/// teachers (rotated short names). Each cell shows the **planned** count of
/// that teacher in that class (sum over the class's blueprints that include
/// the teacher — combined/paired shape is invisible here). The AppBar carries
/// two QGroupBox-style fieldsets ([_groupBox]) of checkboxes, each with a
/// **Matrix** and a **Summen** member: the **Gewichte** box weights the cell
/// values / the teacher-header totals (raw vs. weighted); the **Ist-Werte** box
/// adds the placed value to the cells (`planned / real`) / a second `Ist: …`
/// header line.
///
/// Tapping a cell edits the planned value via [PreplanModel.setPlanned] (the
/// locked increment / dissolve algorithm); tapping a class name docks the
/// shared [ClassSidebar] as a detail view and gives the row a class-color
/// selection border.
class PreplanMatrixDialog extends StatefulWidget {
  const PreplanMatrixDialog({
    required this.model,
    required this.preplan,
    required this.dragSession,
    this.filter,
    super.key,
  });

  final TimetableDataModel model;
  final PreplanModel preplan;
  final ValueNotifier<DragSession?> dragSession;

  /// Wall search/filter state, forwarded to the docked [ClassSidebar] so its
  /// row menus can offer "In Lehrer-Filter".
  final ValueNotifier<FilterState>? filter;

  @override
  State<PreplanMatrixDialog> createState() => _PreplanMatrixDialogState();
}

class _PreplanMatrixDialogState extends State<PreplanMatrixDialog> {
  // The four checkbox states. Defaults (Gewichte Summen on; Ist in both cells
  // and sums on; Gewichte cells off) match [UserSettings]'s field defaults, so
  // a first open with no saved settings looks the same either way. Restored
  // from + persisted to the per-user settings doc via the model.

  /// Weight the matrix **cell** values (raw count vs. weighted hours).
  bool _weightedMatrix = false;

  /// Weight the teacher-header **totals** (planned + Ist) independently of the
  /// cells — the sums are what you compare against `weeklyHours` soll.
  bool _weightedSummen = true;

  bool _showReal = true;

  /// When on, each teacher header gains a second line with the placed (Ist)
  /// total below its planned total — the Vorplanung-vs-wall comparison for the
  /// column sums (the cell-level comparison is [_showReal]).
  bool _showIstSummen = true;

  /// Class selected for the docked detail sidebar (null = none).
  String? _detailKlasseId;

  /// Programmatic zoom handle for the matrix' [WallViewport], driven by the
  /// Ctrl+Plus / Ctrl+Minus shortcuts (mirrors the wall).
  final _viewportController = WallViewportController();

  @override
  void initState() {
    super.initState();
    // Restore the persisted checkbox states. `matrixSettings` is a synchronous
    // in-memory read of the live settings handle (no async clobber race), and
    // is null only without a session → keep the field defaults.
    final s = widget.model.matrixSettings;
    if (s != null) {
      _weightedMatrix = s.matrixWeightCells;
      _weightedSummen = s.matrixWeightSums;
      _showReal = s.matrixIstCells;
      _showIstSummen = s.matrixIstSums;
    }
  }

  /// Persist the four checkbox states (fire-and-forget, per-user, live-synced).
  void _persistMatrix() => widget.model.saveMatrixSettings(
        weightCells: _weightedMatrix,
        weightSums: _weightedSummen,
        istCells: _showReal,
        istSums: _showIstSummen,
      );

  /// Ctrl+Plus / Ctrl+Minus step the matrix zoom around the viewport center;
  /// every other gesture (wheel, two-finger, middle-drag) lives in
  /// [WallViewport]. The `Focus` scoping means an open cell-edit dialog or a
  /// focused sidebar field never reaches this handler.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (!HardwareKeyboard.instance.isControlPressed) {
      return KeyEventResult.ignored;
    }
    final lk = event.logicalKey;
    final isZoomIn =
        lk == LogicalKeyboardKey.equal ||
        lk == LogicalKeyboardKey.add ||
        lk == LogicalKeyboardKey.numpadAdd;
    final isZoomOut =
        lk == LogicalKeyboardKey.minus ||
        lk == LogicalKeyboardKey.numpadSubtract;
    if (isZoomIn) {
      _viewportController.zoomIn();
      return KeyEventResult.handled;
    }
    if (isZoomOut) {
      _viewportController.zoomOut();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          // A little taller than the default so the two bordered toggle
          // group-boxes (with their legend labels straddling the border) sit
          // comfortably.
          toolbarHeight: 62,
          title: const Text('Vorplanung — Matrix'),
          leading: IconButton(
            icon: const Icon(Icons.close),
            tooltip: 'Schließen',
            onPressed: () => Navigator.of(context).pop(),
          ),
          actions: [
            _groupBox(theme, 'Gewichte', [
              _toggle(theme, 'Matrix', _weightedMatrix, (v) {
                setState(() => _weightedMatrix = v);
                _persistMatrix();
              }),
              _toggle(theme, 'Summen', _weightedSummen, (v) {
                setState(() => _weightedSummen = v);
                _persistMatrix();
              }),
            ]),
            _groupBox(theme, 'Ist-Werte', [
              _toggle(theme, 'Matrix', _showReal, (v) {
                setState(() => _showReal = v);
                _persistMatrix();
              }),
              _toggle(theme, 'Summen', _showIstSummen, (v) {
                setState(() => _showIstSummen = v);
                _persistMatrix();
              }),
            ]),
            const SizedBox(width: 8),
          ],
        ),
        body: _buildBody(theme),
      ),
    );
  }

  /// A QGroupBox-style bordered cluster (à la Qt): an outlined rounded box with
  /// [label] as a small legend straddling the top border, holding the
  /// [children] toggles in a row. Built by hand (not `InputDecorator`, which
  /// rejects the unbounded width of an AppBar `actions` slot) — a bounded
  /// `Container` for the border + a `Stack`-positioned legend whose
  /// surface-coloured background "interrupts" the border line behind it.
  Widget _groupBox(ThemeData theme, String label, List<Widget> children) {
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
            decoration: BoxDecoration(
              border: Border.all(color: scheme.outlineVariant),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: children),
          ),
          Positioned(
            left: 10,
            top: -7,
            child: ColoredBox(
              // Matches the AppBar background so the legend cuts the border.
              color: scheme.surface,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.preplan.revision,
        widget.model.lehrerListListenable,
        widget.model.klasseOrder,
      ]),
      builder: (context, _) {
        final teachers = widget.model.lehrerListListenable.value;
        final klassen = [
          for (final id in widget.model.klasseOrder.value)
            widget.model.klasseFor(id).value,
        ].whereType<Klasse>().toList();

        if (teachers.isEmpty || klassen.isEmpty) {
          return Center(
            child: Text(
              'Mindestens eine Klasse und eine Lehrkraft nötig.',
              style: theme.textTheme.bodyMedium,
            ),
          );
        }

        // Detail sidebar closes itself if its class vanished.
        final detailKlasse = _detailKlasseId == null
            ? null
            : klassen.where((k) => k.id == _detailKlasseId).firstOrNull;

        return Focus(
          autofocus: true,
          onKeyEvent: _onKey,
          child: Row(
            children: [
              Expanded(
                child: _MatrixGrid(
                  model: widget.model,
                  preplan: widget.preplan,
                  teachers: teachers,
                  klassen: klassen,
                  weightedMatrix: _weightedMatrix,
                  weightedSummen: _weightedSummen,
                  showReal: _showReal,
                  showIstSummen: _showIstSummen,
                  selectedKlasseId: _detailKlasseId,
                  viewportController: _viewportController,
                  onSelectKlasse: (id) => setState(
                    () => _detailKlasseId = _detailKlasseId == id ? null : id,
                  ),
                  onEditCell: _editCell,
                ),
              ),
              if (detailKlasse != null)
                ClassSidebar(
                  model: widget.model,
                  preplan: widget.preplan,
                  klasseId: detailKlasse.id!,
                  dragSession: widget.dragSession,
                  filter: widget.filter,
                  onClose: () => setState(() => _detailKlasseId = null),
                ),
            ],
          ),
        );
      },
    );
  }

  // Compact labelled checkbox (mirrors the Qt QGroupBox reference) so two fit
  // inside an AppBar group-box. Tapping the label or the box toggles.
  Widget _toggle(
    ThemeData theme,
    String label,
    bool value,
    ValueChanged<bool> onChanged,
  ) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: Checkbox(
                value: value,
                onChanged: (v) => onChanged(v ?? false),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
            ),
            const SizedBox(width: 4),
            Text(label, style: theme.textTheme.labelMedium),
          ],
        ),
      ),
    );
  }

  Future<void> _editCell(Klasse klasse, Lehrer teacher) async {
    final messenger = ScaffoldMessenger.of(context);
    final current = widget.preplan.plannedFor(klasse.id!, teacher.id!);
    final target = await showDialog<int>(
      context: context,
      builder: (ctx) => _PlannedEditDialog(
        title: '${teacher.shortName} in ${klasse.name}',
        initial: current,
      ),
    );
    if (target == null || target == current) return;
    final notes = await widget.preplan.setPlanned(
      klasseId: klasse.id!,
      teacherId: teacher.id!,
      target: target,
    );
    if (notes.isNotEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(notes.join(' · '))));
    }
  }
}

/// The matrix grid with a frozen header row (teachers) and frozen first column
/// (classes), hosted in a [WallViewport] so it pans and zooms exactly like the
/// wall (mouse wheel, two-finger pinch, middle-drag, Ctrl+±). The frozen panes
/// track the body's translation *and* scale; the top-left corner stays fixed.
class _MatrixGrid extends StatelessWidget {
  const _MatrixGrid({
    required this.model,
    required this.preplan,
    required this.teachers,
    required this.klassen,
    required this.weightedMatrix,
    required this.weightedSummen,
    required this.showReal,
    required this.showIstSummen,
    required this.selectedKlasseId,
    required this.viewportController,
    required this.onSelectKlasse,
    required this.onEditCell,
  });

  final TimetableDataModel model;
  final PreplanModel preplan;
  final List<Lehrer> teachers;
  final List<Klasse> klassen;
  final bool weightedMatrix;
  final bool weightedSummen;
  final bool showReal;
  final bool showIstSummen;
  final String? selectedKlasseId;
  final WallViewportController viewportController;
  final ValueChanged<String> onSelectKlasse;
  final void Function(Klasse, Lehrer) onEditCell;

  static const _classColW = 120.0;
  static const _cellW = 58.0;
  static const _cellH = 38.0;
  static const _headerH = 104.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // WallViewport overlays the pinned [leading] column / [corner] on top of
    // the leftmost [leadingWidth] of the body and header, so both reserve that
    // strip (inset by _classColW) and the real grid begins after it — exactly
    // how the wall composes its row-label column.
    return WallViewport(
      controller: viewportController,
      headerHeight: _headerH,
      contentWidth: _classColW + teachers.length * _cellW,
      bodyHeight: klassen.length * _cellH,
      leadingWidth: _classColW,
      // The matrix is often smaller than the viewport; a fit-to-viewport floor
      // would force it to max zoom. A plain minScale floor keeps it pinned
      // top-left at 1× until the user actively zooms.
      fitMinScaleToViewport: false,
      minScale: 0.2,
      maxScale: 3.0,
      frozenPaneDecoration: BoxDecoration(color: scheme.surface),
      corner: _corner(context),
      header: Padding(
        padding: const EdgeInsets.only(left: _classColW),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [for (final t in teachers) _teacherHeader(context, t)],
        ),
      ),
      leading: Column(
        mainAxisSize: MainAxisSize.min,
        children: [for (final k in klassen) _classCell(context, k)],
      ),
      body: Padding(
        padding: const EdgeInsets.only(left: _classColW),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final k in klassen)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [for (final t in teachers) _bodyCell(context, k, t)],
              ),
          ],
        ),
      ),
    );
  }

  Widget _corner(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: _classColW,
      height: _headerH,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        border: Border(
          right: BorderSide(color: scheme.outlineVariant),
          bottom: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      alignment: Alignment.bottomLeft,
      padding: const EdgeInsets.all(6),
      child: Text(
        'Klasse \\ Lehrer',
        style: Theme.of(context).textTheme.labelSmall,
      ),
    );
  }

  Widget _teacherHeader(BuildContext context, Lehrer t) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final total = _teacherPlannedTotal(t);
    final soll = t.weeklyHours.toDouble();
    // "Too much" is the hard warning (red); under-soll is expected mid-planning
    // so it stays neutral. Soll only shown/compared when it's set (> 0).
    final over = soll > 0 && total > soll;
    final totalLabel = soll > 0
        ? '${_fmt(total)}/${_fmtSoll(soll)}'
        : _fmt(total);
    final realTotal = showIstSummen ? _teacherRealTotal(t) : 0.0;
    final realOver = soll > 0 && realTotal > soll;
    return Container(
      width: _cellW,
      height: _headerH,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: RotatedBox(
                quarterTurns: 3,
                child: Text(
                  t.shortName,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
          Tooltip(
            message:
                'Geplant gesamt'
                '${soll > 0 ? ' / Soll ${_fmtSoll(soll)} h' : ''}',
            child: Text(
              totalLabel,
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: over ? Colors.red.shade800 : scheme.onSurfaceVariant,
              ),
            ),
          ),
          if (showIstSummen)
            Tooltip(
              message: 'Platziert (Ist) gesamt',
              child: Text(
                'Ist: ${_fmt(realTotal)}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: realOver
                      ? Colors.red.shade800
                      : scheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _classCell(BuildContext context, Klasse k) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final selected = k.id == selectedKlasseId;
    final color = Color(k.color);
    final summary = preplan.slotSummaryForKlasse(k.id!);
    return InkWell(
      onTap: () => onSelectKlasse(k.id!),
      child: Container(
        width: _classColW,
        height: _cellH,
        decoration: BoxDecoration(
          color: selected
              ? color.withValues(alpha: 0.25)
              : color.withValues(alpha: 0.08),
          border: Border(
            right: BorderSide(color: scheme.outlineVariant),
            bottom: BorderSide(color: scheme.outlineVariant),
            left: BorderSide(
              color: selected
                  ? color.withValues(alpha: 0.8)
                  : Colors.transparent,
              width: 3,
            ),
          ),
        ),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                k.name,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            _faktorChip(context, k),
            const SizedBox(width: 4),
            _MergeInfoAnchor(
              summary: summary,
              model: model,
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The class' `lehrerStundenFaktor` shown between the name and Σ, tappable to
  /// edit (the tap is absorbed so it doesn't also select the class). Dimmed at
  /// the default 1.00, tinted primary when a non-default weight is set.
  Widget _faktorChip(BuildContext context, Klasse k) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDefault = (k.lehrerStundenFaktor - 1.0).abs() < 0.001;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _editFaktor(context, k),
      child: Tooltip(
        message: 'Gewicht (Lehrer-Faktor) — tippen zum Ändern',
        child: Text(
          '×${k.lehrerStundenFaktor.toStringAsFixed(2)}',
          style: theme.textTheme.labelSmall?.copyWith(
            fontWeight: FontWeight.w600,
            color: isDefault
                ? scheme.onSurfaceVariant.withValues(alpha: 0.5)
                : scheme.primary,
          ),
        ),
      ),
    );
  }

  Future<void> _editFaktor(BuildContext context, Klasse k) async {
    final result = await showKlasseFaktorDialog(
      context,
      initial: k.lehrerStundenFaktor,
    );
    if (result != null && result > 0) {
      await model.setKlasseFaktor(k, result);
    }
  }

  Widget _bodyCell(BuildContext context, Klasse k, Lehrer t) {
    final scheme = Theme.of(context).colorScheme;
    final selected = k.id == selectedKlasseId;
    final planned = preplan.plannedFor(k.id!, t.id!);
    final real = preplan.realFor(k.id!, t.id!);
    final delta = real.raw - planned;
    final tint = delta == 0
        ? null
        : (delta.abs() == 1 ? Colors.orange.shade800 : Colors.red.shade800);

    final plannedStr = weightedMatrix
        ? preplan.plannedWeightedFor(k.id!, t.id!).toStringAsFixed(1)
        : '$planned';
    final realStr = weightedMatrix
        ? real.weighted.toStringAsFixed(1)
        : '${real.raw}';

    return InkWell(
      onTap: () => onEditCell(k, t),
      child: Container(
        width: _cellW,
        height: _cellH,
        decoration: BoxDecoration(
          color: selected
              ? Color(k.color).withValues(alpha: 0.10)
              : Colors.transparent,
          border: Border(
            right: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.4),
            ),
            bottom: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.4),
            ),
          ),
        ),
        alignment: Alignment.center,
        // Plain Text widgets (not Text.rich) so the real part keeps its tint
        // and so widget tests can find the count by `find.text`.
        // FittedBox keeps wide values (e.g. weighted "2.0 / 0.0") inside the
        // fixed cell width instead of overflowing.
        child: DefaultTextStyle.merge(
          style: Theme.of(context).textTheme.bodySmall,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: planned == 0 && real.raw == 0
                ? Text(
                    '·',
                    style: TextStyle(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.4),
                    ),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        plannedStr,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: planned == 0 ? scheme.onSurfaceVariant : null,
                        ),
                      ),
                      if (showReal) ...[
                        const Text(' / '),
                        Text(realStr, style: TextStyle(color: tint)),
                      ],
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  /// Total planned for one teacher across all classes (column sum), raw or
  /// weighted per the **Gewichte Summen** toggle.
  double _teacherPlannedTotal(Lehrer t) {
    var sum = 0.0;
    for (final k in klassen) {
      sum += weightedSummen
          ? preplan.plannedWeightedFor(k.id!, t.id!)
          : preplan.plannedFor(k.id!, t.id!).toDouble();
    }
    return sum;
  }

  /// Total placed (Ist) for one teacher across all classes (column sum), raw
  /// or weighted per the **Gewichte Summen** toggle. Shown as the "Ist: …"
  /// header line when the "Ist Summen" toggle is on.
  double _teacherRealTotal(Lehrer t) {
    var sum = 0.0;
    for (final k in klassen) {
      final r = preplan.realFor(k.id!, t.id!);
      sum += weightedSummen ? r.weighted : r.raw.toDouble();
    }
    return sum;
  }

  String _fmt(double v) =>
      weightedSummen ? v.toStringAsFixed(1) : v.toStringAsFixed(0);

  /// Soll (target) hours always show their fractional part (e.g. `25.5`),
  /// even when the Gewichte toggle is off — a teacher's weekly target can be a
  /// half hour, unlike planned totals which are raw integer slot counts.
  String _fmtSoll(double v) =>
      v == v.truncateToDouble() ? v.toStringAsFixed(0) : v.toString();
}

/// `−  value  +` plus a text field for editing one matrix cell's planned count.
class _PlannedEditDialog extends StatefulWidget {
  const _PlannedEditDialog({required this.title, required this.initial});

  final String title;
  final int initial;

  @override
  State<_PlannedEditDialog> createState() => _PlannedEditDialogState();
}

class _PlannedEditDialogState extends State<_PlannedEditDialog> {
  late final _controller = TextEditingController(text: '${widget.initial}')
    // Select the whole value on open so a keyboard user can type the new
    // number straight over it and press Enter.
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: '${widget.initial}'.length,
    );

  /// Current field value, clamped to >= 0; falls back to 0 on empty/garbage
  /// input so the +/- buttons and submit always have a sane base.
  int get _value {
    final parsed = int.tryParse(_controller.text.trim()) ?? 0;
    return parsed < 0 ? 0 : parsed;
  }

  void _setValue(int v) {
    final clamped = v < 0 ? 0 : v;
    _controller.text = '$clamped';
    setState(() {});
  }

  void _submit() => Navigator.pop(context, _value);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.remove),
            onPressed: _value > 0 ? () => _setValue(_value - 1) : null,
          ),
          SizedBox(
            width: 72,
            child: TextField(
              controller: _controller,
              autofocus: true,
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              style: Theme.of(context).textTheme.headlineSmall,
              decoration: const InputDecoration(border: OutlineInputBorder()),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: () => _setValue(_value + 1),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Abbrechen'),
        ),
        FilledButton(onPressed: _submit, child: const Text('OK')),
      ],
    );
  }
}

/// The class Σ (occupied-slot count), marked with `*` when combined slots make
/// it lower than the sum of the per-teacher cells. Mouse-hover shows an info
/// card explaining which lessons were counted together; a click/tap **pins**
/// it (so it survives the pointer leaving), dismissed by an outside tap. When
/// there are no merges it degrades to a plain tooltip.
class _MergeInfoAnchor extends StatefulWidget {
  const _MergeInfoAnchor({
    required this.summary,
    required this.model,
    required this.style,
  });

  final KlasseSlotSummary summary;
  final TimetableDataModel model;
  final TextStyle? style;

  @override
  State<_MergeInfoAnchor> createState() => _MergeInfoAnchorState();
}

class _MergeInfoAnchorState extends State<_MergeInfoAnchor> {
  final _link = LayerLink();
  OverlayEntry? _entry;
  bool _pinned = false;

  bool get _showing => _entry != null;

  @override
  void didUpdateWidget(_MergeInfoAnchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_showing) return;
    // Content changed under an open card: refresh it, or close it if the
    // merges are gone.
    if (!widget.summary.hasMerges) {
      _hide();
    } else {
      _entry!.markNeedsBuild();
    }
  }

  @override
  void dispose() {
    _entry?.remove();
    _entry = null;
    super.dispose();
  }

  void _show({required bool pinned}) {
    _pinned = _pinned || pinned;
    if (_showing) {
      _entry!.markNeedsBuild();
      return;
    }
    _entry = OverlayEntry(builder: _buildOverlay);
    Overlay.of(context).insert(_entry!);
  }

  void _hide() {
    _entry?.remove();
    _entry = null;
    _pinned = false;
  }

  void _hideIfUnpinned() {
    if (!_pinned) _hide();
  }

  Widget _buildOverlay(BuildContext context) {
    // Full-screen tap barrier only while pinned — during hover it must not
    // block the mouse (that would swallow the grid's own hover / MouseRegion
    // exit). The card itself is IgnorePointer while unpinned for the same
    // reason.
    return Stack(
      children: [
        if (_pinned)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _hide,
            ),
          ),
        CompositedTransformFollower(
          link: _link,
          targetAnchor: Alignment.bottomRight,
          followerAnchor: Alignment.topRight,
          offset: const Offset(0, 4),
          child: IgnorePointer(ignoring: !_pinned, child: _card(context)),
        ),
      ],
    );
  }

  Widget _card(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 260),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Gemeinsam gezählte Slots',
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            for (final m in widget.summary.merges)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  '• ${_mergeLabel(m)}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _mergeLabel(KlasseSlotMerge m) {
    final teachers = m.members
        .map((mem) => widget.model.lehrerById(mem.teacherId)?.shortName ?? '?')
        .join(' + ');
    return '$teachers · kombiniert · ${m.count}×';
  }

  @override
  Widget build(BuildContext context) {
    final label =
        'Σ${widget.summary.slots}${widget.summary.hasMerges ? '*' : ''}';
    final text = Text(label, style: widget.style);
    if (!widget.summary.hasMerges) {
      return Tooltip(
        message:
            'Belegte Slots in dieser Klasse (Mehrlehrer-Slot zählt einmal)',
        child: text,
      );
    }
    return CompositedTransformTarget(
      link: _link,
      child: MouseRegion(
        onEnter: (_) => _show(pinned: false),
        onExit: (_) => _hideIfUnpinned(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _show(pinned: true),
          child: text,
        ),
      ),
    );
  }
}
