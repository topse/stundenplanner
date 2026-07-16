import 'package:flutter/material.dart';
import 'package:logging/logging.dart';

import '../db/write_conflict.dart';

final _log = Logger('ConflictTolerantSave');

/// Runs an admin-dialog write ([write]) that may lose a revision race with a
/// concurrent editor, keeping the dialog consistent with the database when it
/// does.
///
/// On a 409 conflict (see [isRevisionConflict]) the write is dropped — the
/// dialog's `useView`/`useDoc` StreamBuilder re-delivers the winning doc and the
/// row reconciler resets the affected fields, so the screen ends up showing the
/// database's state — and a SnackBar tells the user their edit didn't take.
/// Returns `true` iff the write committed.
///
/// Non-conflict errors rethrow: a bad-request / server-error is a genuine fault
/// and must surface rather than be silently swallowed (CLAUDE.md "No Hidden
/// Errors"). Network loss in HTTP mode is handled globally by the
/// `_HttpNetworkGuard`, not here.
///
/// The [context]'s [ScaffoldMessenger] is captured synchronously before the
/// `await`, so this is safe to call after other async gaps — when the screen is
/// already gone the write still completes, just without a SnackBar.
Future<bool> saveToleratingConflict(
  BuildContext context,
  Future<void> Function() write, {
  String message =
      'Nicht gespeichert — wurde zwischenzeitlich von einer anderen '
      'Person geändert.',
}) async {
  final messenger = context.mounted ? ScaffoldMessenger.maybeOf(context) : null;
  try {
    await write();
    return true;
  } catch (e) {
    if (!isRevisionConflict(e)) rethrow;
    _log.info('admin write dropped on revision conflict (benign): $e');
    messenger?.showSnackBar(SnackBar(content: Text(message)));
    return false;
  }
}
