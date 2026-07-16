// Conditional import: uses dart:html on web, dart:io on native.
export 'backup_file_io_web.dart'
    if (dart.library.io) 'backup_file_io_native.dart';
