import 'package:flutter/material.dart';

/// Vertical steel-blue gradient painted behind the entire wall canvas.
///
/// Same ~215° hue in both themes — dark slate values in dark mode, very
/// light slate values in light mode. Used by the WallShell Scaffold *and*
/// by `WallViewport`'s pinned leading column / corner spacer, so the row
/// labels visually merge into the canvas instead of standing out as an
/// opaque rectangle. Keep these in lockstep — if the gradient is ever
/// split per call-site, the leading column will desync the moment one
/// side changes.
LinearGradient wallBackgroundGradient(BuildContext context) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: isDark
        ? const [Color(0xFF25364B), Color(0xFF0C131D)]
        : const [Color(0xFFEAEEF6), Color(0xFFBFCBDD)],
  );
}
