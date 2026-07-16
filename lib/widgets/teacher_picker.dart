import 'dart:async';

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../wall/remote_change.dart';
import '../wall/timetable_data_model.dart';
import 'lehrer_diff.dart';

class TeacherPickerResult {
  const TeacherPickerResult({required this.lehrerId, this.fachId});
  final String lehrerId;
  final String? fachId;
}

/// Empty-cell assignment picker for Klasse-mode. The first dialog has two
/// tabs:
///   * **Lehrer** — pick a teacher first, then a Fach (only that teacher's
///     Fächer); this is the original flow.
///   * **Fach** — pick a Fach first, then a teacher (only teachers carrying
///     that Fach), with the same live conflict tint.
///
/// Both teacher lists show each teacher's weekly-hour balance (Δ) exactly
/// like the Lehrer sidebar. Returns `null` on dismissal.
Future<TeacherPickerResult?> showTeacherPicker({
  required BuildContext context,
  required TimetableDataModel model,
  required int day,
  required int slot,
}) {
  return showDialog<TeacherPickerResult>(
    context: context,
    builder: (ctx) => _TeacherPickerDialog(model: model, day: day, slot: slot),
  );
}

enum _Step { firstChoice, fachForTeacher, teacherForFach }

class _TeacherPickerDialog extends StatefulWidget {
  const _TeacherPickerDialog({
    required this.model,
    required this.day,
    required this.slot,
  });

  final TimetableDataModel model;
  final int day;
  final int slot;

  @override
  State<_TeacherPickerDialog> createState() => _TeacherPickerDialogState();
}

