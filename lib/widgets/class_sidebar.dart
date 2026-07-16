import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../wall/drag_session.dart';
import '../wall/preplan_logic.dart';
import '../wall/preplan_model.dart';
import '../wall/timetable_data_model.dart';
import '../wall/wall_filter.dart';
import 'attribute_picker.dart';
import 'color_picker.dart';
import 'faktor_edit_dialog.dart';
import 'teacher_picker.dart';

const _sidebarWidth = 300.0;

/// Right-side panel for one selected Klasse (Pre-Plan / Vorplanung).
///
/// Opens when the user left-clicks / taps a Klasse column header. When the
/// Lehrer sidebar is also open this one sits to its *left*. Read-only in this
/// slice: it shows the class properties and the pre-planning table (planned
/// vs. real counts). Editing, drag-to-wall, and combine/pair gestures land in
/// later slices.
///
/// All table reactivity flows through [PreplanModel.revision]; the property
/// header reacts to [TimetableDataModel.klasseFor].
class ClassSidebar extends StatefulWidget {
  const ClassSidebar({
    required this.model,
    required this.preplan,
    required this.klasseId,
    required this.onClose,
    required this.dragSession,
    this.filter,
    super.key,
  });

  final TimetableDataModel model;
  final PreplanModel preplan;
  final String klasseId;

  /// The wall's search/filter state. When supplied, each blueprint row's menu
  /// offers "In Lehrer-Filter" to add its teacher(s) to the wall teacher
  /// filter (mirrors the wall plättchen menu). Null when the sidebar is docked
  /// somewhere without a live wall filter (e.g. the matrix detail view).
  final ValueNotifier<FilterState>? filter;

  /// The wall's active drag session. A single-blueprint row publishes a
  /// [DragSession.preplanBlueprint] here so dropping it on the wall creates a
  /// stunde (teacher + fach + raum) via the existing sidebar-phantom path.
  final ValueNotifier<DragSession?> dragSession;

  /// Invoked by the X button — the wall clears the selection (and the column
  /// border) and unmounts this panel.
  final VoidCallback onClose;

  @override
  State<ClassSidebar> createState() => _ClassSidebarState();
}

class _ClassSidebarState extends State<ClassSidebar> {
  /// When on, the "Ist" column shows weighted hours (attribute factors × class
  /// faktor); off shows the raw plättchen count.
  bool _weighted = false;

