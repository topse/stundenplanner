part of 'wall_screen.dart';

/// Small inline badge rendered inside a [Text.rich] via [WidgetSpan] when
/// a teacher- or room-conflict is detected for a Stunde. A red background
/// with a white border ensures the warning is visible regardless of the
/// Plättchen colour. Red is the project-wide conflict token — see
/// [kConflictColor]; we don't distinguish teacher vs room visually (the
/// user still sees which resource is doubled because the badge wraps the
/// affected text).
class _ConflictBadge extends StatelessWidget {
  const _ConflictBadge({
    required this.label,
    required this.fontSize,
    this.italic = false,
    this.fontWeight = FontWeight.bold,
  });

  final String label;
  final double fontSize;
  final bool italic;
  final FontWeight fontWeight;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
      decoration: BoxDecoration(
        color: kConflictColor,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: Colors.white, width: 1),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: Colors.white,
          fontWeight: fontWeight,
          fontStyle: italic ? FontStyle.italic : FontStyle.normal,
          fontSize: fontSize,
          height: 1.1,
        ),
      ),
    );
  }
}

Future<String?> _promptKlasseName(BuildContext context, {String? initial}) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => _KlasseNameDialog(initial: initial),
  );
}

class _KlasseNameDialog extends StatefulWidget {
  const _KlasseNameDialog({this.initial});

  final String? initial;

  @override
  State<_KlasseNameDialog> createState() => _KlasseNameDialogState();
}

class _KlasseNameDialogState extends State<_KlasseNameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial ?? '',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _controller.text.trim());

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.initial == null ? 'Neue Klasse' : 'Klasse umbenennen'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Name',
          hintText: 'z. B. 5a',
        ),
        onSubmitted: (_) => _submit(),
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

/// Returns the chosen raumId, or '' to clear, or null if cancelled.
/// Modal single-pick dialogs used by the Lehrer-/Raum-Mode empty-cell tap.
/// The Klasse-Mode tap continues to use [showTeacherPicker] (richer 2-step
/// picker with conflict tinting). Phase 1 keeps these intentionally
/// minimal — Phase 5 polishes them with conflict tints and search.
Future<String?> _pickKlasseDialog(
  BuildContext context,
  TimetableDataModel model,
) async {
  final klassen = model.allKlassen.toList()
    ..sort((a, b) => a.name.compareTo(b.name));
  return _pickSingleId<Klasse>(
    context,
    title: 'Klasse wählen',
    items: klassen,
    idOf: (k) => k.id!,
    labelOf: (k) => k.name,
  );
}

Future<String?> _pickLehrerDialog(
  BuildContext context,
  TimetableDataModel model,
) async {
  final lehrer = model.lehrerList();
  return _pickSingleId<Lehrer>(
    context,
    title: 'Lehrkraft wählen',
    items: lehrer,
    idOf: (l) => l.id!,
    labelOf: (l) => l.shortName,
    subtitleOf: (l) => l.name == l.shortName ? null : l.name,
  );
}

/// Fach picker. When [teacherId] is given the list is restricted to that
/// teacher's Fächer (Lehrer-/Raum-Mode empty-cell tap — the teacher is already
/// fixed at this step). The result distinguishes a *dismissal* (barrier tap /
/// Esc → caller aborts the whole create sequence) from the explicit "Kein Fach"
/// choice: `dismissed: true` means abort, otherwise `fachId` is the picked id
/// (or null for "Kein Fach").
Future<({bool dismissed, String? fachId})> _pickFachDialog(
  BuildContext context,
  TimetableDataModel model, {
  String? teacherId,
}) async {
  final all = [...model.fachListListenable.value];
  final lehrer = teacherId == null ? null : model.lehrerById(teacherId);
  final faecher = lehrer == null
      ? all
      : [for (final f in all) if (lehrer.fachIds.contains(f.id)) f];
  final raw = await _pickSingleId<Fach>(
    context,
    title: 'Fach wählen',
    items: faecher,
    idOf: (f) => f.id!,
    labelOf: (f) => f.shortName,
    subtitleOf: (f) => f.name == f.shortName ? null : f.name,
    allowNone: true,
    noneLabel: 'Kein Fach',
  );
  if (raw == null) return (dismissed: true, fachId: null);
  if (raw.isEmpty) return (dismissed: false, fachId: null);
  return (dismissed: false, fachId: raw);
}

