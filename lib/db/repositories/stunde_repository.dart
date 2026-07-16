import 'package:dart_couch/dart_couch.dart';
import 'package:uuid/uuid.dart';

import '../../models/models.dart';
import '../view_keys.dart';

class StundeRepository {
  StundeRepository(this._db);

  final DartCouchDb _db;
  static const _uuid = Uuid();

  Stream<List<Stunde>> watchByKlasse(String klasseId) {
    final range = stundenByKlasseRange(klasseId);
    return _db
        .useView(
          'stundenplanner/stundenByKlasse',
          startkey: range.startkey,
          endkey: range.endkey,
          includeDocs: true,
        )
        .map(_docsFromView);
  }

  Stream<List<Stunde>> watchAll() => _db
      .useView('stundenplanner/stundenByKlasse', includeDocs: true)
      .map(_docsFromView);

  Future<Stunde> assign({
    required String klasseId,
    required int day,
    required int slot,
    required String teacherId,
    String? fachId,
  }) async {
    final fresh = Stunde(
      id: _uuid.v4(),
      klasseId: klasseId,
      day: day,
      slot: slot,
      teacherId: teacherId,
      fachId: fachId,
    );
    return (await _db.put(fresh)) as Stunde;
  }

  /// Move a Stunde to a new cell. If the Stunde is part of a coupling group,
  /// all members of the group are shifted by the same `(Δday, Δslot)`; the
  /// class assignment on coupled Stunden is never changed.
  Future<List<Stunde>> move(
    Stunde stunde, {
    required String toKlasseId,
    required int toDay,
    required int toSlot,
  }) async {
    if (stunde.couplingGroupId != null) {
      if (toKlasseId != stunde.klasseId) {
        throw StateError(
          'Coupled Stunden cannot change class; uncouple first.',
        );
      }
      final deltaDay = toDay - stunde.day;
      final deltaSlot = toSlot - stunde.slot;
      final members = await _loadCouplingMembers(stunde.couplingGroupId!);
      final results = <Stunde>[];
      for (final member in members) {
        final next = member.copyWith(
          day: member.day + deltaDay,
          slot: member.slot + deltaSlot,
        );
        results.add((await _db.put(next)) as Stunde);
      }
      return results;
    }
    final updated = stunde.copyWith(
      klasseId: toKlasseId,
      day: toDay,
      slot: toSlot,
    );
    return [(await _db.put(updated)) as Stunde];
  }

  Future<Stunde> copy(
    Stunde stunde, {
    required String toKlasseId,
    required int toDay,
    required int toSlot,
  }) async {
    final fresh = Stunde(
      id: _uuid.v4(),
      klasseId: toKlasseId,
      day: toDay,
      slot: toSlot,
      teacherId: stunde.teacherId,
      fachId: stunde.fachId,
    );
    return (await _db.put(fresh)) as Stunde;
  }

  Future<void> delete(Stunde stunde) async {
    if (stunde.id == null || stunde.rev == null) return;
    await _db.remove(stunde.id!, stunde.rev!);
  }

  Future<Stunde> changeFach(Stunde stunde, String? fachId) async =>
      (await _db.put(stunde.copyWith(fachId: fachId))) as Stunde;

  Future<Stunde> changeRaum(Stunde stunde, String? raumId) async =>
      (await _db.put(stunde.copyWith(raumId: raumId))) as Stunde;

  Future<List<Stunde>> couple(List<Stunde> stunden) async {
    if (stunden.length < 2) {
      throw ArgumentError('Coupling requires at least two Stunden.');
    }
    final groupId = _uuid.v4();
    final results = <Stunde>[];
    for (final s in stunden) {
      final next = s.copyWith(couplingGroupId: groupId);
      results.add((await _db.put(next)) as Stunde);
    }
    return results;
  }

  Future<List<Stunde>> uncouple(Stunde stunde) async {
    if (stunde.couplingGroupId == null) return const [];
    final members = await _loadCouplingMembers(stunde.couplingGroupId!);
    final results = <Stunde>[];
    for (final member in members) {
      final next = member.copyWith(couplingGroupId: null);
      results.add((await _db.put(next)) as Stunde);
    }
    return results;
  }

