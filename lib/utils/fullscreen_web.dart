import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

bool _initialized = false;

Future<void> ensureInitialized(ValueNotifier<bool> notifier) async {
  if (_initialized) return;
  _initialized = true;
  notifier.value = web.document.fullscreenElement != null;
  web.document.addEventListener(
    'fullscreenchange',
    ((web.Event _) {
      notifier.value = web.document.fullscreenElement != null;
    }).toJS,
  );
}

Future<void> toggle(ValueNotifier<bool> notifier) async {
  if (web.document.fullscreenElement != null) {
    await web.document.exitFullscreen().toDart;
  } else {
    final el = web.document.documentElement;
    if (el == null) return;
    await el.requestFullscreen().toDart;
  }
}
