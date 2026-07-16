import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:web/web.dart' as web;

/// Web: triggers a browser download — no save-path dialog.
Future<void> saveBackupFile(String jsonContent, String suggestedName) async {
  final bytes = Uint8List.fromList(utf8.encode(jsonContent));
  final blob = web.Blob(
    [bytes.toJS as JSAny].toJS,
    web.BlobPropertyBag(type: 'application/json'),
  );
  final url = web.URL.createObjectURL(blob);
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..download = suggestedName;
  web.document.body!.appendChild(anchor);
  anchor.click();
  anchor.remove();
  web.URL.revokeObjectURL(url);
}

/// Web: opens the browser's native file picker and returns the file content.
/// Returns null if the user cancels.
Future<String?> pickAndReadBackupFile() async {
  const typeGroup = XTypeGroup(
    label: 'JSON backup',
    extensions: ['json'],
    mimeTypes: ['application/json'],
  );
  final file = await openFile(acceptedTypeGroups: [typeGroup]);
  if (file == null) return null;
  return await file.readAsString();
}