/// Returns the picked id, the empty string for an explicit "Kein …" choice
/// (only possible when [allowNone]), or `null` when the dialog was dismissed.
Future<String?> _pickSingleId<T>(
  BuildContext context, {
  required String title,
  required List<T> items,
  required String Function(T) idOf,
  required String Function(T) labelOf,
  String? Function(T)? subtitleOf,
  bool allowNone = false,
  String noneLabel = 'Kein',
}) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(title),
      children: [
        if (allowNone)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, ''),
            child: Text(
              noneLabel,
              style: const TextStyle(fontStyle: FontStyle.italic),
            ),
          ),
        for (final item in items)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, idOf(item)),
            child: subtitleOf == null || subtitleOf(item) == null
                ? Text(labelOf(item))
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(labelOf(item)),
                      Text(
                        subtitleOf(item)!,
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
          ),
      ],
    ),
  );
}

/// Single-pick room dialog used in two contexts:
///   1. Admin: setting a klasse's Klassenraum (no slot is meaningful).
///   2. Wall context menu: changing a Stunde's [Stunde.raumId]. Pass
///      [model] + [day] + [slot] + [skipStundeIds] so the dialog can flag
///      rows that are already booked at this slot ("bereits N Klasse(n)"),
///      mirroring the teacher picker's conflict tint.
Future<String?> _pickKlassenRaum(
  BuildContext context, {
  required String? currentRaumId,
  TimetableDataModel? model,
  int? day,
  int? slot,
  Set<String>? skipStundeIds,
}) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => _KlassenRaumPickerDialog(
      currentRaumId: currentRaumId,
      conflictModel: model,
      day: day,
      slot: slot,
      skipStundeIds: skipStundeIds ?? const {},
    ),
  );
}

Future<int?> _pickColor(BuildContext context, {required int initial}) =>
    showColorPickerDialog(context, initial: initial);

// â”€â”€â”€ Klassenraum picker dialog â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

class _KlassenRaumPickerDialog extends StatefulWidget {
  const _KlassenRaumPickerDialog({
    required this.currentRaumId,
    this.conflictModel,
    this.day,
    this.slot,
    this.skipStundeIds = const {},
  });

  final String? currentRaumId;

  /// Optional — when provided alongside [day]/[slot] the dialog flags each
  /// room with the count of stunden already using it at that slot. Same UX
  /// pattern as the teacher picker. Null for the admin "Klassenraum" use,
  /// where no slot context exists.
  final TimetableDataModel? conflictModel;
  final int? day;
  final int? slot;

  /// Stunde ids to exclude from the conflict count — the stunden being
  /// edited themselves don't count as conflicting partners.
  final Set<String> skipStundeIds;

  bool get _showsConflicts =>
      conflictModel != null && day != null && slot != null;

  @override
  State<_KlassenRaumPickerDialog> createState() =>
      _KlassenRaumPickerDialogState();
}

class _KlassenRaumPickerDialogState extends State<_KlassenRaumPickerDialog> {
  late final RaumRepository _repo;
  final TextEditingController _filterCtrl = TextEditingController();
  List<Raum> _raeume = [];
  bool _loading = true;
  StreamSubscription<RemoteChange>? _remoteSub;

  @override
  void initState() {
    super.initState();
    _repo = RaumRepository(di<DartCouchDb>());
    _filterCtrl.addListener(() => setState(() {}));
    _load();
    // Conflict tints are derived from cell state; a remote write while the
    // picker is open should flip the count immediately.
    final model = widget.conflictModel;
    if (model != null) {
      _remoteSub = model.remoteChanges.listen((_) {
        if (mounted) setState(() {});
      });
    }
  }

