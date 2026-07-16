import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../utils/fullscreen.dart';
import '../wall/column_anchor.dart';

/// Wall toolbar — rendered inline in the WallShell AppBar's `actions`
/// slot, immediately to the left of the 3-dot overflow menu.
///
/// The "sticky" notifiers are user-set via taps; the "effective" notifiers
/// reflect `sticky || keyboardHeld` and drive the active visual state. Tapping
/// flips sticky; holding the keyboard modifier briefly lights up the matching
/// button (effective is true while held, regardless of sticky).
class WallToolbar extends StatelessWidget {
  const WallToolbar({
    required this.canUndo,
    required this.canRedo,
    required this.onUndo,
    required this.onRedo,
    required this.layout,
    required this.activePreset,
    required this.onKlassenPreset,
    required this.onLehrerPreset,
    required this.onRaumPreset,
    required this.onCustomPreset,
    required this.copySticky,
    required this.copyEffective,
    required this.expandSticky,
    required this.expandEffective,
    required this.shiftSticky,
    required this.shiftEffective,
    required this.conflictMode,
    required this.lockMode,
    required this.sidebarVisible,
    required this.plannerVisible,
    required this.attributesVisible,
    required this.filterPanelVisible,
    required this.filterActive,
    super.key,
  });

  /// Undo/redo availability — drive the enabled state of the two leading
  /// buttons. The model exposes these from its `WallHistory`.
  final ValueListenable<bool> canUndo;
  final ValueListenable<bool> canRedo;
  final VoidCallback onUndo;
  final VoidCallback onRedo;

  /// Authoritative wall column list. Used for compatibility / debugging
  /// — the "which button is active" highlight reads [activePreset]
  /// directly so a Custom layout that happens to be all-klasse doesn't
  /// silently light up the Klassen button.
  final ValueListenable<List<ColumnAnchor>> layout;

  /// Which toolbar button is currently active. Drives the highlight.
  final ValueListenable<WallPreset> activePreset;

  /// Invoked when the user taps the Klassen-preset button — wall_screen
  /// supplies a callback that replaces `_layout` with
  /// `model.allKlasseAnchors()`.
  final VoidCallback onKlassenPreset;
  final VoidCallback onLehrerPreset;
  final VoidCallback onRaumPreset;

  /// Phase 5: load the user's curated mixed-kind layout. Empty layout →
  /// the wall renders an empty-state CTA that opens the column picker.
  final VoidCallback onCustomPreset;

  final ValueNotifier<bool> copySticky;
  final ValueListenable<bool> copyEffective;

  final ValueNotifier<bool> expandSticky;
  final ValueListenable<bool> expandEffective;

  /// When active, tapping a Plättchen toggles its selection instead of
  /// opening the context menu. Corresponds to holding Shift on desktop.
  final ValueNotifier<bool> shiftSticky;
  final ValueListenable<bool> shiftEffective;

  /// When active, a short tap on a Plättchen flashes its cross-class
  /// conflict partners (the touch-input equivalent of the mouse-hover
  /// partner flash) instead of opening the context menu. Pure mode toggle
  /// — no keyboard modifier, since it exists for touchscreens that can't
  /// hover.
  final ValueNotifier<bool> conflictMode;

  /// "Fixieren"-Modus: when active, a short tap on a Plättchen (mouse and
  /// touch) toggles its `Stunde.fixed` planner lock, and the lock badges are
  /// forced visible on the wall. Pure mode toggle, no keyboard modifier.
  final ValueNotifier<bool> lockMode;

  /// Toggles the Lehrer sidebar panel on the right.
  final ValueNotifier<bool> sidebarVisible;

  /// Toggles the KI-Planer sidebar (the rightmost panel). Lives here — not in
  /// the 3-dot menu — so opening/closing the planner is one tap, symmetric
  /// with the Lehrer sidebar toggle.
  final ValueNotifier<bool> plannerVisible;

