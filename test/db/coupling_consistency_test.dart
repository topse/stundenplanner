import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/models/models.dart';

/// Unit tests for the shared coupling-group validity predicate. A coupling
/// group models the same lesson taught in parallel across *different* classes
/// in the *same* slot, so every member must number ≥2, share one (day, slot),
/// and live in distinct klassen. The predicate is the single source of truth
/// for the SanityChecker, the in-memory integrity check, and the boot repair.
void main() {
  Stunde s(String id, String klasse, int day, int slot, String cg) => Stunde(
        id: id,
        klasseId: klasse,
        day: day,
        slot: slot,
        teacherId: 'l',
        couplingGroupId: cg,
      );

  test('well-formed cross-class same-slot pair is valid', () {
    expect(
      couplingGroupViolation([
        s('a', 'k1', 1, 1, 'cg'),
        s('b', 'k2', 1, 1, 'cg'),
      ]),
      isNull,
    );
  });

  test('N-way same-slot group across distinct klassen is valid', () {
    expect(
      couplingGroupViolation([
        s('a', 'k1', 2, 3, 'cg'),
        s('b', 'k2', 2, 3, 'cg'),
        s('c', 'k3', 2, 3, 'cg'),
      ]),
      isNull,
    );
  });

  test('single-member group is invalid (size)', () {
    final v = couplingGroupViolation([s('a', 'k1', 1, 1, 'cg')]);
    expect(v, isNotNull);
    expect(v, startsWith('size'));
  });

  test('members at different slots are invalid (slot)', () {
    final v = couplingGroupViolation([
      s('a', 'k1', 1, 1, 'cg'),
      s('b', 'k2', 1, 2, 'cg'),
    ]);
    expect(v, isNotNull);
    expect(v, startsWith('slot'));
  });

  test('members on different days are invalid (slot)', () {
    final v = couplingGroupViolation([
      s('a', 'k1', 1, 1, 'cg'),
      s('b', 'k2', 2, 1, 'cg'),
    ]);
    expect(v, isNotNull);
    expect(v, startsWith('slot'));
  });

  test('two members in the same klasse are invalid (klasse)', () {
    final v = couplingGroupViolation([
      s('a', 'k1', 1, 1, 'cg'),
      s('b', 'k1', 1, 1, 'cg'),
    ]);
    expect(v, isNotNull);
    expect(v, startsWith('klasse'));
  });
}