  /// When off (default), the table shows only rows where Geplant ≠ Ist —
  /// under-placed (planned > real, still to place) *and* over-placed
  /// (real > planned) — the planner's to-do list. On shows every row
  /// (fully-placed + virtual entries too).
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Container(
      width: _sidebarWidth,
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: scheme.outlineVariant)),
        color: scheme.surface,
      ),
      child: ValueListenableBuilder<Klasse?>(
        valueListenable: widget.model.klasseFor(widget.klasseId),
        builder: (context, klasse, _) {
          if (klasse == null) {
            // Klasse was deleted while selected — close the panel.
            WidgetsBinding.instance
                .addPostFrameCallback((_) => widget.onClose());
            return const SizedBox.shrink();
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(theme, scheme, klasse),
              _buildProperties(theme, scheme, klasse),
              const Divider(height: 1),
              _buildPrePlanningHeader(theme, scheme),
              Expanded(child: _buildTable(theme, scheme, klasse)),
              _buildAddRow(theme, scheme),
            ],
          );
        },
      ),
    );
  }

  // ── Header (title + close) ──────────────────────────────────────────────────

  Widget _buildHeader(ThemeData theme, ColorScheme scheme, Klasse klasse) {
    final color = Color(klasse.color);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      color: color.withValues(alpha: 0.18),
      child: Row(
        children: [
          Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              klasse.name,
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 18),
            tooltip: 'Schließen',
            visualDensity: VisualDensity.compact,
            onPressed: widget.onClose,
          ),
        ],
      ),
    );
  }

  // ── Properties (editable) ───────────────────────────────────────────────────

  Widget _buildProperties(ThemeData theme, ColorScheme scheme, Klasse klasse) {
    final raum = klasse.klassenRaumId == null
        ? null
        : widget.model.raumById(klasse.klassenRaumId!);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _propRow(theme, scheme, 'Name', Text(klasse.name, style: theme.textTheme.bodySmall),
              () => _editName(klasse)),
          _propRow(theme, scheme, 'Farbe',
              Row(children: [
                Container(
                  width: 16, height: 16,
                  decoration: BoxDecoration(
                    color: Color(klasse.color), shape: BoxShape.circle,
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                ),
              ]),
              () => _editColor(klasse)),
          _propRow(theme, scheme, 'Klassenraum',
              Text(raum?.name ?? '— (kein Raum)', style: theme.textTheme.bodySmall),
              () => _editRaum(klasse)),
          _propRow(theme, scheme, 'Gewicht',
              Text(klasse.lehrerStundenFaktor.toStringAsFixed(2),
                  style: theme.textTheme.bodySmall),
              () => _editFaktor(klasse)),
        ],
      ),
    );
  }

  /// One label + value + edit affordance; the whole row is tappable.
  Widget _propRow(ThemeData theme, ColorScheme scheme, String label,
      Widget value, VoidCallback onEdit) {
    return InkWell(
      onTap: onEdit,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            SizedBox(
              width: 88,
              child: Text(label,
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: scheme.onSurfaceVariant)),
            ),
            Expanded(child: value),
            Icon(Icons.edit_outlined, size: 14, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }

  // ── Property editors (reuse model writes + the shared color picker) ──────────

  Future<void> _editName(Klasse klasse) async {
    final ctrl = TextEditingController(text: klasse.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Klasse umbenennen'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Name'),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Abbrechen')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('OK')),
        ],
      ),
    );
    ctrl.dispose();
    if (name != null && name.isNotEmpty) {
      await widget.model.renameKlasse(klasse, name);
    }
  }

  Future<void> _editColor(Klasse klasse) async {
    final color = await showColorPickerDialog(context, initial: klasse.color);
    if (color != null) await widget.model.setKlasseColor(klasse, color);
  }

  Future<void> _editRaum(Klasse klasse) async {
    final raeume = [...widget.model.raumListListenable.value]
      ..sort((a, b) => a.name.compareTo(b.name));
    // Returns a raumId, '' for "kein Raum", or null on cancel.
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Klassenraum'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, ''),
            child: const Text('— kein Raum'),
          ),
          for (final r in raeume)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, r.id),
              child: Text(r.name),
            ),
        ],
      ),
    );
    if (picked == null) return;
    await widget.model.setKlassenRaum(klasse, picked.isEmpty ? null : picked);
  }

  Future<void> _editFaktor(Klasse klasse) async {
    final result = await showKlasseFaktorDialog(context,
        initial: klasse.lehrerStundenFaktor);
    if (result != null && result > 0) {
      await widget.model.setKlasseFaktor(klasse, result);
    }
  }

  // ── Pre-planning table ──────────────────────────────────────────────────────

  Widget _buildPrePlanningHeader(ThemeData theme, ColorScheme scheme) {
    final labelStyle =
        theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant);
    Widget compactToggle(String label, bool value, ValueChanged<bool> onChanged) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: labelStyle),
          Transform.scale(
            scale: 0.78,
            child: Switch(value: value, onChanged: onChanged),
          ),
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Vorplanung',
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w600)),
          Row(
            children: [
              compactToggle('Alle', _showAll,
                  (v) => setState(() => _showAll = v)),
              const Spacer(),
              compactToggle('Gewichte', _weighted,
                  (v) => setState(() => _weighted = v)),
            ],
          ),
        ],
      ),
    );
  }

  /// Trailing "+ Lehrkraft" row. Tapping it opens the existing teacher picker
  /// (teacher → fach) and adds a single-teacher blueprint for the result.
  Widget _buildAddRow(ThemeData theme, ColorScheme scheme) {
    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
      child: InkWell(
        onTap: _addBlueprint,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: scheme.outlineVariant)),
          ),
          child: Row(
            children: [
              Icon(Icons.add, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Lehrkraft hinzufügen',
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(color: scheme.primary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _addBlueprint() async {
    // day/slot 0 = no real cell (slots are 1-based), so the picker shows no
    // spurious conflict tint for this blueprint-only context.
    final result = await showTeacherPicker(
      context: context,
      model: widget.model,
      day: 0,
      slot: 0,
    );
    if (result == null) return;
    await widget.preplan.addSingleBlueprint(
      klasseId: widget.klasseId,
      teacherId: result.lehrerId,
      fachId: result.fachId,
    );
  }

  Widget _buildTable(ThemeData theme, ColorScheme scheme, Klasse klasse) {
    return ValueListenableBuilder<int>(
      valueListenable: widget.preplan.revision,
      builder: (context, _, _) {
        final allRows = widget.preplan.rowsForKlasse(widget.klasseId);
        // "Alle" off → only rows where Geplant ≠ Ist (under- or over-placed).
        final rows = _showAll
            ? allRows
            : allRows.where((r) => r.planned != r.real.raw).toList();
        if (rows.isEmpty) {
          final hint = allRows.isEmpty
              ? 'Noch keine Vorplanung.\nLehrkräfte erscheinen hier, '
                  'sobald sie geplant oder im Plan platziert sind.'
              : 'Alles geplante ist platziert.\n„Alle" zeigt die ganze Liste.';
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                hint,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          );
        }
        return ListView.separated(
          itemCount: rows.length + 1,
          separatorBuilder: (_, _) =>
              Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.4)),
          itemBuilder: (context, i) {
            if (i == 0) return _tableColumnHeader(theme, scheme);
            final row = rows[i - 1];
            return _combinePairTarget(
                theme, scheme, row, _buildRow(theme, scheme, row));
          },
        );
      },
    );
  }

  Widget _tableColumnHeader(ThemeData theme, ColorScheme scheme) {
    final style = theme.textTheme.labelSmall
        ?.copyWith(fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant);
    return Container(
      color: scheme.surfaceContainerHighest,
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      child: Row(
        children: [
          Expanded(child: Text('Plättchen', style: style)),
          SizedBox(width: 92, child: Center(child: Text('Geplant', style: style))),
          SizedBox(width: 40, child: Center(child: Text('Ist', style: style))),
          const SizedBox(width: 32),
        ],
      ),
    );
  }

  Widget _buildRow(ThemeData theme, ColorScheme scheme, PreplanRow row) {
    final realValue = _weighted
        ? row.real.weighted.toStringAsFixed(2)
        : row.real.raw.toString();
    final delta = row.real.raw - row.planned;
    final tint = delta == 0
        ? null
        : (delta.abs() == 1 ? Colors.orange.shade800 : Colors.red.shade800);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              // Right-click (mouse) + long-press (touch) + short touch-tap all
              // open the row menu — mirrors the wall Plättchen. A mouse click
              // is left alone (it would compete with click-to-drag).
              onSecondaryTapDown: row.isVirtual
                  ? null
                  : (d) => _showRowMenu(row, d.globalPosition),
              onLongPressStart: row.isVirtual
                  ? null
                  : (d) => _showRowMenu(row, d.globalPosition),
              onTapUp: row.isVirtual
                  ? null
                  : (d) {
                      if (d.kind == PointerDeviceKind.touch) {
                        _showRowMenu(row, d.globalPosition);
                      }
                    },
              child: _draggablePreview(theme, scheme, row),
            ),
          ),
          SizedBox(width: 92, child: _PlannedStepper(row: row, preplan: widget.preplan)),
          SizedBox(
            width: 40,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  realValue,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w600, color: tint),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 32,
            child: row.isVirtual
                ? null
                : Builder(
                    builder: (btnContext) => IconButton(
                      icon: const Icon(Icons.more_vert, size: 18),
                      tooltip: 'Aktionen',
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      onPressed: () {
                        final box =
                            btnContext.findRenderObject() as RenderBox?;
                        final pos = box != null
                            ? box.localToGlobal(box.size.center(Offset.zero))
                            : Offset.zero;
                        _showRowMenu(row, pos);
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, PreplanRow row) async {
    final desc = _rowDescription(row);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Aus Vorplanung löschen?'),
        content: Text(
          '„$desc" aus der Vorplanung entfernen?\n\n'
          'Bereits im Plan platzierte Plättchen bleiben unverändert.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Löschen'),
          ),
        ],
      ),
    );
    if (ok == true && row.blueprint != null) {
      await widget.preplan.deleteBlueprint(row.blueprint!);
    }
  }

  /// Human description of a row for the delete confirm dialog.
  String _rowDescription(PreplanRow row) {
    return row.members.map((m) {
      final t = widget.model.lehrerById(m.teacherId)?.shortName ?? '?';
      final f = m.fachId == null ? null : widget.model.fachById(m.fachId!)?.shortName;
      final k = widget.model.klasseFor(m.klasseId).value?.name;
      final parts = [t, ?f, if (row.kind == BlueprintKind.paired && k != null) k];
      return parts.join(' ');
    }).join(' + ');
  }

  // ── Combine / pair drop target (drag one row's plättchen onto another) ───────

  /// Wraps a table row in a [DragTarget] so dragging another row's blueprint
  /// plättchen onto it builds a combined (same class) or paired (distinct
  /// classes) blueprint. The two ops are mutually exclusive for a given
  /// (source, target) by class relationship, so the hovered row shows a single
  /// affordance banner. Only real blueprints participate — a virtual row (or a
  /// drag from one) is rejected (plan it first via the stepper).
  Widget _combinePairTarget(
      ThemeData theme, ColorScheme scheme, PreplanRow row, Widget child) {
    return DragTarget<Stunde>(
      onWillAcceptWithDetails: (d) => _dropOpFor(d.data, row) != null,
      onAcceptWithDetails: (d) => _performCombinePair(d.data, row),
      builder: (context, candidate, rejected) {
        final op = candidate.isNotEmpty && candidate.first != null
            ? _dropOpFor(candidate.first!, row)
            : null;
        return Stack(
          children: [
            child,
            if (op != null)
              Positioned.fill(
                child: IgnorePointer(child: _DropAffordanceBanner(op: op)),
              ),
          ],
        );
      },
    );
  }

  /// Which build-op a drag of [data] (a blueprint phantom) onto [target]
  /// would perform, or null if neither is valid.
  _PreplanDropOp? _dropOpFor(Stunde data, PreplanRow target) {
    final id = data.id;
    if (id == null) return null;
    final src = widget.preplan.blueprintById(id);
    final tgt = target.blueprint;
    if (src == null || tgt == null || src.id == tgt.id) return null;
    if (canCombine(src, tgt)) return _PreplanDropOp.combine;
    if (canPair(src, tgt)) return _PreplanDropOp.pair;
    return null;
  }

  Future<void> _performCombinePair(Stunde data, PreplanRow target) async {
    final src = widget.preplan.blueprintById(data.id ?? '');
    final tgt = target.blueprint;
    if (src == null || tgt == null) return;
    if (canCombine(src, tgt)) {
      await widget.preplan.combineBlueprints(src, tgt);
    } else if (canPair(src, tgt)) {
      await widget.preplan.pairBlueprints(src, tgt);
    }
  }

  // ── Per-row context menu (right-click / long-press) ─────────────────────────

  Future<void> _showRowMenu(PreplanRow row, Offset globalPos) async {
    final bp = row.blueprint;
    if (bp == null) return; // virtual rows: plan via the stepper first
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final isCombined = bp.kind == BlueprintKind.combined;
    final isPaired = bp.kind == BlueprintKind.paired;

    PopupMenuItem<String> item(String value, IconData icon, String label) =>
        PopupMenuItem<String>(
          value: value,
          child: ListTile(
            leading: Icon(icon),
            title: Text(label),
            dense: true,
            contentPadding: EdgeInsets.zero,
          ),
        );

    final result = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        globalPos.dx,
        globalPos.dy,
        overlay.size.width - globalPos.dx,
        overlay.size.height - globalPos.dy,
      ),
      items: [
        if (!isPaired) item('combine', Icons.group_add, 'Kombinieren…'),
        if (!isCombined)
          item('pair', Icons.link, 'Gekoppelten Partner…'),
        if (isCombined || isPaired)
          item('dissolve', Icons.call_split, 'Auflösen'),
        // Per-member edits, available on every kind. For a combined/paired
        // blueprint each acts on a single member (chosen first via
        // [_pickMemberIndex]), so e.g. each combined teacher can get its own
        // Fach / Raum / Attribute.
        item('teacher', Icons.person_outline, 'Lehrkraft ändern…'),
        item('fach', Icons.menu_book_outlined, 'Fach ändern…'),
        item('raum', Icons.meeting_room_outlined, 'Raum ändern…'),
        item('attribute', Icons.label_outline, 'Attribute…'),
        if (widget.filter != null) ...[
          const PopupMenuDivider(),
          item('teacherFilter', Icons.filter_alt_outlined,
              'In Lehrer-Filter'),
        ],
        const PopupMenuDivider(),
        item('delete', Icons.delete_outline, 'Aus Vorplanung löschen'),
        if (kDebugMode) item('debug', Icons.bug_report_outlined, 'Rohdaten…'),
      ],
    );
    if (!mounted || result == null) return;
    switch (result) {
      case 'combine':
        await _combineWithPicker(bp);
      case 'pair':
        await _pairWithPicker(bp);
      case 'dissolve':
        await widget.preplan.dissolveBlueprint(bp);
      case 'teacher':
        {
          final i = await _pickMemberIndex(bp, 'Welche Lehrkraft ändern?');
          if (i == null || !mounted) return;
          await _changeTeacher(bp, i);
        }
      case 'fach':
        {
          final i = await _pickMemberIndex(bp, 'Fach welcher Lehrkraft?');
          if (i == null || !mounted) return;
          await _changeFach(bp, i);
        }
      case 'raum':
        {
          final i = await _pickMemberIndex(bp, 'Raum welcher Lehrkraft?');
          if (i == null || !mounted) return;
          await _changeRaum(bp, i);
        }
      case 'attribute':
        {
          final i = await _pickMemberIndex(bp, 'Attribute welcher Lehrkraft?');
          if (i == null || !mounted) return;
          await _changeAttributes(bp, i);
        }
      case 'teacherFilter':
        _addToTeacherFilter(bp);
      case 'delete':
        await _confirmDelete(context, row);
      case 'debug':
        _showDebugRaw(bp);
    }
  }

  /// Add every teacher referenced by [bp] to the wall's Lehrer-Filter
  /// (mirrors the wall plättchen menu's "In Lehrer-Filter"). For combined /
  /// paired blueprints this adds all member teachers at once.
  void _addToTeacherFilter(PreplanBlueprint bp) {
    final filter = widget.filter;
    if (filter == null) return;
    var state = filter.value;
    for (final teacherId in bp.members.map((m) => m.teacherId).toSet()) {
      state = state.withTeacher(teacherId, include: true);
    }
    filter.value = state;
  }

  Future<void> _combineWithPicker(PreplanBlueprint bp) async {
    final candidates = widget.preplan.allBlueprints
        .where((b) => b.id != bp.id && canCombine(bp, b))
        .toList();
    // Pick an existing partner blueprint, or "+ neu" → a fresh teacher+fach.
    final picked = await _pickBlueprint(
        candidates, 'Kombinieren mit…', '+ Neue Lehrkraft…');
    if (picked == null) return;
    if (picked.isNew) {
      if (!mounted) return;
      final res = await showTeacherPicker(
          context: context, model: widget.model, day: 0, slot: 0);
      if (res == null) return;
      final ok = await widget.preplan.combineWithNewMember(bp,
          teacherId: res.lehrerId, fachId: res.fachId);
      if (!ok) _snack('Lehrkraft ist bereits in dieser Kombination.');
    } else {
      await widget.preplan.combineBlueprints(bp, picked.blueprint!);
    }
  }

  /// Staged "Gekoppelten Partner…" flow: **class → blueprint (or new entry) →
  /// count**. Couples N occurrences at once (see [PreplanModel.coupleBlueprints]
  /// / [PreplanModel.coupleWithNewMember]). Fach + room are carried from the
  /// picked blueprint or chosen for a new entry.
  Future<void> _pairWithPicker(PreplanBlueprint bp) async {
    // Stage 1 — partner class (existing classes only; those not already in the
    // pairing).
    final used = bp.members.map((m) => m.klasseId).toSet();
    final klasse = await _pickKlasse(exclude: used);
    if (klasse == null || !mounted) return;

    // Stage 2 — an existing pairable blueprint in that class, or a new entry.
    final picked = await _pickPartnerBlueprint(bp, klasse);
    if (picked == null || !mounted) return;

    if (picked.isNew) {
      // Stage 2b — define the new entry: teacher (+ fach), then optional room.
      final res = await showTeacherPicker(
          context: context, model: widget.model, day: 0, slot: 0);
      if (res == null || !mounted) return;
      if (bp.members.any((m) => m.teacherId == res.lehrerId)) {
        _snack('Die gekoppelte Klasse muss eine andere Lehrkraft haben.');
        return;
      }
      final raumId = await _pickRaumId();
      if (!mounted) return;
      // Stage 3 — how many to couple (≤ what the base still has).
      final count = await _pickCount('Wie viele Stunden koppeln?', max: bp.count);
      if (count == null || count <= 0) return;
      final ok = await widget.preplan.coupleWithNewMember(
        bp,
        teacherId: res.lehrerId,
        klasseId: klasse.id!,
        fachId: res.fachId,
        raumId: (raumId == null || raumId.isEmpty) ? null : raumId,
        count: count,
      );
      if (!ok) _snack('Kopplung nicht möglich.');
    } else {
      final partner = picked.blueprint!;
      final maxN = bp.count < partner.count ? bp.count : partner.count;
      // Stage 3 — how many to couple (≤ what both sides still have).
      final count = await _pickCount('Wie viele Stunden koppeln?', max: maxN);
      if (count == null || count <= 0) return;
      final ok =
          await widget.preplan.coupleBlueprints(bp, partner, count: count);
      if (!ok) _snack('Kopplung nicht möglich.');
    }
  }

  /// Stage 2 of the coupling flow: pick an existing pairable blueprint in
  /// [klasse], or the "+ Neuer Eintrag" sentinel. Candidates are every
  /// blueprint that has a member in [klasse] and is [canPair]-compatible with
  /// [bp] (distinct classes + teachers).
  Future<_PickResult?> _pickPartnerBlueprint(
      PreplanBlueprint bp, Klasse klasse) {
    final candidates = widget.preplan.allBlueprints
        .where((b) =>
            b.id != bp.id &&
            b.members.any((m) => m.klasseId == klasse.id) &&
            canPair(bp, b))
        .toList();
    return _pickBlueprint(
        candidates, 'Koppeln mit — ${klasse.name}', '+ Neuer Eintrag…');
  }

  /// SimpleDialog to pick an (optional) room for a new coupled entry. Returns a
  /// raumId, `''` for "inherit the class room", or null when dismissed (treated
  /// as inherit by the caller).
  Future<String?> _pickRaumId() {
    final raeume = [...widget.model.raumListListenable.value]
      ..sort((a, b) => a.name.compareTo(b.name));
    return showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Raum (optional)'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, ''),
            child: const Text('— Klassenraum (erben)'),
          ),
          for (final r in raeume)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, r.id),
              child: Text(r.name),
            ),
        ],
      ),
    );
  }

  /// Stage 3 of the coupling flow: a `− n +` stepper for how many occurrences
  /// to couple, clamped to `[1, max]`. Skips the dialog (returns 1) when
  /// [max] ≤ 1, since there's nothing to choose.
  Future<int?> _pickCount(String title, {required int max}) {
    if (max <= 1) return Future.value(1);
    return showDialog<int>(
      context: context,
      builder: (ctx) => _CountPickerDialog(title: title, max: max),
    );
  }

  /// SimpleDialog to pick a Klasse (excluding [exclude]) for a new pairing.
  Future<Klasse?> _pickKlasse({required Set<String> exclude}) {
    final klassen = [
      for (final id in widget.model.klasseOrder.value)
        if (!exclude.contains(id)) widget.model.klasseFor(id).value,
    ].whereType<Klasse>().toList();
    return showDialog<Klasse>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Partner-Klasse'),
        children: [
          for (final k in klassen)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, k),
              child: Text(k.name),
            ),
        ],
      ),
    );
  }

  /// SimpleDialog listing candidate blueprints by description plus a trailing
  /// "+ new" option ([newLabel]). Returns a [_PickResult] (existing blueprint
  /// or the "new" sentinel), or null on cancel.
  Future<_PickResult?> _pickBlueprint(
      List<PreplanBlueprint> candidates, String title, String newLabel) {
    return showDialog<_PickResult>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(title),
        children: [
          for (final b in candidates)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, _PickResult(blueprint: b)),
              child: Text(_blueprintDescription(b)),
            ),
          const Divider(),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, const _PickResult(isNew: true)),
            child: Text(newLabel),
          ),
        ],
      ),
    );
  }

  String _blueprintDescription(PreplanBlueprint b) => b.members.map((m) {
        final t = widget.model.lehrerById(m.teacherId)?.shortName ?? '?';
        final f =
            m.fachId == null ? null : widget.model.fachById(m.fachId!)?.shortName;
        final k = b.kind == BlueprintKind.paired
            ? widget.model.klasseFor(m.klasseId).value?.name
            : null;
        return [t, ?f, if (k != null) '($k)'].join(' ');
      }).join(' + ');

  /// For a multi-member (combined/paired) blueprint, ask which member a
  /// per-member edit targets. Single-member blueprints resolve to 0 without a
  /// prompt. Returns null on cancel.
  Future<int?> _pickMemberIndex(PreplanBlueprint bp, String title) async {
    if (bp.members.length <= 1) return 0;
    return showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(title),
        children: [
          for (var i = 0; i < bp.members.length; i++)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, i),
              child: Text(_memberLabel(bp, bp.members[i])),
            ),
        ],
      ),
    );
  }

  /// Teacher (+ fach, + room, + class for paired) label for one blueprint
  /// member — used in the member-pick dialog.
  String _memberLabel(PreplanBlueprint bp, BlueprintMember m) {
    final t = widget.model.lehrerById(m.teacherId)?.shortName ?? '?';
    final f = m.fachId == null ? null : widget.model.fachById(m.fachId!)?.shortName;
    final r = m.raumId == null ? null : widget.model.raumById(m.raumId!)?.name;
    final k = bp.kind == BlueprintKind.paired
        ? widget.model.klasseFor(m.klasseId).value?.name
        : null;
    return [t, ?f, if (r != null) 'R $r', if (k != null) '($k)'].join(' ');
  }

  Future<void> _changeTeacher(PreplanBlueprint bp, [int index = 0]) async {
    final res = await showTeacherPicker(
        context: context, model: widget.model, day: 0, slot: 0);
    if (res == null) return;
    // A combined slot / a coupling must keep distinct teachers (else a
    // double-booking); reject a duplicate against the other members up front.
    final dup = bp.members.asMap().entries.any(
        (e) => e.key != index && e.value.teacherId == res.lehrerId);
    if (dup) {
      _snack('Diese Lehrkraft ist in dieser Kombination bereits vergeben.');
      return;
    }
    await widget.preplan
        .changeBlueprintTeacherFach(bp, index, res.lehrerId, res.fachId);
  }

  Future<void> _changeFach(PreplanBlueprint bp, [int index = 0]) async {
    final teacherId = bp.members[index].teacherId;
    final lehrer = widget.model.lehrerById(teacherId);
    final faecher = lehrer == null
        ? <Fach>[]
        : (lehrer.fachIds
            .map(widget.model.fachById)
            .whereType<Fach>()
            .toList()
          ..sort((a, b) => a.shortName.compareTo(b.shortName)));
    // Returns a fachId, '' for "kein Fach", or null on cancel.
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Fach ändern'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, ''),
            child: const Text('— kein Fach'),
          ),
          for (final f in faecher)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, f.id),
              child: Text(f.shortName),
            ),
        ],
      ),
    );
    if (picked == null) return;
    await widget.preplan
        .changeBlueprintFach(bp, index, picked.isEmpty ? null : picked);
  }

  Future<void> _changeRaum(PreplanBlueprint bp, [int index = 0]) async {
    final raeume = [...widget.model.raumListListenable.value]
      ..sort((a, b) => a.name.compareTo(b.name));
    // Returns a raumId, '' for "inherit", or null on cancel.
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Raum ändern'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, ''),
            child: const Text('— Klassenraum (erben)'),
          ),
          for (final r in raeume)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, r.id),
              child: Text(r.name),
            ),
        ],
      ),
    );
    if (picked == null) return;
    await widget.preplan
        .changeBlueprintRaum(bp, index, picked.isEmpty ? null : picked);
  }

  Future<void> _changeAttributes(PreplanBlueprint bp, [int index = 0]) async {
    final picked = await showAttributePicker(
      context: context,
      model: widget.model,
      initialIds: bp.members[index].attributeIds,
    );
    if (picked == null) return;
    await widget.preplan.changeBlueprintAttributes(bp, index, picked);
  }

  void _showDebugRaw(PreplanBlueprint bp) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rohdaten (debug)'),
        content: SingleChildScrollView(
          child: SelectableText(bp.toJson()),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
        ],
      ),
    );
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// Wraps the preview in a drag handle so the row can be dragged to the wall:
  /// single → one stunde (d1), combined → multi-teacher slot (d2), paired →
  /// cross-class coupling (d3). For paired, each member carries its own
  /// `klasseId`; for single/combined `klasseId` is null (members land in the
  /// drop target's klasse).
  Widget _draggablePreview(ThemeData theme, ColorScheme scheme, PreplanRow row) {
    final preview = _plaettchenPreview(theme, scheme, row);
    if (row.members.isEmpty) return preview;
    final isPaired = row.kind == BlueprintKind.paired;
    // Real blueprint members carry raum; virtual rows (MemberKey only) don't.
    final List<SidebarCreateMember> members = row.blueprint != null
        ? [
            for (final m in row.blueprint!.members)
              (
                teacherId: m.teacherId,
                fachId: m.fachId,
                raumId: m.raumId,
                klasseId: isPaired ? m.klasseId : null,
                attributeIds: m.attributeIds,
              ),
          ]
        : [
            for (final m in row.members)
              (
                teacherId: m.teacherId,
                fachId: m.fachId,
                raumId: null,
                klasseId: isPaired ? m.klasseId : null,
                attributeIds: const <String>[],
              ),
          ];
    final lehrer = widget.model.lehrerById(members.first.teacherId);
    return _BlueprintDragHandle(
      dragSession: widget.dragSession,
      members: members,
      paired: isPaired,
      dragDataId: row.blueprint?.id ??
          'preplan-virtual:${row.members.map((m) => m.toString()).join('+')}',
      color: lehrer == null ? scheme.primary : Color(lehrer.color),
      label: members.length > 1
          ? '${lehrer?.shortName ?? '?'}+${members.length - 1}'
          : (lehrer?.shortName ?? '?'),
      child: preview,
    );
  }

  /// Read-only preview of a blueprint row. Single = one chip; combined =
  /// chips in a row; paired = chips stacked vertically (one per member),
  /// each labelled with its class so cross-class partners are legible.
  Widget _plaettchenPreview(ThemeData theme, ColorScheme scheme, PreplanRow row) {
    final isPaired = row.kind == BlueprintKind.paired;
    // `MemberKey` deliberately carries no raumId (rooms are ignored in signature
    // matching), so pull the per-member room from the blueprint by index —
    // `row.members[i]` is built in the same order as `blueprint.members[i]`.
    // Virtual rows have no blueprint → no room to show.
    final bpMembers = row.blueprint?.members;
    final chips = [
      for (var i = 0; i < row.members.length; i++)
        _memberChip(theme, scheme, row.members[i], isPaired,
            raumId: (bpMembers != null && i < bpMembers.length)
                ? bpMembers[i].raumId
                : null),
    ];
    return Row(
      children: [
        if (isPaired)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Icon(Icons.link, size: 14, color: scheme.onSurfaceVariant),
          ),
        Expanded(
          child: isPaired
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final c in chips)
                      Padding(
                          padding: const EdgeInsets.symmetric(vertical: 1),
                          child: c),
                  ],
                )
              : Wrap(spacing: 4, runSpacing: 2, children: chips),
        ),
      ],
    );
  }

  Widget _memberChip(
      ThemeData theme, ColorScheme scheme, MemberKey m, bool showKlasse,
      {String? raumId}) {
    final lehrer = widget.model.lehrerById(m.teacherId);
    final fach = m.fachId == null ? null : widget.model.fachById(m.fachId!);
    final raum = raumId == null ? null : widget.model.raumById(raumId);
    final color = lehrer == null ? scheme.primary : Color(lehrer.color);
    final label = StringBuffer(lehrer?.shortName ?? '?');
    if (fach != null) label.write(' · ${fach.shortName}');
    if (raum != null) label.write(' · R ${raum.name}');
    if (showKlasse && m.klasseId != widget.klasseId) {
      final k = widget.model.klasseFor(m.klasseId).value;
      if (k != null) label.write('  (${k.name})');
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label.toString(),
        style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// Compact `− value +` stepper for the planned count of one [PreplanRow].
/// Incrementing a virtual row materialises it into a blueprint; decrementing
/// a real row to 0 deletes the blueprint. Both route through
/// [PreplanModel.setRowPlanned].
class _PlannedStepper extends StatelessWidget {
  const _PlannedStepper({required this.row, required this.preplan});

  final PreplanRow row;
  final PreplanModel preplan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final value = row.isVirtual ? 0 : row.planned;

    // shrinkWrap removes Material's 40–48px minimum tap target so the two
    // buttons + value fit the 92px "Geplant" column without overflowing.
    Widget btn(IconData icon, String tip, VoidCallback? onTap) => IconButton(
          icon: Icon(icon, size: 18),
          tooltip: tip,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            minimumSize: const Size(30, 30),
          ),
          onPressed: onTap,
        );

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        btn(Icons.remove, 'Weniger',
            value > 0 ? () => preplan.setRowPlanned(row, value - 1) : null),
        SizedBox(
          width: 20,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: value == 0 ? scheme.onSurfaceVariant : null,
            ),
          ),
        ),
        btn(Icons.add, 'Mehr', () => preplan.setRowPlanned(row, value + 1)),
      ],
    );
  }
}

