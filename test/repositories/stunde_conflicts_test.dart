import 'package:dart_couch/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/db/repositories/stunde_repository.dart';
import 'package:stundenplanner/models/models.dart';

void main() {
  setUpAll(() {
    DartCouchDb.ensureInitialized();
    initializeMappers();
  });

  ViewResult view(List<ViewEntry> rows) =>
      ViewResult(totalRows: rows.length, offset: 0, rows: rows);

  ViewEntry entry({
    required String teacherId,
    required int day,
    required int slot,
    required String klasseId,
  }) => ViewEntry(
        id: 's-$klasseId-$day-$slot',
        key: [teacherId, day, slot],
        value: klasseId,
      );

  test('no conflicts when each (teacher,day,slot) has at most one row', () {
    final result = view([
      entry(teacherId: 't1', day: 1, slot: 1, klasseId: 'kA'),
      entry(teacherId: 't1', day: 1, slot: 2, klasseId: 'kA'),
      entry(teacherId: 't2', day: 1, slot: 1, klasseId: 'kB'),
    ]);
    final conflicts = StundeRepository.conflictsFromViewForTest(result);
    expect(conflicts, isEmpty);
  });

  test('teacher double-booked across two classes in same slot → conflict', () {
    final result = view([
      entry(teacherId: 't1', day: 2, slot: 3, klasseId: 'kA'),
      entry(teacherId: 't1', day: 2, slot: 3, klasseId: 'kB'),
      entry(teacherId: 't1', day: 2, slot: 4, klasseId: 'kA'),
    ]);
    final conflicts = StundeRepository.conflictsFromViewForTest(result);
    expect(conflicts, hasLength(1));
    expect(conflicts.single.teacherId, equals('t1'));
    expect(conflicts.single.day, equals(2));
    expect(conflicts.single.slot, equals(3));
    expect(conflicts.single.klasseIds, containsAll(['kA', 'kB']));
  });

  test('null view result is handled', () {
    expect(StundeRepository.conflictsFromViewForTest(null), isEmpty);
  });
}
