import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:path_provider/path_provider.dart';

/// Native: shows a save-location dialog; falls back to documents directory
/// if the platform doesn't support save dialogs (Android/iOS).
Future<void> saveBackupFile(String jsonContent, String suggestedName) async {
  final location = await getSaveLocation(
    suggestedName: suggestedName,
    acceptedTypeGroups: [
      const XTypeGroup(label: 'JSON', extensions: ['json']),
    ],
  );

  String path;
  if (location != null) {
    path = location.path;
  } else {
    // Fallback for mobile (getSaveLocation returns null on Android/iOS)
    final dir = await getApplicationDocumentsDirectory();
    path = '${dir.path}/$suggestedName';
  }

  await File(path).writeAsString(jsonContent);
}

/// Native: shows an open-file dialog and returns the file content.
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
