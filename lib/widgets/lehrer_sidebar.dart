import 'package:flutter/material.dart';

import '../models/models.dart';
import '../wall/drag_session.dart';
import '../wall/timetable_data_model.dart';
import '../wall/wall_filter.dart';
import 'lehrer_diff.dart';
import 'multi_select_dialog.dart';

const _sidebarWidth = 300.0;
const _rowHeight = 52.0;
const _headerHeight = 36.0;

// Column widths
const _colShortName = 150.0;
const _colDiff = 58.0;
const _colActions = 40.0;

/// Right-side panel listing all Lehrkräfte with their subjects, weekly-hour
/// balance, and drag-to-wall functionality.
///
/// Toggle visibility via the toolbar's "Lehrkräfte" button. When a Plättchen
/// is dragged from the wall over this panel a "drop to delete" affordance
/// appears; accepting the drop removes all stunden in the [DragSession].
class LehrerSidebar extends StatefulWidget {
  const LehrerSidebar({
    required this.model,
    required this.dragSession,
    required this.filter,
    super.key,
  });

  final TimetableDataModel model;

  /// The wall's active drag session — both watched (to show the delete-drop
  /// zone while a wall plättchen is being dragged) *and* mutated (the
  /// sidebar publishes its own [DragSession.sidebar] here so wall cells
  /// see conflict markers, drop stripes, and partner-flash exactly as
  /// they do for a wall-internal drag).
  final ValueNotifier<DragSession?> dragSession;

  /// Wall-level search & filter state. Each row exposes a star-style toggle
  /// that reflects whether this teacher is in [FilterState.teacherIds];
  /// tapping mirrors the wall's filter bar.
  final ValueNotifier<FilterState> filter;

  @override
  State<LehrerSidebar> createState() => _LehrerSidebarState();
}

class _LehrerSidebarState extends State<LehrerSidebar> {
  final TextEditingController _nameCtrl = TextEditingController();
  // Shared by the ListView and the always-visible left-edge scrollbar (#11).
  final ScrollController _scrollCtrl = ScrollController();
  Set<String> _selectedFachIds = const {};

