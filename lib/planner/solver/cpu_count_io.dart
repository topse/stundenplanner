import 'dart:io' show Platform;

/// Native logical-CPU count (desktop / mobile). Selected over
/// [cpu_count.dart](cpu_count.dart) by the conditional import in
/// `plan_solve_isolate.dart` when `dart.library.io` is available.
int get availableProcessors => Platform.numberOfProcessors;