/// Result of the combine/pair partner picker: either an existing [blueprint]
/// or the "+ new" sentinel ([isNew]).
class _PickResult {
  const _PickResult({this.blueprint, this.isNew = false});
  final PreplanBlueprint? blueprint;
  final bool isNew;
}

/// `−  n  +` stepper for the staged coupling flow's "how many to couple" step.
/// Value is clamped to `[1, max]`; returns the chosen count or null on cancel.
class _CountPickerDialog extends StatefulWidget {
  const _CountPickerDialog({required this.title, required this.max});

  final String title;
  final int max;

  @override
  State<_CountPickerDialog> createState() => _CountPickerDialogState();
}

class _CountPickerDialogState extends State<_CountPickerDialog> {
  int _value = 1;

  void _set(int v) => setState(() => _value = v.clamp(1, widget.max));

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.remove),
            onPressed: _value > 1 ? () => _set(_value - 1) : null,
          ),
          SizedBox(
            width: 48,
            child: Text('$_value',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall),
          ),
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: _value < widget.max ? () => _set(_value + 1) : null,
          ),
          const SizedBox(width: 8),
          Text('/ ${widget.max}',
              style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Abbrechen')),
        FilledButton(
            onPressed: () => Navigator.pop(context, _value),
            child: const Text('Koppeln')),
      ],
    );
  }
}

