import 'package:flutter/foundation.dart';

import 'fullscreen_web.dart' if (dart.library.io) 'fullscreen_io.dart' as impl;

/// Cross-platform fullscreen toggle. Desktop uses `window_manager` (the window
/// becomes fullscreen on whichever monitor it currently sits on); web uses the
/// browser Fullscreen API on `document.documentElement`.
class Fullscreen {
  Fullscreen._();

  /// True while the window/page is in fullscreen mode. Driven by platform
  /// callbacks so it stays accurate when the user exits via Esc or the OS
  /// titlebar — not just our own toggle.
  static final ValueNotifier<bool> isOn = ValueNotifier<bool>(false);

  /// Idempotent. Call once from `main()` before `runApp`.
  static Future<void> ensureInitialized() => impl.ensureInitialized(isOn);

  static Future<void> toggle() => impl.toggle(isOn);
}
