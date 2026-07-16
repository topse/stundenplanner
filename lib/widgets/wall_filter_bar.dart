import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../wall/column_anchor.dart';
import '../wall/timetable_data_model.dart';
import '../wall/wall_filter.dart';
import 'multi_select_dialog.dart';

/// Three-chip filter row shown above the wall when the toolbar's "Filter"
/// toggle is on. Each chip opens a multi-select dialog that operates on the
/// matching axis of [FilterState]; the trailing X clears that axis.
///
/// P6-104: the chip *order* follows the active preset — the axis that
/// currently hides columns sits first and uses an "X anzeigen" label
/// (positive framing), while the other two are display-only dims and
/// keep the "filtern…" label.
///
/// The "Betroffene Klassen" checkbox is a separate switch row underneath
/// — its semantics are described on [FilterState.affectedKlassenOnly].
class WallFilterBar extends StatelessWidget {
  const WallFilterBar({
    required this.model,
    required this.filter,
    required this.activePreset,
    super.key,
  });

  final TimetableDataModel model;
  final ValueNotifier<FilterState> filter;
  final ValueListenable<WallPreset> activePreset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ValueListenableBuilder<WallPreset>(
      valueListenable: activePreset,
      builder: (context, preset, _) => ValueListenableBuilder<FilterState>(
        valueListenable: filter,
        builder: (context, state, _) {
          final chips = <Widget>[
            _FilterChip(
              icon: Icons.person,
              label: _teacherLabel(state, preset),
              active: state.teacherIds.isNotEmpty,
              isHidingAxis: preset == WallPreset.lehrer,
              onTap: () => _openTeacherDialog(context, state),
              onClear: state.teacherIds.isEmpty
                  ? null
                  : () => filter.value =
                      state.copyWith(teacherIds: const {}),
            ),
            _FilterChip(
              icon: Icons.meeting_room_outlined,
              label: _roomLabel(state, preset),
              active: state.roomIds.isNotEmpty,
              isHidingAxis: preset == WallPreset.raeume,
              onTap: () => _openRoomDialog(context, state),
              onClear: state.roomIds.isEmpty
                  ? null
                  : () => filter.value =
                      state.copyWith(roomIds: const {}),
            ),
            _FilterChip(
              icon: Icons.class_outlined,
              label: _klasseLabel(state, preset),
              active: state.klasseIds.isNotEmpty,
              isHidingAxis: preset == WallPreset.klassen,
              onTap: () => _openKlasseDialog(context, state),
              onClear: state.klasseIds.isEmpty
                  ? null
                  : () => filter.value =
                      state.copyWith(klasseIds: const {}),
            ),
          ];
          // Hoist the hiding-axis chip to position 0 so the "what the
          // active preset shows" axis is always visually first. Order
          // is otherwise: teacher, room, klasse (declaration order).
          final hidingIndex = switch (preset) {
            WallPreset.lehrer => 0,
            WallPreset.raeume => 1,
            WallPreset.klassen => 2,
            WallPreset.custom => -1, // hybrid: no single hiding axis
          };
          if (hidingIndex > 0) {
            final hoisted = chips.removeAt(hidingIndex);
            chips.insert(0, hoisted);
          }

          return Material(
            color: scheme.surfaceContainerHighest,
            elevation: 1,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      for (var i = 0; i < chips.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        Expanded(child: chips[i]),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Checkbox(
                        value: state.affectedKlassenOnly,
                        onChanged: (v) => filter.value = state.copyWith(
                          affectedKlassenOnly: v ?? false,
                        ),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize:
                            MaterialTapTargetSize.shrinkWrap,
                      ),
                      Text(
                        'Betroffene Klassen',
                        style: theme.textTheme.labelMedium,
                      ),
                      const Spacer(),
                      if (!state.isEmpty)
                        TextButton.icon(
                          icon: const Icon(Icons.clear_all, size: 16),
                          label: const Text('Alle Filter zurücksetzen'),
                          onPressed: () =>
                              filter.value = const FilterState(),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // ── Labels ──────────────────────────────────────────────────────────────

  String _teacherLabel(FilterState s, WallPreset preset) {
    final hint = preset == WallPreset.lehrer
        ? 'Lehrkräfte anzeigen…'
        : 'Lehrkräfte filtern…';
    if (s.teacherIds.isEmpty) return hint;
    if (s.teacherIds.length == 1) {
      final l = model.lehrerById(s.teacherIds.first);
      return l?.shortName ?? '1 Lehrkraft';
    }
    return '${s.teacherIds.length} Lehrkräfte';
  }

  String _roomLabel(FilterState s, WallPreset preset) {
    final hint =
        preset == WallPreset.raeume ? 'Räume anzeigen…' : 'Räume filtern…';
    if (s.roomIds.isEmpty) return hint;
    if (s.roomIds.length == 1) {
      final r = model.raumById(s.roomIds.first);
      return r?.name ?? '1 Raum';
    }
    return '${s.roomIds.length} Räume';
  }

  String _klasseLabel(FilterState s, WallPreset preset) {
    final hint = preset == WallPreset.klassen
        ? 'Klassen anzeigen…'
        : 'Klassen filtern…';
    if (s.klasseIds.isEmpty) return hint;
    if (s.klasseIds.length == 1) {
      final k = model.klasseFor(s.klasseIds.first).value;
      return k?.name ?? '1 Klasse';
    }
    return '${s.klasseIds.length} Klassen';
  }

  // ── Dialog openers ──────────────────────────────────────────────────────

  Future<void> _openTeacherDialog(
    BuildContext context,
    FilterState state,
  ) async {
    final lehrer = model.lehrerListListenable.value;
    final result = await showMultiSelectDialog<Lehrer>(
      context: context,
      title: 'Lehrkräfte filtern',
      items: lehrer,
      selected: state.teacherIds,
      idOf: (l) => l.id!,
      labelOf: (l) =>
          l.shortName + (l.name.isEmpty ? '' : ' — ${l.vorname} ${l.name}'),
      searchableOf: (l) => '${l.shortName} ${l.vorname} ${l.name}',
      searchHint: 'Lehrkraft suchen…',
      emptyHint: 'Keine Lehrkraft gefunden',
    );
    if (result == null) return;
    filter.value = state.copyWith(teacherIds: result);
  }

  Future<void> _openRoomDialog(BuildContext context, FilterState state) async {
    final raeume = model.raumListListenable.value;
    final result = await showMultiSelectDialog<Raum>(
      context: context,
      title: 'Räume filtern',
      items: raeume,
      selected: state.roomIds,
      idOf: (r) => r.id!,
      labelOf: (r) => r.name,
      searchableOf: (r) => r.name,
      searchHint: 'Raum suchen…',
      emptyHint: 'Kein Raum gefunden',
    );
    if (result == null) return;
    filter.value = state.copyWith(roomIds: result);
  }

  Future<void> _openKlasseDialog(
    BuildContext context,
    FilterState state,
  ) async {
    // Use klasseOrder for stable ordering.
    final order = model.klasseOrder.value;
    final klassen = <Klasse>[
      for (final id in order)
        if (model.klasseFor(id).value != null) model.klasseFor(id).value!,
    ];
    final result = await showMultiSelectDialog<Klasse>(
      context: context,
      title: 'Klassen filtern',
      items: klassen,
      selected: state.klasseIds,
      idOf: (k) => k.id!,
      labelOf: (k) => k.name,
      searchableOf: (k) => k.name,
      searchHint: 'Klasse suchen…',
      emptyHint: 'Keine Klasse gefunden',
    );
    if (result == null) return;
    filter.value = state.copyWith(klasseIds: result);
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    required this.onClear,
    this.isHidingAxis = false,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  /// True when this chip's axis is the *hiding* axis for the active
  /// preset (e.g. the Klassen chip in Klassen-Mode). Marked with a
  /// slightly heavier border + `secondary` tint so the user can tell at
  /// a glance which axis controls column visibility vs. which axes
  /// merely dim non-matching Plättchen.
  final bool isHidingAxis;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bg = active
        ? scheme.primaryContainer
        : isHidingAxis
            ? scheme.secondaryContainer.withValues(alpha: 0.45)
            : scheme.surface;
    final fg = active
        ? scheme.onPrimaryContainer
        : isHidingAxis
            ? scheme.onSecondaryContainer
            : scheme.onSurface;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: active
                  ? scheme.primary
                  : isHidingAxis
                      ? scheme.secondary
                      : scheme.outlineVariant,
              width: active || isHidingAxis ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: fg,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (onClear != null)
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: onClear,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Icon(Icons.close, size: 16, color: fg),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