  Future<void> _load() async {
    final list = await _repo.watchAll().first;
    if (mounted) {
      setState(() {
        _raeume = list..sort((a, b) => a.name.compareTo(b.name));
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _remoteSub?.cancel();
    _filterCtrl.dispose();
    super.dispose();
  }

  /// Stunden currently using [raumId] as their effective room at the
  /// dialog's (day, slot), excluding [widget.skipStundeIds]. Empty when no
  /// slot context was provided.
  Set<String> _conflictingStundenAt(String raumId) {
    final model = widget.conflictModel;
    final d = widget.day;
    final s = widget.slot;
    if (model == null || d == null || s == null) return const {};
    final ids = model.stundeIdsInRoomAt(raumId, d, s);
    if (widget.skipStundeIds.isEmpty) return ids;
    return {for (final id in ids) if (!widget.skipStundeIds.contains(id)) id};
  }

  @override
  Widget build(BuildContext context) {
    final filter = _filterCtrl.text.trim().toLowerCase();
    final filtered = filter.isEmpty
        ? _raeume
        : _raeume.where((r) => r.name.toLowerCase().contains(filter)).toList();
    final showsConflicts = widget._showsConflicts;

    return AlertDialog(
      title: Text(showsConflicts ? 'Raum wählen' : 'Klassenraum'),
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
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: CircularProgressIndicator(),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    // "kein Raum" entry always shown (unless filter hides it)
                    if (filter.isEmpty)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.block_outlined),
                        title: const Text('kein Raum'),
                        selected: widget.currentRaumId == null,
                        onTap: () => Navigator.pop(context, ''),
                      ),
                    for (final raum in filtered)
                      _RaumRow(
                        raum: raum,
                        selected: raum.id == widget.currentRaumId,
                        conflictingStunden: showsConflicts
                            ? _conflictingStundenAt(raum.id!)
                            : const {},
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

/// One [_KlassenRaumPickerDialog] row. When [conflictingStunden] is
/// non-empty the row is tinted red and shows "bereits N Klasse(n)" in the
/// subtitle — same conflict language as the teacher picker.
class _RaumRow extends StatelessWidget {
  const _RaumRow({
    required this.raum,
    required this.selected,
    required this.conflictingStunden,
    required this.onTap,
  });

  final Raum raum;
  final bool selected;
  final Set<String> conflictingStunden;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final n = conflictingStunden.length;
    final hasConflict = n > 0;
    return Material(
      color: hasConflict
          ? Colors.red.withValues(alpha: 0.12)
          : Colors.transparent,
      child: ListTile(
        dense: true,
        leading: const Icon(Icons.meeting_room_outlined),
        title: Text(raum.name),
        subtitle: hasConflict
            ? Text(
                'bereits ${n == 1 ? '1 Stunde' : '$n Stunden'} in diesem Slot',
                style: TextStyle(color: Colors.red.shade700),
              )
            : null,
        selected: selected,
        onTap: onTap,
      ),
    );
  }
}

// ─── Custom-preset column picker (Phase 5) ──────────────────────────────────

/// Single-pick dialog that lists every known anchor not already in
/// [excluded], grouped by kind. Returns the chosen [ColumnAnchor], or
/// `null` if dismissed. Used by both the header menu's "Replace" and
/// "Insert right" actions, and by the empty-Custom CTA / trailing "+"
/// button.
///
/// Multi-select would be the obvious polish item — for now repeated
/// single-picks keep the dialog dead-simple and predictable.
Future<ColumnAnchor?> _pickColumnAnchor(
  BuildContext context,
  TimetableDataModel model, {
  required Set<ColumnAnchor> excluded,
}) {
  return showDialog<ColumnAnchor>(
    context: context,
    builder: (_) => _ColumnPickerDialog(model: model, excluded: excluded),
  );
}

class _ColumnPickerDialog extends StatefulWidget {
  const _ColumnPickerDialog({required this.model, required this.excluded});

  final TimetableDataModel model;
  final Set<ColumnAnchor> excluded;

  @override
  State<_ColumnPickerDialog> createState() => _ColumnPickerDialogState();
}

class _ColumnPickerDialogState extends State<_ColumnPickerDialog>
    with SingleTickerProviderStateMixin {
  final TextEditingController _filterCtrl = TextEditingController();
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    _filterCtrl.addListener(() => setState(() {}));
    _tabs = TabController(length: 3, vsync: this);
    _tabs.addListener(() {
      // Rebuild on tab change so the empty-state message reads against the
      // active tab's list, not whichever tab was last laid out.
      if (!_tabs.indexIsChanging) setState(() {});
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final filter = _filterCtrl.text.trim().toLowerCase();
    bool matches(String label) =>
        filter.isEmpty || label.toLowerCase().contains(filter);

    final klassen = widget.model.allKlassen.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    final lehrer = widget.model.lehrerListListenable.value;
    final raeume = widget.model.raumListListenable.value;

    final klasseEntries = <_PickerEntry>[
      for (final k in klassen)
        if (!widget.excluded.contains(KlasseAnchor(k.id!)) && matches(k.name))
          _PickerEntry(
            anchor: KlasseAnchor(k.id!),
            label: k.name,
            color: Color(k.color),
          ),
    ];
    final lehrerEntries = <_PickerEntry>[
      for (final l in lehrer)
        if (!widget.excluded.contains(LehrerAnchor(l.id!)) &&
            matches(l.shortName))
          _PickerEntry(
            anchor: LehrerAnchor(l.id!),
            label: l.shortName,
            color: Color(l.color),
          ),
    ];
    final raumEntries = <_PickerEntry>[
      for (final r in raeume)
        if (!widget.excluded.contains(RaumAnchor(r.id!)) && matches(r.name))
          _PickerEntry(anchor: RaumAnchor(r.id!), label: r.name),
    ];

    return AlertDialog(
      title: const Text('Spalte hinzufügen'),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      content: SizedBox(
        width: 380,
        height: 460,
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
            TabBar(
              controller: _tabs,
              labelColor: theme.colorScheme.primary,
              unselectedLabelColor: theme.colorScheme.onSurfaceVariant,
              indicatorColor: theme.colorScheme.primary,
              tabs: [
                Tab(text: 'Klassen (${klasseEntries.length})'),
                Tab(text: 'Lehrkräfte (${lehrerEntries.length})'),
                Tab(text: 'Räume (${raumEntries.length})'),
              ],
            ),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _PickerList(entries: klasseEntries, filter: filter),
                  _PickerList(entries: lehrerEntries, filter: filter),
                  _PickerList(entries: raumEntries, filter: filter),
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

class _PickerEntry {
  const _PickerEntry({required this.anchor, required this.label, this.color});

  final ColumnAnchor anchor;
  final String label;
  final Color? color;
}

/// One tab's body — either the filtered entry list or an empty-state hint.
/// The empty-state copy differs by whether the filter is set so the user
/// knows whether to clear the search or whether nothing remains for this
/// kind.
class _PickerList extends StatelessWidget {
  const _PickerList({required this.entries, required this.filter});

  final List<_PickerEntry> entries;
  final String filter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (entries.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            filter.isEmpty
                ? 'Alle Einträge sind bereits in der Ansicht.'
                : 'Keine Treffer.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return ListView.builder(
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final e = entries[i];
        return ListTile(
          dense: true,
          leading: e.color != null
              ? Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: e.color,
                    shape: BoxShape.circle,
                  ),
                )
              : const Icon(Icons.meeting_room_outlined, size: 18),
          title: Text(e.label),
          onTap: () => Navigator.pop(context, e.anchor),
        );
      },
    );
  }
}

// ─── Custom-preset manage-columns dialog ────────────────────────────────────

/// Multi-select dialog that lets the user toggle every known anchor on or
/// off for the Custom layout in one pass. Replaces the single-pick "+"
/// flow: checked items become the new layout, unchecked items are removed.
/// Existing columns keep their order; newly checked items are appended in
/// the order the user checked them.
///
/// Returns the new ordered layout on "Übernehmen", or `null` if the user
/// cancels (caller leaves the layout alone).
Future<List<ColumnAnchor>?> _manageCustomColumns(
  BuildContext context,
  TimetableDataModel model, {
  required List<ColumnAnchor> current,
}) {
  return showDialog<List<ColumnAnchor>>(
    context: context,
    builder: (_) => _ManageColumnsDialog(model: model, current: current),
  );
}

class _ManageColumnsDialog extends StatefulWidget {
  const _ManageColumnsDialog({required this.model, required this.current});

  final TimetableDataModel model;

  /// Layout as it stands at dialog open — used to seed [_selected] and to
  /// preserve relative order of items that stay checked.
  final List<ColumnAnchor> current;

  @override
  State<_ManageColumnsDialog> createState() => _ManageColumnsDialogState();
}

class _ManageColumnsDialogState extends State<_ManageColumnsDialog>
    with SingleTickerProviderStateMixin {
  final TextEditingController _filterCtrl = TextEditingController();
  late final TabController _tabs;

  /// Ordered list of currently-selected anchors. Insertion order matters:
  /// items kept from [widget.current] stay at their original positions;
  /// newly checked items append to the end in tap order. On submit this
  /// list is returned verbatim as the new layout.
  late List<ColumnAnchor> _selected;

  @override
  void initState() {
    super.initState();
    _selected = [...widget.current];
    _filterCtrl.addListener(() => setState(() {}));
    _tabs = TabController(length: 3, vsync: this);
    _tabs.addListener(() {
      if (!_tabs.indexIsChanging) setState(() {});
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    _filterCtrl.dispose();
    super.dispose();
  }

  void _toggle(ColumnAnchor a) {
    setState(() {
      if (_selected.contains(a)) {
        _selected.remove(a);
      } else {
        _selected.add(a);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final filter = _filterCtrl.text.trim().toLowerCase();
    bool matches(String label) =>
        filter.isEmpty || label.toLowerCase().contains(filter);

    final klassen = widget.model.allKlassen.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    final lehrer = widget.model.lehrerListListenable.value;
    final raeume = widget.model.raumListListenable.value;

    final klasseEntries = <_PickerEntry>[
      for (final k in klassen)
        if (matches(k.name))
          _PickerEntry(
            anchor: KlasseAnchor(k.id!),
            label: k.name,
            color: Color(k.color),
          ),
    ];
    final lehrerEntries = <_PickerEntry>[
      for (final l in lehrer)
        if (matches(l.shortName))
          _PickerEntry(
            anchor: LehrerAnchor(l.id!),
            label: l.shortName,
            color: Color(l.color),
          ),
    ];
    final raumEntries = <_PickerEntry>[
      for (final r in raeume)
        if (matches(r.name))
          _PickerEntry(anchor: RaumAnchor(r.id!), label: r.name),
    ];

    return AlertDialog(
      title: const Text('Spalten verwalten'),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      content: SizedBox(
        width: 380,
        height: 460,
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
            TabBar(
              controller: _tabs,
              labelColor: theme.colorScheme.primary,
              unselectedLabelColor: theme.colorScheme.onSurfaceVariant,
              indicatorColor: theme.colorScheme.primary,
              tabs: [
                Tab(text: 'Klassen (${klasseEntries.length})'),
                Tab(text: 'Lehrkräfte (${lehrerEntries.length})'),
                Tab(text: 'Räume (${raumEntries.length})'),
              ],
            ),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _ManageList(
                    entries: klasseEntries,
                    selected: _selected,
                    filter: filter,
                    onToggle: _toggle,
                  ),
                  _ManageList(
                    entries: lehrerEntries,
                    selected: _selected,
                    filter: filter,
                    onToggle: _toggle,
                  ),
                  _ManageList(
                    entries: raumEntries,
                    selected: _selected,
                    filter: filter,
                    onToggle: _toggle,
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
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, List<ColumnAnchor>.unmodifiable(_selected)),
          child: const Text('Übernehmen'),
        ),
      ],
    );
  }
}

/// One tab's body for the manage-columns dialog — a checkbox list. Tapping
/// an item (anywhere on the row) toggles its inclusion in [selected].
class _ManageList extends StatelessWidget {
  const _ManageList({
    required this.entries,
    required this.selected,
    required this.filter,
    required this.onToggle,
  });

  final List<_PickerEntry> entries;
  final List<ColumnAnchor> selected;
  final String filter;
  final void Function(ColumnAnchor) onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (entries.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            filter.isEmpty ? 'Keine Einträge.' : 'Keine Treffer.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return ListView.builder(
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final e = entries[i];
        final isSelected = selected.contains(e.anchor);
        return CheckboxListTile(
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          value: isSelected,
          onChanged: (_) => onToggle(e.anchor),
          secondary: e.color != null
              ? Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: e.color,
                    shape: BoxShape.circle,
                  ),
                )
              : const Icon(Icons.meeting_room_outlined, size: 18),
          title: Text(e.label),
        );
      },
    );
  }
}