  /// Count of Stunden currently scheduled on [day]. Used by the settings
  /// screen before disabling Saturday: turning it off while Stunden exist on
  /// day 6 would push them out of range and crash the SanityChecker.
  Future<int> countOnDay(int day) async {
    final result = await _db.query('stundenplanner/stundenByKlasse');
    if (result == null) return 0;
    var count = 0;
    for (final row in result.rows) {
      final key = row.key;
      if (key is List && key.length >= 2 && key[1] == day) count++;
    }
    return count;
  }

  /// Count of Stunden currently scheduled on a slot strictly greater than
  /// [maxSlot]. Used by the settings screen before shrinking slotsPerDay.
  Future<int> countBeyondSlot(int maxSlot) async {
    final result = await _db.query('stundenplanner/stundenByKlasse');
    if (result == null) return 0;
    var count = 0;
    for (final row in result.rows) {
      final key = row.key;
      if (key is List && key.length >= 3) {
        final slot = key[2];
        if (slot is int && slot > maxSlot) count++;
      }
    }
    return count;
  }

  /// One-shot lookup: returns the Klasse-IDs where `teacherId` is already
  /// booked in cell `(day, slot)` — red-tint signal for the picker.
  Future<List<String>> conflictsAt({
    required String teacherId,
    required int day,
    required int slot,
  }) async {
    final result = await _db.query(
      'stundenplanner/stundenByTeacherSlot',
      key: stundenByTeacherSlotKey(teacherId, day, slot),
    );
    if (result == null) return const [];
    return [
      for (final row in result.rows)
        if (row.value is String) row.value as String,
    ];
  }

  /// Reactive stream of every teacher/slot where the teacher is booked in
  /// more than one class — "red outline + glow" source for the wall.
  Stream<List<StundeConflict>> watchConflicts() => _db
      .useView('stundenplanner/stundenByTeacherSlot')
      .map(_conflictsFromView);

  Future<List<Stunde>> _loadCouplingMembers(String groupId) async {
    final result = await _db.query(
      'stundenplanner/stundenByCouplingGroup',
      key: encodeKey(groupId),
      includeDocs: true,
    );
    if (result == null) return const [];
    return [
      for (final row in result.rows)
        if (row.doc is Stunde) row.doc as Stunde,
    ];
  }

  static List<Stunde> _docsFromView(ViewResult? result) {
    if (result == null) return const [];
    return [
      for (final row in result.rows)
        if (row.doc is Stunde) row.doc as Stunde,
    ];
  }

  /// Group rows by `[teacherId, day, slot]` and keep the ones with > 1 hit.
  /// Exposed for unit tests.
  static List<StundeConflict> _conflictsFromView(ViewResult? result) {
    if (result == null) return const [];
    final buckets = <String, List<_ConflictRow>>{};
    for (final row in result.rows) {
      final key = row.key;
      if (key is! List || key.length != 3) continue;
      final teacherId = key[0];
      final day = key[1];
      final slot = key[2];
      if (teacherId is! String || day is! int || slot is! int) continue;
      final bucketKey = '$teacherId|$day|$slot';
      final klasseId = row.value is String ? row.value as String : null;
      buckets
          .putIfAbsent(bucketKey, () => <_ConflictRow>[])
          .add(_ConflictRow(teacherId, day, slot, klasseId));
    }
    return [
      for (final rows in buckets.values)
        if (rows.length > 1)
          StundeConflict(
            teacherId: rows.first.teacherId,
            day: rows.first.day,
            slot: rows.first.slot,
            klasseIds: [
              for (final r in rows)
                if (r.klasseId != null) r.klasseId!,
            ],
          ),
    ];
  }

  // exposed purely for tests
  static List<StundeConflict> conflictsFromViewForTest(ViewResult? r) =>
      _conflictsFromView(r);
}

class StundeConflict {
  StundeConflict({
    required this.teacherId,
    required this.day,
    required this.slot,
    required this.klasseIds,
  });

  final String teacherId;
  final int day;
  final int slot;
  final List<String> klasseIds;
}

class _ConflictRow {
  _ConflictRow(this.teacherId, this.day, this.slot, this.klasseId);

  final String teacherId;
  final int day;
  final int slot;
  final String? klasseId;
}