class _TeacherPickerDialogState extends State<_TeacherPickerDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);

  _Step _step = _Step.firstChoice;

  /// Set when the user picks a teacher first (Lehrer tab → fach step).
  Lehrer? _pickedTeacher;

  /// Set when the user picks a fach first (Fach tab → teacher step).
  Fach? _pickedFach;

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _backToFirstChoice({required int tabIndex}) {
    setState(() {
      _step = _Step.firstChoice;
      _pickedTeacher = null;
      _pickedFach = null;
      _tabs.index = tabIndex;
    });
  }

  void _finish({required String lehrerId, String? fachId}) {
    Navigator.pop(
      context,
      TeacherPickerResult(lehrerId: lehrerId, fachId: fachId),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<Lehrer>>(
      valueListenable: widget.model.lehrerListListenable,
      builder: (context, allLehrer, _) {
        return ValueListenableBuilder<List<Fach>>(
          valueListenable: widget.model.fachListListenable,
          builder: (context, allFach, _) {
            // Guard against concurrent admin deletes of whatever the user
            // already picked: drop back to the first step so we never render
            // a fach/teacher list against a vanished entity.
            if (_pickedTeacher != null &&
                !allLehrer.any((l) => l.id == _pickedTeacher!.id)) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _backToFirstChoice(tabIndex: 0);
              });
            }
            if (_pickedFach != null &&
                !allFach.any((f) => f.id == _pickedFach!.id)) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _backToFirstChoice(tabIndex: 1);
              });
            }
            switch (_step) {
              case _Step.firstChoice:
                return _buildFirstChoice(allLehrer, allFach);
              case _Step.fachForTeacher:
                return _buildFachForTeacher(allLehrer, allFach);
              case _Step.teacherForFach:
                return _buildTeacherForFach(allLehrer);
            }
          },
        );
      },
    );
  }

  // ── Step 1: tabbed teacher / fach choice ──────────────────────────────────

  Widget _buildFirstChoice(List<Lehrer> allLehrer, List<Fach> allFach) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Zuweisen'),
      contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      content: SizedBox(
        width: 380,
        height: 480,
        child: Column(
          children: [
            TabBar(
              controller: _tabs,
              labelColor: theme.colorScheme.primary,
              unselectedLabelColor: theme.colorScheme.onSurfaceVariant,
              indicatorColor: theme.colorScheme.primary,
              tabs: const [
                Tab(text: 'Lehrer'),
                Tab(text: 'Fach'),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _TeacherList(
                    model: widget.model,
                    day: widget.day,
                    slot: widget.slot,
                    teachers: allLehrer,
                    onSelected: (l) => setState(() {
                      _pickedTeacher = l;
                      _step = _Step.fachForTeacher;
                    }),
                  ),
                  _FachList(
                    // Sibling of the autofocused Lehrer tab — don't grab
                    // focus too.
                    autofocus: false,
                    faecher: allFach,
                    onSelected: (f) => setState(() {
                      _pickedFach = f;
                      _step = _Step.teacherForFach;
                    }),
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

  // ── Step 2a: Fach for an already-picked teacher ───────────────────────────

  Widget _buildFachForTeacher(List<Lehrer> allLehrer, List<Fach> allFach) {
    // Re-resolve from the live list so a concurrent admin edit (renamed
    // shortName, changed fachIds) is reflected immediately.
    final live = allLehrer.firstWhere(
      (l) => l.id == _pickedTeacher!.id,
      orElse: () => _pickedTeacher!,
    );
    final faecher = [
      for (final f in allFach)
        if (live.fachIds.contains(f.id)) f,
    ];
    return AlertDialog(
      title: Text('Fach für ${live.shortName}'),
      contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      content: SizedBox(
        width: 380,
        height: 480,
        child: _FachList(
          faecher: faecher,
          onSelected: (f) => _finish(lehrerId: live.id!, fachId: f.id),
          onNone: () => _finish(lehrerId: live.id!),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => _backToFirstChoice(tabIndex: 0),
          child: const Text('Zurück'),
        ),
      ],
    );
  }

  // ── Step 2b: teacher for an already-picked fach ───────────────────────────

  Widget _buildTeacherForFach(List<Lehrer> allLehrer) {
    final fach = _pickedFach!;
    final candidates = [
      for (final l in allLehrer)
        if (l.fachIds.contains(fach.id)) l,
    ];
    return AlertDialog(
      title: Text('Lehrkraft für ${fach.shortName}'),
      contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      content: SizedBox(
        width: 380,
        height: 480,
        child: _TeacherList(
          model: widget.model,
          day: widget.day,
          slot: widget.slot,
          teachers: candidates,
          emptyHint: 'Keine Lehrkraft mit diesem Fach.',
          onSelected: (l) => _finish(lehrerId: l.id!, fachId: fach.id),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => _backToFirstChoice(tabIndex: 1),
          child: const Text('Zurück'),
        ),
      ],
    );
  }
}

// ── Reusable teacher list (search + conflict tint + Δ) ────────────────────────

/// Searchable list of teachers used by both the Lehrer tab and the
/// teacher-for-fach step. Each row shows the live conflict tint at
/// (day, slot) and the weekly-hour balance via [StundenDiffBadge].
class _TeacherList extends StatefulWidget {
  const _TeacherList({
    required this.model,
    required this.day,
    required this.slot,
    required this.teachers,
    required this.onSelected,
    this.emptyHint = 'Keine Treffer.',
  });

  final TimetableDataModel model;
  final int day;
  final int slot;
  final List<Lehrer> teachers;
  final ValueChanged<Lehrer> onSelected;
  final String emptyHint;

  @override
  State<_TeacherList> createState() => _TeacherListState();
}

class _TeacherListState extends State<_TeacherList> {
  final _filterCtrl = TextEditingController();
  StreamSubscription<RemoteChange>? _remoteSub;

  @override
  void initState() {
    super.initState();
    _filterCtrl.addListener(() => setState(() {}));
    // Conflict tints are derived from the synchronous conflict index, not a
    // listenable; a remote write while the picker is open should re-tint the
    // affected row. Local writes can't happen (the picker is modal).
    _remoteSub = widget.model.remoteChanges.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _remoteSub?.cancel();
    _filterCtrl.dispose();
    super.dispose();
  }

  List<Lehrer> _filtered() {
    final q = _filterCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return widget.teachers;
    return [
      for (final l in widget.teachers)
        if (l.shortName.toLowerCase().contains(q) ||
            l.name.toLowerCase().contains(q) ||
            l.vorname.toLowerCase().contains(q))
          l,
    ];
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<String, double>>(
      valueListenable: widget.model.stundeCountByTeacher,
      builder: (context, counts, _) {
        final filtered = _filtered();
        return Column(
          children: [
            TextField(
              controller: _filterCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Suchen…',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: filtered.isEmpty
                  ? Center(child: Text(widget.emptyHint))
                  : ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (_, i) => _TeacherRow(
                        lehrer: filtered[i],
                        model: widget.model,
                        day: widget.day,
                        slot: widget.slot,
                        stundeCount: counts[filtered[i].id] ?? 0.0,
                        onTap: () => widget.onSelected(filtered[i]),
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _TeacherRow extends StatelessWidget {
  const _TeacherRow({
    required this.lehrer,
    required this.model,
    required this.day,
    required this.slot,
    required this.stundeCount,
    required this.onTap,
  });

  final Lehrer lehrer;
  final TimetableDataModel model;
  final int day;
  final int slot;
  final double stundeCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final booked = model.klassenBookingTeacherAt(lehrer.id!, day, slot);
    final hasConflict = booked.isNotEmpty;
    return Material(
      color: hasConflict
          ? Colors.red.withValues(alpha: 0.12)
          : Colors.transparent,
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: Color(lehrer.color),
          radius: 14,
          child: Text(
            lehrer.shortName,
            style: TextStyle(
              color:
                  ThemeData.estimateBrightnessForColor(Color(lehrer.color)) ==
                      Brightness.dark
                  ? Colors.white
                  : Colors.black87,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        title: Text(lehrer.shortName),
        subtitle: hasConflict
            ? Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: '${lehrer.vorname} ${lehrer.name}  '),
                    TextSpan(
                      text:
                          'bereits ${booked.length} Klasse${booked.length == 1 ? '' : 'n'}',
                      style: TextStyle(color: Colors.red.shade700),
                    ),
                  ],
                ),
              )
            : Text('${lehrer.vorname} ${lehrer.name}'),
        trailing: StundenDiffBadge(
          lehrer: lehrer,
          stundeCount: stundeCount,
          baseStyle: Theme.of(context).textTheme.labelLarge,
        ),
        dense: true,
        onTap: onTap,
      ),
    );
  }
}

// ── Reusable fach list (search) ───────────────────────────────────────────────

/// Searchable list of Fächer. Used by the Fach tab (all Fächer, no "kein
/// Fach" entry) and the fach-for-teacher step (the teacher's Fächer plus an
/// optional "kein Fach" tile when [onNone] is provided).
class _FachList extends StatefulWidget {
  const _FachList({
    required this.faecher,
    required this.onSelected,
    this.onNone,
    this.autofocus = true,
  });

  final List<Fach> faecher;
  final ValueChanged<Fach> onSelected;

  /// When non-null a "kein Fach" tile is appended; tapping it calls this.
  final VoidCallback? onNone;

  /// Whether the search field grabs focus on mount. The Fach tab in the
  /// first-choice step disables this so it doesn't fight the Lehrer tab's
  /// autofocused field (both tab bodies are built at once).
  final bool autofocus;

  @override
  State<_FachList> createState() => _FachListState();
}

class _FachListState extends State<_FachList> {
  final _filterCtrl = TextEditingController();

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

  List<Fach> _filtered() {
    final q = _filterCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return widget.faecher;
    return [
      for (final f in widget.faecher)
        if (f.shortName.toLowerCase().contains(q) ||
            f.name.toLowerCase().contains(q))
          f,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered();
    return Column(
      children: [
        TextField(
          controller: _filterCtrl,
          autofocus: widget.autofocus,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Suchen…',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: (filtered.isEmpty && widget.onNone == null)
              ? const Center(child: Text('Keine Fächer.'))
              : ListView(
                  children: [
                    for (final f in filtered)
                      ListTile(
                        dense: true,
                        title: Text(f.shortName),
                        subtitle: f.name == f.shortName ? null : Text(f.name),
                        onTap: () => widget.onSelected(f),
                      ),
                    if (widget.onNone != null) ...[
                      const Divider(),
                      ListTile(
                        dense: true,
                        title: const Text('kein Fach'),
                        onTap: widget.onNone,
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}
