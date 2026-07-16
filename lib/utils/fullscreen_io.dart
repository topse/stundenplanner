import 'package:flutter/foundation.dart';
import 'package:window_manager/window_manager.dart';

class _Listener with WindowListener {
  _Listener(this.notifier);
  final ValueNotifier<bool> notifier;

  @override
  void onWindowEnterFullScreen() => notifier.value = true;

  @override
  void onWindowLeaveFullScreen() => notifier.value = false;
}

_Listener? _listener;

Future<void> ensureInitialized(ValueNotifier<bool> notifier) async {
  if (_listener != null) return;
  await windowManager.ensureInitialized();
  notifier.value = await windowManager.isFullScreen();
  _listener = _Listener(notifier);
  windowManager.addListener(_listener!);
}

Future<void> toggle(ValueNotifier<bool> notifier) async {
  final on = await windowManager.isFullScreen();
  await windowManager.setFullScreen(!on);
}
