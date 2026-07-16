import 'package:dart_couch/dart_couch.dart';

/// True when [error] is a CouchDB 409 conflict — a write that lost a revision
/// race.
///
/// In multi-user mode this happens whenever another planner, another device of
/// the same user, or our own not-yet-replicated write changed the same doc
/// first. It is **expected and benign**: project policy ranks data consistency
/// above a single dropped local edit (see CLAUDE.md ⚑), and the continuous
/// changes feed re-delivers the winning revision so every reactive view (the
/// admin `useView`/`useDoc` StreamBuilders, the wall's `_processBatch`) re-syncs
/// to the database on its own. The correct response to a conflict is therefore
/// to drop the local write and let the feed restore consistency — never to keep
/// stale in-memory state.
///
/// Both server impls raise the same type here, so a single predicate covers
/// offline-first and direct-HTTP boots: the HTTP path throws
/// `CouchDbException.fromResponse` with a 409 status, and the offline-first
/// local replica throws `CouchDbException.conflictPut` once replication has
/// pulled in a newer revision than the one being written.
bool isRevisionConflict(Object error) =>
    error is CouchDbException &&
    error.statusCode == CouchDbStatusCodes.conflict;
