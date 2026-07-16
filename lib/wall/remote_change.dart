import 'cell_key.dart';

enum ChangeKind { upserted, deleted }

/// Emitted when a remote-origin change affects a cell.
///
/// Widgets subscribe to [TimetableDataModel.remoteChanges] and drive a short
/// blink animation for the matching cell. [stundeId] is set for stunde
/// upserts/deletes (null for klasse/lehrer/fach fan-outs) so consumers that
/// track specific docs — e.g. the plan-preview auto-cancel — can match on id
/// as well as on cell.
class RemoteChange {
  const RemoteChange({required this.cell, required this.kind, this.stundeId});

  final CellKey cell;
  final ChangeKind kind;
  final String? stundeId;
}
