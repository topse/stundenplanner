import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';

/// Driver for the GUI walk-through ([integration_test/plan_flow_test.dart]).
/// Writes each `binding.takeScreenshot(name)` to `build/screenshots/<name>.png`
/// so the run produces real, viewable frames of the app.
Future<void> main() async {
  await integrationDriver(
    onScreenshot: (String name, List<int> bytes, [Map<String, Object?>? args]) async {
      final file = File('build/screenshots/$name.png');
      await file.create(recursive: true);
      await file.writeAsBytes(bytes);
      return true;
    },
  );
}