  /// Toggles the attribute badges in the bottom-left corner of every
  /// Plättchen. Defaults on; tapping the toolbar icon hides them so the
  /// wall reads cleaner when attributes aren't relevant to the current task.
  final ValueNotifier<bool> attributesVisible;

  /// Toggles the filter panel pinned above the wall. The button lights up
  /// when the panel is open OR when a filter is currently active
  /// ([filterActive]) — the second case ensures the user always notices
  /// that filters are in effect, even after closing the panel.
  final ValueNotifier<bool> filterPanelVisible;

  /// True when at least one filter axis (teachers, rooms, klassen) holds
  /// items. Drives the active-state visual on the filter toolbar button
  /// independently of whether the panel is open.
  final ValueListenable<bool> filterActive;

  @override
  Widget build(BuildContext context) {
    // Rendered inline in AppBar.actions — no outer Material / elevation,
    // no horizontal padding (the AppBar already provides its own spacing
    // around actions). Just the row of buttons, separators included.
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: _buildToolbarButtons(context),
    );
  }

  List<Widget> _buildToolbarButtons(BuildContext context) {
    return [
      ValueListenableBuilder<bool>(
        valueListenable: canUndo,
        builder: (context, can, _) => _ToolbarButton(
          icon: Icons.undo,
          tooltip: 'Rückgängig · Strg+Z',
          active: false,
          enabled: can,
          onTap: onUndo,
        ),
      ),
      ValueListenableBuilder<bool>(
        valueListenable: canRedo,
        builder: (context, can, _) => _ToolbarButton(
          icon: Icons.redo,
          tooltip: 'Wiederholen · Strg+Umschalt+Z',
          active: false,
          enabled: can,
          onTap: onRedo,
        ),
      ),
      const SizedBox(width: 8),
      const _Separator(),
      const SizedBox(width: 8),
      ValueListenableBuilder<WallPreset>(
        valueListenable: activePreset,
        builder: (context, preset, _) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ToolbarButton(
                icon: Icons.school_outlined,
                tooltip: 'Klassen-Ansicht',
                active: preset == WallPreset.klassen,
                onTap: onKlassenPreset,
              ),
              _ToolbarButton(
                icon: Icons.person_outline,
                tooltip: 'Lehrer-Ansicht',
                active: preset == WallPreset.lehrer,
                onTap: onLehrerPreset,
              ),
              _ToolbarButton(
                icon: Icons.meeting_room_outlined,
                tooltip: 'Räume-Ansicht',
                active: preset == WallPreset.raeume,
                onTap: onRaumPreset,
              ),
              _ToolbarButton(
                icon: Icons.dashboard_customize_outlined,
                tooltip: 'Eigene Ansicht',
                active: preset == WallPreset.custom,
                onTap: onCustomPreset,
              ),
            ],
          );
        },
      ),
      const SizedBox(width: 8),
      const _Separator(),
      const SizedBox(width: 8),
      ValueListenableBuilder<bool>(
        valueListenable: copyEffective,
        builder: (context, copy, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ToolbarButton(
              icon: Icons.open_with,
              tooltip: 'Bewegen',
              active: !copy,
              onTap: () => copySticky.value = false,
            ),
            _ToolbarButton(
              icon: Icons.content_copy,
              tooltip: 'Kopieren · Strg gedrückt halten',
              active: copy,
              onTap: () => copySticky.value = true,
            ),
          ],
        ),
      ),
      const SizedBox(width: 8),
      const _Separator(),
      const SizedBox(width: 8),
      ValueListenableBuilder<bool>(
        valueListenable: conflictMode,
        builder: (context, on, _) => _ToolbarButton(
          icon: Icons.report_problem_outlined,
          tooltip: 'Konflikt-Modus · Tippen hebt Konfliktpartner hervor',
          active: on,
          onTap: () => conflictMode.value = !conflictMode.value,
        ),
      ),
      ValueListenableBuilder<bool>(
        valueListenable: lockMode,
        builder: (context, on, _) => _ToolbarButton(
          icon: on ? Icons.lock : Icons.lock_outline,
          tooltip: 'Fixieren-Modus · Tippen fixiert Stunden für den Planer',
          active: on,
          onTap: () => lockMode.value = !lockMode.value,
        ),
      ),
      const SizedBox(width: 8),
      const _Separator(),
      const SizedBox(width: 8),
      ValueListenableBuilder<bool>(
        valueListenable: shiftEffective,
        builder: (context, shift, _) => _ToolbarButton(
          icon: Icons.checklist,
          tooltip: 'Auswählen · Shift gedrückt halten',
          active: shift,
          onTap: () => shiftSticky.value = !shiftSticky.value,
        ),
      ),
      const SizedBox(width: 8),
      const _Separator(),
      const SizedBox(width: 8),
      ValueListenableBuilder<bool>(
        valueListenable: expandEffective,
        builder: (context, expanded, _) => _ToolbarButton(
          icon: Icons.unfold_more,
          tooltip: 'Paare öffnen / Kopplung einzeln ziehen · Leertaste',
          active: expanded,
          onTap: () => expandSticky.value = !expandSticky.value,
        ),
      ),
      const SizedBox(width: 8),
      const _Separator(),
      const SizedBox(width: 8),
      ValueListenableBuilder<bool>(
        valueListenable: sidebarVisible,
        builder: (context, visible, _) => _ToolbarButton(
          icon: Icons.people,
          tooltip: 'Lehrkräfte-Seitenleiste',
          active: visible,
          onTap: () =>
              sidebarVisible.value = !sidebarVisible.value,
        ),
      ),
      const SizedBox(width: 8),
      const _Separator(),
      const SizedBox(width: 8),
      ValueListenableBuilder<bool>(
        valueListenable: filterPanelVisible,
        builder: (context, panelOpen, _) {
          return ValueListenableBuilder<bool>(
            valueListenable: filterActive,
            builder: (context, active, _) => _ToolbarButton(
              icon: Icons.filter_alt_outlined,
              tooltip: 'Suchen und filtern',
              active: panelOpen || active,
              onTap: () => filterPanelVisible.value =
                  !filterPanelVisible.value,
            ),
          );
        },
      ),
      const SizedBox(width: 8),
      const _Separator(),
      const SizedBox(width: 8),
      ValueListenableBuilder<bool>(
        valueListenable: plannerVisible,
        builder: (context, visible, _) => _ToolbarButton(
          icon: Icons.auto_awesome,
          tooltip: 'KI-Planer',
          active: visible,
          onTap: () => plannerVisible.value = !plannerVisible.value,
        ),
      ),
      const SizedBox(width: 8),
      const _Separator(),
      const SizedBox(width: 8),
      ValueListenableBuilder<bool>(
        valueListenable: Fullscreen.isOn,
        builder: (context, on, _) => _ToolbarButton(
          icon: on ? Icons.fullscreen_exit : Icons.fullscreen,
          tooltip: on ? 'Vollbild beenden' : 'Vollbild',
          active: on,
          onTap: Fullscreen.toggle,
        ),
      ),
    ];
  }
}

class _ToolbarButton extends StatelessWidget {
  const _ToolbarButton({
    required this.icon,
    required this.tooltip,
    required this.active,
    required this.onTap,
    this.enabled = true,
  });

  final IconData icon;
  final String tooltip;
  final bool active;
  final VoidCallback onTap;

  /// When false the button is greyed out and taps are ignored — used for the
  /// undo/redo buttons when their stack is empty.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = active ? scheme.primary : Colors.transparent;
    final fg = !enabled
        ? scheme.onSurface.withValues(alpha: 0.30)
        : (active ? scheme.onPrimary : scheme.onSurface);
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: enabled ? onTap : null,
          child: SizedBox(
            width: 35,
            height: 35,
            child: Icon(icon, size: 20, color: fg),
          ),
        ),
      ),
    );
  }
}

class _Separator extends StatelessWidget {
  const _Separator();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 24,
      color: Theme.of(context).colorScheme.outlineVariant,
    );
  }
}
