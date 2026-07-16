import 'package:flutter/material.dart';

/// A full-screen overlay that replaces [WallScreen] while a long-running
/// backup or restore operation is in progress. Shown as the Scaffold body so
/// [WallScreen] is fully unmounted and the TimetableDataModel is not running
/// against stale / mid-migration data.
class BackupRestoreScreen extends StatelessWidget {
  const BackupRestoreScreen({
    super.key,
    required this.title,
    required this.message,
    required this.done,
    required this.total,
    this.error,
  });

  final String title;
  final String message;
  final int done;
  final int total;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hasError = error != null;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Card(
          margin: const EdgeInsets.all(32),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      hasError
                          ? Icons.error_outline
                          : Icons.hourglass_empty_rounded,
                      color: hasError ? colorScheme.error : colorScheme.primary,
                    ),
                    const SizedBox(width: 12),
                    Text(title, style: Theme.of(context).textTheme.titleLarge),
                  ],
                ),
                const SizedBox(height: 24),
                if (hasError) ...[
                  Text(error!, style: TextStyle(color: colorScheme.error)),
                ] else ...[
                  Text(message),
                  const SizedBox(height: 16),
                  if (total > 0)
                    LinearProgressIndicator(
                      value: done / total,
                      minHeight: 8,
                      borderRadius: BorderRadius.circular(4),
                    )
                  else
                    const LinearProgressIndicator(minHeight: 8),
                  const SizedBox(height: 8),
                  if (total > 0)
                    Text(
                      '$done / $total',
                      style: Theme.of(context).textTheme.bodySmall,
                      textAlign: TextAlign.end,
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