  @override
  void dispose() {
    _nameCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  // ── Filtering ─────────────────────────────────────────────────────────────

  List<Lehrer> _filteredLehrer(List<Lehrer> all) {
    final query = _nameCtrl.text.trim().toLowerCase();
    final fachFilter = _selectedFachIds;
    return all.where((l) {
      if (query.isNotEmpty) {
        final searchable = '${l.shortName} ${l.name} ${l.vorname}'
            .toLowerCase();
        if (!searchable.contains(query)) return false;
      }
      if (fachFilter.isNotEmpty) {
        if (!l.fachIds.any(fachFilter.contains)) return false;
      }
      return true;
    }).toList();
  }

  // ── Subject filter dialog ─────────────────────────────────────────────────

  Future<void> _openFachDialog(BuildContext context, List<Fach> allFach) async {
    final sorted = [...allFach]
      ..sort((a, b) => a.shortName.compareTo(b.shortName));
    final result = await showMultiSelectDialog<Fach>(
      context: context,
      title: 'Fächer filtern',
      items: sorted,
      selected: _selectedFachIds,
      idOf: (f) => f.id!,
      labelOf: (f) => '${f.shortName} — ${f.name}',
      searchableOf: (f) => '${f.shortName} ${f.name}',
      searchHint: 'Fach suchen…',
      emptyHint: 'Kein Fach gefunden',
    );
    if (result == null) return;
    setState(() => _selectedFachIds = result);
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return ValueListenableBuilder<DragSession?>(
      valueListenable: widget.dragSession,
      builder: (context, dragSession, _) {
        return ValueListenableBuilder<List<Lehrer>>(
          valueListenable: widget.model.lehrerListListenable,
          builder: (context, allLehrer, _) {
            return ValueListenableBuilder<List<Fach>>(
              valueListenable: widget.model.fachListListenable,
              builder: (context, allFach, _) {
                return ValueListenableBuilder<Map<String, double>>(
                  valueListenable: widget.model.stundeCountByTeacher,
                  builder: (context, countMap, _) {
                    final filtered = _filteredLehrer(allLehrer);
                    // The delete-drop zone is only meaningful for wall-origin
                    // drags. A sidebar drag onto the sidebar itself would be
                    // a no-op (no stunde to delete); show no overlay so the
                    // gesture feels canceled rather than triggering the
                    // red "delete" affordance.
                    final wallDragActive =
                        dragSession != null && !dragSession.isFromSidebar;
                    return _buildPanel(
                      context,
                      theme,
                      scheme,
                      allFach,
                      filtered,
                      countMap,
                      wallDragActive,
                      dragSession,
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildPanel(
    BuildContext context,
    ThemeData theme,
    ColorScheme scheme,
    List<Fach> allFach,
    List<Lehrer> filtered,
    Map<String, double> countMap,
    bool wallDragActive,
    DragSession? dragSession,
  ) {
    // Build a fachId→name lookup for comma-separated display.
    final fachById = {for (final f in allFach) f.id!: f};

    return Container(
      width: _sidebarWidth,
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: scheme.outlineVariant, width: 1),
        ),
        color: scheme.surface,
      ),
      child: DragTarget<Stunde>(
        onWillAcceptWithDetails: (_) => wallDragActive,
        onAcceptWithDetails: (_) async {
          if (dragSession == null) return;
          if (dragSession.splitCoupled) {
            // Split drag = one isolated member; trash only that one (and
            // uncouple a lone survivor), not the whole couple.
            await widget.model.deleteSplitCoupledMember(dragSession.stunde);
          } else {
            // Delete every stunde in the active drag session — coupling-aware
            // and sanity-suppressed across the batch so deleting a coupled
            // pair doesn't transiently leave (and trip on) a 1-member group.
            await widget.model.deleteStundenWithCouplingGroups(
              dragSession.partners,
            );
          }
        },
        builder: (context, candidates, _) {
          final deleteHovering = candidates.isNotEmpty;
          return Column(
            children: [
              _buildSearchBar(context, theme, scheme, allFach),
              _buildHeader(scheme),
              Expanded(
                child: Stack(
                  children: [
                    // Left-edge, always-visible, touch-draggable scrollbar
                    // (#11). The OS overlay eats the right edge of these big
                    // wall screens, and the default auto-hiding right
                    // scrollbar isn't usable by touch — so we force it visible,
                    // interactive (drag the thumb), thick enough for a finger,
                    // and on the *left* via an RTL Directionality wrap (the
                    // inner LTR restores normal row layout).
                    Directionality(
                      textDirection: TextDirection.rtl,
                      child: RawScrollbar(
                        controller: _scrollCtrl,
                        thumbVisibility: true,
                        interactive: true,
                        thickness: 12,
                        radius: const Radius.circular(6),
                        thumbColor: scheme.outline.withValues(alpha: 0.7),
                        child: Directionality(
                          textDirection: TextDirection.ltr,
                          child: ListView.builder(
                            controller: _scrollCtrl,
                            // Pad the start so rows don't sit under the thumb.
                            padding: const EdgeInsets.only(left: 14),
                            itemCount: filtered.length,
                            itemExtent: _rowHeight,
                            itemBuilder: (context, i) {
                              final l = filtered[i];
                              final count = countMap[l.id] ?? 0.0;
                              return _LehrerRow(
                                lehrer: l,
                                fachById: fachById,
                                stundeCount: count,
                                dragSession: widget.dragSession,
                                filter: widget.filter,
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                    // Delete-drop overlay when a wall Plättchen is active.
                    if (wallDragActive)
                      Positioned.fill(
                        child: IgnorePointer(
                          ignoring: !deleteHovering,
                          child: AnimatedOpacity(
                            opacity: deleteHovering ? 1.0 : 0.0,
                            duration: const Duration(milliseconds: 150),
                            child: Container(
                              margin: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                color: scheme.errorContainer.withValues(
                                  alpha: 0.92,
                                ),
                                border: Border.all(
                                  color: scheme.error,
                                  width: 2,
                                ),
                              ),
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.delete_outline,
                                      size: 48,
                                      color: scheme.onErrorContainer,
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      'Hier ablegen\num zu löschen',
                                      textAlign: TextAlign.center,
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                            color: scheme.onErrorContainer,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    // Subtle hint when wall drag is active but not yet hovering
                    // over the sidebar.
                    if (wallDragActive && !deleteHovering)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: IgnorePointer(
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.delete_outline,
                                  size: 16,
                                  color: scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 4),
                                // Flexible + ellipsis so the hint never
                                // overflows the fixed-width sidebar at large
                                // text scales or with longer translations.
                                Flexible(
                                  child: Text(
                                    'Hierher ziehen zum Löschen',
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSearchBar(
    BuildContext context,
    ThemeData theme,
    ColorScheme scheme,
    List<Fach> allFach,
  ) {
    final fachLabel = _selectedFachIds.isEmpty
        ? 'Fächer'
        : _selectedFachIds.length == 1
        ? widget.model.fachById(_selectedFachIds.first)?.shortName ?? 'Fach'
        : '${_selectedFachIds.length} Fächer';

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Teacher name search
          SizedBox(
            height: 36,
            child: TextField(
              controller: _nameCtrl,
              decoration: InputDecoration(
                hintText: 'Lehrkraft suchen…',
                prefixIcon: const Icon(Icons.search, size: 18),
                suffixIcon: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _nameCtrl,
                  builder: (context, value, _) => value.text.isEmpty
                      ? const SizedBox.shrink()
                      : IconButton(
                          icon: const Icon(Icons.close, size: 16),
                          tooltip: 'Suche löschen',
                          onPressed: () {
                            _nameCtrl.clear();
                            setState(() {});
                          },
                        ),
                ),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 8,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(height: 4),
          // Subject filter button — the clear "X" lives inside the button at
          // its right edge (a nested tap target) so it can't be cut off by an
          // OS overlay and reads as part of the filter control.
          SizedBox(
            height: 32,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.only(left: 8, right: 4),
                alignment: Alignment.centerLeft,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onPressed: () => _openFachDialog(context, allFach),
              child: Row(
                children: [
                  const Icon(Icons.school_outlined, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      fachLabel,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  if (_selectedFachIds.isNotEmpty)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () =>
                          setState(() => _selectedFachIds = const {}),
                      child: Tooltip(
                        message: 'Fächerfilter löschen',
                        child: const Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(Icons.close, size: 16),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(ColorScheme scheme) {
    return Container(
      height: _headerHeight,
      // Match the ListView's left inset (the left-edge scrollbar gutter, #11)
      // so the header columns line up with the rows.
      padding: const EdgeInsets.only(left: 14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        border: Border(
          bottom: BorderSide(color: scheme.outlineVariant, width: 0.5),
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: _colShortName,
            child: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Text(
                'Kürzel',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          Expanded(
            child: Text(
              'Fächer',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          SizedBox(
            width: _colDiff,
            child: Center(
              child: Text(
                'Δ',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          SizedBox(width: _colActions),
        ],
      ),
    );
  }
}

// ── Per-row widget ─────────────────────────────────────────────────────────────

class _LehrerRow extends StatefulWidget {
  const _LehrerRow({
    required this.lehrer,
    required this.fachById,
    required this.stundeCount,
    required this.dragSession,
    required this.filter,
  });

  final Lehrer lehrer;
  final Map<String, Fach> fachById;
  final double stundeCount;
  final ValueNotifier<DragSession?> dragSession;
  final ValueNotifier<FilterState> filter;

  @override
  State<_LehrerRow> createState() => _LehrerRowState();
}

class _LehrerRowState extends State<_LehrerRow> {
  bool _hovered = false;
  bool _dragging = false;
  // Phantom session built at drag-start; published to widget.dragSession
  // on the *first* onDragUpdate (i.e. once the recognizer has crossed the
  // gesture slop). Holding it locally between onDragStarted and onDragEnd
  // is what makes "tap that briefly became a drag" still clean up
  // correctly — onDragEnd reads _pendingSession, not the notifier.
  DragSession? _pendingSession;
  bool _published = false;

  @override
  void dispose() {
    // If the row is unmounted mid-drag (e.g. user closes the sidebar
    // panel while dragging), Flutter won't fire onDragEnd. Clear the
    // published session here so the wall isn't left thinking a drag
    // is still active.
    if (_published &&
        identical(widget.dragSession.value, _pendingSession)) {
      widget.dragSession.value = null;
    }
    super.dispose();
  }

  String _fachLabel() {
    final names =
        widget.lehrer.fachIds
            .map((id) => widget.fachById[id]?.shortName)
            .whereType<String>()
            .toList()
          ..sort();
    return names.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l = widget.lehrer;
    final color = Color(l.color);
    final teacherId = l.id!;

    // Feedback card shown while dragging
    final feedback = Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 72,
        height: 44,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(8),
        ),
        alignment: Alignment.center,
        child: Text(
          l.shortName,
          style: TextStyle(
            color:
                ThemeData.estimateBrightnessForColor(color) == Brightness.dark
                ? Colors.white
                : Colors.black87,
            fontWeight: FontWeight.w700,
            fontSize: 15,
          ),
        ),
      ),
    );

    return Draggable<Stunde>(
      // Phantom Stunde carrying only the teacherId. Every wall
      // DragTarget<Stunde> filters via `d.data.id == session.stunde.id` so
      // the sentinel id makes the existing hit-tests work unchanged; the
      // accept handlers branch on `session.isFromSidebar` to call
      // model.assign() instead of moving/copying.
      data: Stunde(
        id: '__sidebar:$teacherId',
        klasseId: '',
        day: 0,
        slot: 0,
        teacherId: teacherId,
      ),
      feedback: feedback,
      childWhenDragging: Opacity(
        opacity: 0.3,
        child: _buildRowContent(scheme, theme),
      ),
      onDragStarted: () {
        _pendingSession = DragSession.sidebar(teacherId: teacherId);
        _published = false;
        setState(() => _dragging = true);
      },
      onDragUpdate: (_) {
        // Defer the wall-wide rebuild until the gesture has crossed
        // slop — same pattern as `_PlaettchenCell`. A tap that the
        // recognizer briefly accepted but never moved never publishes,
        // so the wall stays quiet.
        if (_published || _pendingSession == null) return;
        widget.dragSession.value = _pendingSession;
        _published = true;
      },
      onDragEnd: (_) {
        if (_published && identical(
          widget.dragSession.value,
          _pendingSession,
        )) {
          widget.dragSession.value = null;
        }
        _pendingSession = null;
        _published = false;
        setState(() => _dragging = false);
      },
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Container(
          height: _rowHeight,
          decoration: BoxDecoration(
            color: _hovered && !_dragging
                ? scheme.primary.withValues(alpha: 0.06)
                : null,
            border: Border(
              bottom: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.5),
                width: 0.5,
              ),
            ),
          ),
          child: _buildRowContent(scheme, theme),
        ),
      ),
    );
  }

  Widget _buildRowContent(ColorScheme scheme, ThemeData theme) {
    final l = widget.lehrer;
    final color = Color(l.color);
    final fgOnColor =
        ThemeData.estimateBrightnessForColor(color) == Brightness.dark
        ? Colors.white
        : Colors.black87;

    return Row(
      children: [
        // Col 1: Avatar + shortName + full name
        SizedBox(
          width: _colShortName,
          child: Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    l.shortName.isNotEmpty ? l.shortName[0].toUpperCase() : '?',
                    style: TextStyle(
                      color: fgOnColor,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l.shortName,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '${l.vorname} ${l.name}'.trim(),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontSize: 10,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        // Col 2: Subjects (comma-separated, expanded)
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              _fachLabel(),
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontSize: 11,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        // Col 3: Stundendifferenz
        SizedBox(
          width: _colDiff,
          child: Center(
            child: StundenDiffBadge(
              lehrer: l,
              stundeCount: widget.stundeCount,
              baseStyle: theme.textTheme.labelMedium?.copyWith(fontSize: 11),
            ),
          ),
        ),
        // Col 4: Filter toggle — mirrors the wall-level teacher filter for
        // this teacher so the user can include/exclude them from one place
        // without opening the filter bar.
        SizedBox(
          width: _colActions,
          child: ValueListenableBuilder<FilterState>(
            valueListenable: widget.filter,
            builder: (context, state, _) {
              final teacherId = l.id!;
              final inFilter = state.teacherIds.contains(teacherId);
              final color = inFilter
                  ? (teacherFilterColors(state.teacherIds)[teacherId] ??
                      scheme.primary)
                  : scheme.onSurfaceVariant;
              return IconButton(
                tooltip: inFilter
                    ? 'Aus Lehrer-Filter entfernen'
                    : 'Zum Lehrer-Filter hinzufügen',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                icon: Icon(
                  inFilter ? Icons.filter_alt : Icons.filter_alt_outlined,
                  size: 18,
                  color: color,
                ),
                onPressed: () {
                  widget.filter.value =
                      state.withTeacher(teacherId, include: !inFilter);
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

