part of 'wall_screen.dart';

/// Onboarding placeholder shown when no Klasse exists yet. Centers a big "+"
/// CTA that opens the Klasse-name dialog and seeds the first column. Adds
/// pointer-arrow hints for prerequisites that are also empty (Lehrer admin and
/// the Schuljahr field in Einstellungen) so the user knows where to head next.
/// The arrows point up-right because the AppBar overflow menu (where Lehrer +
/// Einstellungen live) sits in that corner.
class _EmptyWall extends StatelessWidget {
  const _EmptyWall({required this.model, required this.settings});

  final TimetableDataModel model;
  final ProjectSettings settings;

  /// Fallback shown when the current layout has no columns to render but
  /// the wall isn't bootstrapping from scratch (some Klassen exist).
  ///
  /// In a kind-preset (Klassen/Lehrer/Räume) this only happens when the
  /// underlying entity table is empty — the message points the user at
  /// admin. In Custom mode it's the normal starting state; render an
  /// "Add column" CTA wired to [onAddColumn] so the user can curate.
  static Widget noAnchorsInLayout(
    BuildContext context, {
    VoidCallback? onAddColumn,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (onAddColumn != null) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.dashboard_customize_outlined,
                  size: 64,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(height: 16),
                Text(
                  'Eigene Ansicht',
                  style: theme.textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  'Spalten beliebig kombinieren — Klassen, Lehrer und Räume nebeneinander.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: onAddColumn,
                  icon: const Icon(Icons.add),
                  label: const Text('Spalte hinzufügen'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            'Keine Spalten in dieser Auswahl.\n'
            'Über die Toolbar eine andere Ansicht wählen oder über das Menü oben rechts Lehrer/Räume ergänzen.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ValueListenableBuilder<List<Lehrer>>(
      valueListenable: model.lehrerListListenable,
      builder: (context, lehrer, _) {
        final lehrerEmpty = lehrer.isEmpty;
        final schoolYearEmpty = settings.schoolYear.trim().isEmpty;
        return Stack(
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.school_outlined,
                        size: 96,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Willkommen im Stundenplanner',
                        style: theme.textTheme.headlineSmall,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Über das Menü oben rechts → Klassen anlegen, um zu '
                        'beginnen.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 16,
              right: 16,
              child: _AdminPointer(
                lehrerEmpty: lehrerEmpty,
                schoolYearEmpty: schoolYearEmpty,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Top-right hint pointing to the AppBar overflow menu when admin tasks are
/// still pending. Composed of an up-and-right arrow plus a stacked list of
/// short imperatives ("Lehrer anlegen" / "Schuljahr eintragen") so the user
/// can follow the arrow without re-reading the wall.
class _AdminPointer extends StatelessWidget {
  const _AdminPointer({
    required this.lehrerEmpty,
    required this.schoolYearEmpty,
  });

  final bool lehrerEmpty;
  final bool schoolYearEmpty;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      elevation: 1,
      color: scheme.tertiaryContainer,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Erst hier vorbereiten:',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onTertiaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Menu -> Klassen anlegen',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onTertiaryContainer,
                  ),
                ),
                if (lehrerEmpty)
                  Text(
                    'Menu -> Lehrer anlegen',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onTertiaryContainer,
                    ),
                  ),
                if (schoolYearEmpty)
                  Text(
                    'Menu -> Einstellungen (Schuljahr)',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onTertiaryContainer,
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 8),
            Icon(Icons.north_east, color: scheme.onTertiaryContainer, size: 28),
          ],
        ),
      ),
    );
  }
}
