import 'dart:convert';

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/planner/default_plan_constraints.dart';
import 'package:stundenplanner/planner/llm/constraint_spec.dart';

void main() {
  setUpAll(() {
    DartCouchDb.ensureInitialized();
    initializeMappers();
  });

  group('ProjectSettings', () {
    test('round-trips via JSON', () {
      final original = ProjectSettings(
        schoolYear: '2026/27',
        includeSaturday: true,
        slotsPerDay: 9,
      );
      final decoded = CouchDocumentBase.fromJson(original.toJson());
      expect(decoded, isA<ProjectSettings>());
      final ps = decoded as ProjectSettings;
      expect(ps.id, equals(ProjectSettings.singletonId));
      expect(ps.schoolYear, equals('2026/27'));
      expect(ps.includeSaturday, isTrue);
      expect(ps.slotsPerDay, equals(9));
    });

    test('defaults', () {
      final p = ProjectSettings(schoolYear: '2027/28');
      expect(p.includeSaturday, isFalse);
      expect(p.slotsPerDay, equals(8));
      expect(p.id, equals('projectSettings'));
    });
  });

  test('Fach round-trips', () {
    final f = Fach(id: 'f-1', name: 'Elektrotechnik', shortName: 'E');
    final back = CouchDocumentBase.fromJson(f.toJson()) as Fach;
    expect(back.id, equals('f-1'));
    expect(back.name, equals('Elektrotechnik'));
    expect(back.shortName, equals('E'));
  });

  test('Lehrer round-trips with empty and populated fachIds', () {
    final l1 = Lehrer(
      id: 'l-1',
      name: 'Anna Müller',
      shortName: 'AM',
      color: 0xFFAABBCC,
      weeklyHours: 24.5,
    );
    final d1 = CouchDocumentBase.fromJson(l1.toJson()) as Lehrer;
    expect(d1.fachIds, isEmpty);
    expect(d1.weeklyHours, equals(24.5));
    expect(d1.color, equals(0xFFAABBCC));

    final l2 = Lehrer(
      id: 'l-2',
      name: 'Beat Ott',
      shortName: 'BO',
      color: 0xFF112233,
      weeklyHours: 28,
      fachIds: const ['f-1', 'f-2'],
    );
    final d2 = CouchDocumentBase.fromJson(l2.toJson()) as Lehrer;
    expect(d2.fachIds, equals(['f-1', 'f-2']));
  });

  test('Klasse round-trips', () {
    final k = Klasse(id: 'k-1', name: '3a', color: 0xFFFF8800);
    final back = CouchDocumentBase.fromJson(k.toJson()) as Klasse;
    expect(back.id, equals('k-1'));
    expect(back.name, equals('3a'));
    expect(back.color, equals(0xFFFF8800));
  });

  group('PlanPresetDoc', () {
    test('round-trips with embedded constraints and klasseIds', () {
      final doc = PlanPresetDoc(
        id: 'preset-1',
        name: 'Berufsschule',
        constraints: [
          PresetConstraint(spec: {'type': 'noGaps'}),
          PresetConstraint(
              spec: {'type': 'maxGapsPerDay', 'maxGaps': 2}, enabled: false),
        ],
        klasseIds: const ['k-1', 'k-2'],
        mode: 'adjust',
      );
      final back = CouchDocumentBase.fromJson(doc.toJson()) as PlanPresetDoc;
      expect(back.name, equals('Berufsschule'));
      expect(back.klasseIds, equals(['k-1', 'k-2']));
      expect(back.mode, equals('adjust'));
      expect(back.constraints, hasLength(2));
      expect(back.constraints[0].spec['type'], equals('noGaps'));
      expect(back.constraints[0].enabled, isTrue);
      expect(back.constraints[1].spec['maxGaps'], equals(2));
      expect(back.constraints[1].enabled, isFalse);
    });

    test('defaults: empty constraints + klasseIds, replace mode', () {
      final doc = PlanPresetDoc(name: 'Neu');
      expect(doc.constraints, isEmpty);
      expect(doc.klasseIds, isEmpty);
      expect(doc.mode, equals('replace'));
    });
  });

  test('default plan-constraint spec maps all parse to typed specs', () {
    // The virtual "Standard" preset + "Standardregeln hinzufügen" build their
    // working set from these maps — every one must parse.
    for (final map in defaultPlanConstraintSpecMaps) {
      expect(constraintSpecFromJson(map), isNotNull,
          reason: 'default spec ${map['type']} must parse');
    }
    expect(defaultPlanConstraintTypes,
        containsAll({'noGaps', 'startsAtFirstSlot', 'minPerDay'}));
  });

  group('Stunde', () {
    test('round-trips with nullable fields unset', () {
      final s = Stunde(
        id: 's-1',
        klasseId: 'k-1',
        day: 2,
        slot: 3,
        teacherId: 'l-1',
      );
      final back = CouchDocumentBase.fromJson(s.toJson()) as Stunde;
      expect(back.klasseId, equals('k-1'));
      expect(back.day, equals(2));
      expect(back.slot, equals(3));
      expect(back.teacherId, equals('l-1'));
      expect(back.fachId, isNull);
      expect(back.couplingGroupId, isNull);
    });

    test('round-trips with fachId and couplingGroupId set', () {
      final s = Stunde(
        id: 's-2',
        klasseId: 'k-1',
        day: 4,
        slot: 5,
        teacherId: 'l-2',
        fachId: 'f-1',
        couplingGroupId: 'cg-1',
      );
      final back = CouchDocumentBase.fromJson(s.toJson()) as Stunde;
      expect(back.teacherId, equals('l-2'));
      expect(back.fachId, equals('f-1'));
      expect(back.couplingGroupId, equals('cg-1'));
    });

    test('legacy positionInSlot field is tolerated when decoding', () {
      // Phase 1 migration: existing DBs may have stunde docs with a
      // positionInSlot field. dart_couch should ignore the extra without
      // erroring.
      final raw = jsonEncode({
        '_id': 's-3',
        '!doc_type': 'stunde',
        'klasseId': 'k-1',
        'day': 1,
        'slot': 1,
        'positionInSlot': 1,
        'teacherId': 'l-1',
      });
      final decoded = CouchDocumentBase.fromJson(raw);
      expect(decoded, isA<Stunde>());
      final s = decoded as Stunde;
      expect(s.teacherId, equals('l-1'));
    });
  });
}
