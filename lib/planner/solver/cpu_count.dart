/// Logical-CPU count, resolved per platform via a conditional import so this
/// stays web-safe (no `dart:io`). The [cpu_count_io.dart](cpu_count_io.dart)
/// variant returns the real `Platform.numberOfProcessors` on native; this
/// default is used on web, where there are no real threads (the solver runs a
/// single sequential portfolio there).
int get availableProcessors => 1;
