import 'dart:async';

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter/material.dart' show ThemeMode, VoidCallback, Widget;

/// App-level bus for transient, user-visible messages (SnackBars, toasts) and
/// hard reset-to-login signals.
///
/// Registered as a `di` singleton; producers call [show], consumers listen to
/// [messages]. A broadcast stream is used instead of a `ValueNotifier<String?>`
/// so identical consecutive messages aren't collapsed.
class AppEvents {
  final StreamController<String> _ctrl = StreamController<String>.broadcast();

  /// Bumped whenever the app must drop back to the Schuljahr selection
  /// screen — e.g. after a fatal HTTP network loss in [`_HttpNetworkGuard`].
  /// Listeners reset any "selected db" state they hold.
  final DcValueNotifier<int> forceLogout = DcValueNotifier<int>(0);

  /// Current MaterialApp theme mode. Defaults to dark; toggled from the
  /// WallShell 3-dot menu. In-memory only.
  final DcValueNotifier<ThemeMode> themeMode = DcValueNotifier<ThemeMode>(
    ThemeMode.dark,
  );

  /// Portal slot: the wall toolbar widget published by `_WallBody` so
  /// `WallShell.AppBar.actions` can render it next to the 3-dot menu
  /// without having to lift every toolbar state notifier up to WallShell.
  /// `null` when no wall is mounted (e.g. on the Schuljahr selection
  /// screen). `_WallBody` registers in initState and clears in dispose.
  final DcValueNotifier<Widget?> wallAppBarToolbar = DcValueNotifier<Widget?>(
    null,
  );

  /// Portal slot: a callback published by `_WallBody` that opens the Pre-Plan
  /// (Vorplanung) matrix dialog. The WallShell 3-dot menu invokes it so the
  /// admin matrix lives in the overflow menu (where other admin screens are)
  /// while still being opened in the wall's context (it needs the wall's
  /// `PreplanModel` + drag session). `null` when no wall is mounted.
  final DcValueNotifier<VoidCallback?> openPreplanMatrix =
      DcValueNotifier<VoidCallback?>(null);

  /// Portal slot: a callback published by `_WallBody` that opens the KI-Planer
  /// sidebar. The AppBar toolbar toggles the sidebar directly; this portal is
  /// for callers *outside* the wall subtree — today the Plättchen context
  /// menu's rule-from-gesture hand-off (see [plannerRulePrefill]). `null` when
  /// no wall is mounted.
  final DcValueNotifier<VoidCallback?> openPlanGenerator =
      DcValueNotifier<VoidCallback?>(null);

  /// Portal slot: a callback published by `_WallBody` that opens the "Plan
  /// leeren" dialog (pick klassen → delete their placed stunden, undoable).
  /// The WallShell 3-dot menu invokes it; the dialog needs the wall's
  /// `TimetableDataModel`, so it lives in the wall's context. `null` when no
  /// wall is mounted.
  final DcValueNotifier<VoidCallback?> openClearPlan =
      DcValueNotifier<VoidCallback?>(null);

  /// Rule-from-gesture hand-off (plan.md Item 3): the Plättchen context menu
  /// publishes a prefilled German rule sentence here (then opens the Planer
  /// sidebar via [openPlanGenerator]); the sidebar consumes it into its chat
  /// field with the "Regel" intent and resets the value to `null`. The rule
  /// still runs through the normal translate + confirm path — this is only a
  /// text prefill, never a direct spec write (trust boundary).
  final DcValueNotifier<String?> plannerRulePrefill =
      DcValueNotifier<String?>(null);

  Stream<String> get messages => _ctrl.stream;

  void show(String msg) {
    if (_ctrl.isClosed) return;
    _ctrl.add(msg);
  }

  /// Bumps [forceLogout]; gate widgets observe this and reset to the
  /// selection screen.
  void requestForceLogout() {
    forceLogout.value = forceLogout.value + 1;
  }

  void dispose() {
    _ctrl.close();
    forceLogout.dispose();
    themeMode.dispose();
    wallAppBarToolbar.dispose();
    openPreplanMatrix.dispose();
    openPlanGenerator.dispose();
    openClearPlan.dispose();
    plannerRulePrefill.dispose();
  }
}
