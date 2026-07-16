import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/screens/admin/lehrer_screen.dart';

void main() {
  group('generateShortName', () {
    test('no collision → first up-to-5 letters of the Nachname', () {
      expect(
        generateShortName(nachname: 'Müller', vorname: 'Anna', existing: {}),
        'MÜLLE',
      );
      expect(
        generateShortName(nachname: 'Ho', vorname: 'Bea', existing: {}),
        'HO',
      );
    });

    test('collision → fold in the Vorname (swap Nachname tail for Vorname head)',
        () {
      expect(
        generateShortName(
            nachname: 'Müller', vorname: 'Anna', existing: {'MÜLLE'}),
        'MÜLLA',
      );
      expect(
        generateShortName(
            nachname: 'Müller', vorname: 'Anna', existing: {'MÜLLE', 'MÜLLA'}),
        'MÜLAN',
      );
    });

    test('short Nachname collision still folds in the Vorname', () {
      expect(
        generateShortName(nachname: 'Ho', vorname: 'Bea', existing: {'HO'}),
        'HB',
      );
    });

    test('Vorname exhausted/empty → number as the last letter', () {
      // Empty Vorname: no letters to fold, straight to numbers.
      expect(
        generateShortName(nachname: 'Müller', vorname: '', existing: {'MÜLLE'}),
        'MÜLL2',
      );
      // Every letter variant taken → numbers.
      expect(
        generateShortName(
            nachname: 'Ho', vorname: 'B', existing: {'HO', 'HB'}),
        'H2',
      );
    });

    test('existing set is matched case-insensitively', () {
      expect(
        generateShortName(
            nachname: 'Müller', vorname: 'Anna', existing: {'mülle'}),
        'MÜLLA',
      );
    });

    test('empty/letterless Nachname → empty string', () {
      expect(generateShortName(nachname: '', vorname: 'Anna', existing: {}), '');
      expect(
        generateShortName(nachname: '123', vorname: 'Anna', existing: {}),
        '',
      );
    });

    test('always terminates with a distinct value under heavy collision', () {
      // Ten teachers, identical Nachname, distinct Vornamen — every result must
      // be unique (the whole point of the generator).
      final vornamen = [
        'Anna', 'Bea', 'Cara', 'Dora', 'Emil',
        'Finn', 'Gina', 'Hans', 'Ida', 'Jens',
      ];
      final taken = <String>{};
      for (final v in vornamen) {
        final s = generateShortName(
            nachname: 'Müller', vorname: v, existing: taken);
        expect(s, isNotEmpty);
        expect(taken.contains(s), isFalse, reason: 'duplicate for $v: $s');
        taken.add(s);
      }
      expect(taken.length, vornamen.length);
    });
  });
}