/// The two in-sidebar build gestures. Mutually exclusive for a given
/// (source, target): [combine] needs one shared class, [pair] needs distinct
/// classes, so at most one applies.
enum _PreplanDropOp { combine, pair }

/// Translucent banner shown over a table row while a combinable / pairable
/// blueprint plättchen hovers it, naming the op that a drop would perform.
class _DropAffordanceBanner extends StatelessWidget {
  const _DropAffordanceBanner({required this.op});

  final _PreplanDropOp op;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final combine = op == _PreplanDropOp.combine;
    final color = combine ? scheme.primary : Colors.teal.shade700;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Center(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(combine ? Icons.group_add : Icons.link,
                size: 16, color: Colors.white),
            const SizedBox(width: 6),
            Text(
              combine ? 'Kombinieren' : 'Koppeln',
              style: const TextStyle(
                  color: Colors.white, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

/// Makes a single-blueprint preview draggable onto the wall. Publishes a
/// [DragSession.preplanBlueprint] using the same deferred-publish pattern as
/// the Lehrer sidebar: the session is built locally at drag-start and only
/// pushed to the wall's notifier on the first move (so a tap that briefly
/// becomes a drag doesn't flash drop zones), and cleared on drag-end / unmount.
class _BlueprintDragHandle extends StatefulWidget {
  const _BlueprintDragHandle({
    required this.dragSession,
    required this.members,
    required this.paired,
    required this.dragDataId,
    required this.color,
    required this.label,
    required this.child,
  });

  final ValueNotifier<DragSession?> dragSession;
  final List<SidebarCreateMember> members;
  final bool paired;
  final String dragDataId;
  final Color color;
  final String label;
  final Widget child;

  @override
  State<_BlueprintDragHandle> createState() => _BlueprintDragHandleState();
}

class _BlueprintDragHandleState extends State<_BlueprintDragHandle> {
  DragSession? _pending;
  bool _published = false;

  Stunde get _phantom => Stunde(
        id: widget.dragDataId,
        klasseId: '',
        day: 0,
        slot: 0,
        teacherId: widget.members.first.teacherId,
        fachId: widget.members.first.fachId,
        raumId: widget.members.first.raumId,
      );

  @override
  void dispose() {
    if (_published && identical(widget.dragSession.value, _pending)) {
      widget.dragSession.value = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fg = ThemeData.estimateBrightnessForColor(widget.color) == Brightness.dark
        ? Colors.white
        : Colors.black87;
    final feedback = Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 72,
        height: 40,
        decoration: BoxDecoration(
          color: widget.color,
          borderRadius: BorderRadius.circular(8),
        ),
        alignment: Alignment.center,
        child: Text(widget.label,
            style: TextStyle(color: fg, fontWeight: FontWeight.w700)),
      ),
    );

    return Draggable<Stunde>(
      data: _phantom,
      feedback: feedback,
      childWhenDragging: Opacity(opacity: 0.4, child: widget.child),
      onDragStarted: () {
        _pending = DragSession.preplanBlueprint(
          members: widget.members,
          dragDataId: widget.dragDataId,
          paired: widget.paired,
        );
        _published = false;
      },
      onDragUpdate: (_) {
        if (_published || _pending == null) return;
        widget.dragSession.value = _pending;
        _published = true;
      },
      onDragEnd: (_) {
        if (_published && identical(widget.dragSession.value, _pending)) {
          widget.dragSession.value = null;
        }
        _pending = null;
        _published = false;
      },
      child: widget.child,
    );
  }
}
