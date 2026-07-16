import 'remote_change.dart';

/// Emitted by [TimetableDataModel.overwrittenRemotely] when a remote write
/// landed on a stunde while it was locked for a local edit.
///
/// The wall surfaces this as a "your edit was overwritten remotely" SnackBar.
class OverwriteEvent {
  const OverwriteEvent({required this.stundeId, required this.kind});

  final String stundeId;
  final ChangeKind kind;
}
