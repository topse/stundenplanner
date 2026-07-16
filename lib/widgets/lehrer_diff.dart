import 'package:flutter/material.dart';

import '../models/models.dart';

/// Computes the weekly-hour balance string for [l] and an optional colour.
///
/// `diff = stundeCount - l.weeklyHours`. When [Lehrer.weeklyHours] is `0`
/// the target is unknown, so the value is wrapped in `?? … ??` and rendered
/// neutral. Otherwise an over-allocation (`diff > 0`) is red and a balanced /
/// under-allocation is green — mirroring the Lehrer-sidebar's Δ column so the
/// teacher pickers speak the same language.
(String, Color?) lehrerStundenDiffDisplay(
  Lehrer l,
  double stundeCount,
  ColorScheme scheme,
) {
  final target = l.weeklyHours;
  final diff = stundeCount - target;
  if (target == 0.0) {
    final n = diff.abs() % 1 == 0
        ? diff.toInt().abs().toString()
        : diff.abs().toStringAsFixed(1);
    final signedN = diff < 0 ? '-$n' : '+$n';
    return ('?? $signedN ??', scheme.onSurfaceVariant);
  }
  final sign = diff > 0 ? '+' : '';
  final formatted = diff % 1 == 0
      ? '$sign${diff.toInt()}'
      : '$sign${diff.toStringAsFixed(1)}';
  final color = diff > 0 ? Colors.red.shade700 : Colors.green.shade700;
  return (formatted, color);
}

/// Renders the weekly-hour balance (Stundendifferenz) for [lehrer] as coloured
/// text. Shared between the Lehrer sidebar's Δ column and the teacher pickers
/// so the plus/minus display stays identical everywhere. Pass [baseStyle] to
/// match the surrounding typography; the colour is always applied on top.
class StundenDiffBadge extends StatelessWidget {
  const StundenDiffBadge({
    required this.lehrer,
    required this.stundeCount,
    this.baseStyle,
    super.key,
  });

  final Lehrer lehrer;
  final double stundeCount;
  final TextStyle? baseStyle;

  @override
  Widget build(BuildContext context) {
    final (text, color) = lehrerStundenDiffDisplay(
      lehrer,
      stundeCount,
      Theme.of(context).colorScheme,
    );
    return Text(
      text,
      textAlign: TextAlign.center,
      style: (baseStyle ?? const TextStyle()).copyWith(
        color: color,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}
