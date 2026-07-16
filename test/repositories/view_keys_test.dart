import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/db/view_keys.dart';

void main() {
  test('encodeKey escapes structured keys as JSON', () {
    expect(encodeKey(['k-1', 0, 0, 0]), equals('["k-1",0,0,0]'));
    expect(encodeKey('plain'), equals('"plain"'));
  });

  test('stundenByKlasseRange emits start/end bracketing the klasse id', () {
    final r = stundenByKlasseRange('k-42');
    expect(r.startkey, equals('["k-42"]'));
    // CouchDB end-sentinel `{}` sorts after anything else.
    expect(r.endkey, equals('["k-42",{}]'));
  });

  test('stundenByTeacherSlotKey is a three-element array', () {
    expect(
      stundenByTeacherSlotKey('t-1', 3, 4),
      equals('["t-1",3,4]'),
    );
  });
}
