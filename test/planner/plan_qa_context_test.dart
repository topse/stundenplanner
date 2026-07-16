import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/models/lehrer.dart';
import 'package:stundenplanner/models/stunde.dart';
import 'package:stundenplanner/planner/plan_qa_context.dart';

/// plan.md Item 9: entity matching + serialization of the plan excerpt that
/// grounds the sidebar's "Frage" intent.
void main() {
  final mueller = Lehrer(
      id: 'T1', name: 'Müller', shortName: 'Mül', color: 0, weeklyHours: 20);
  final schmidt = Lehrer(
      id: 'T2', name: 'Schmidt', shortName: 'Sch', color: 0, weeklyHours: 20);

  const classNames = {'K1': '10a', 'K2': '10b'};
  const roomNames = {'R1': 'Sporthalle', 'R2': '102'};
  const fachNames = {'F1': 'Ma'};
  const klassenRaum = {'K1': 'R2', 'K2': null};

  final stunden = [
    // Müller: Mo 1. in der 10a (Mathe, vererbter Raum 102).
    Stunde(id: 's1', klasseId: 'K1', day: 1, slot: 1, teacherId: 'T1', fachId: 'F1'),
    // Müller: Di 3. in der 10b, expliziter Raum Sporthalle.
    Stunde(id: 's2', klasseId: 'K2', day: 2, slot: 3, teacherId: 'T1', raumId: 'R1'),
    // Schmidt: Mo 2. in der 10a.
    Stunde(id: 's3', klasseId: 'K1', day: 1, slot: 2, teacherId: 'T2'),
  ];

  String build(String question, {int maxLines = 80}) => buildPlanQaContext(
        question: question,
        stunden: stunden,
        lehrer: [mueller, schmidt],
        classNames: classNames,
        roomNames: roomNames,
        fachNames: fachNames,
        klassenRaum: klassenRaum,
        maxLines: maxLines,
      );

  test('teacher matched by surname lists exactly their lessons, sorted', () {
    final text = build('Wann hat Herr Müller frei?');
    expect(text, contains('Lehrkraft Mül (Müller):'));
    expect(text, contains('Mo 1. 10a Ma Raum 102')); // inherited room resolved
    expect(text, contains('Di 3. 10b Raum Sporthalle')); // explicit room
    expect(text, isNot(contains('Schmidt'))); // unmatched teacher excluded
    // Sorted: Monday before Tuesday.
    expect(text.indexOf('Mo 1.'), lessThan(text.indexOf('Di 3.')));
  });

  test('room matched by name lists lessons via the effective room', () {
    final text = build('Wann ist die Sporthalle belegt?');
    expect(text, contains('Raum Sporthalle:'));
    expect(text, contains('Di 3. 10b'));
    // 102 is only inherited — not mentioned in the question, so no section.
    expect(text, isNot(contains('Raum 102:')));
  });

  test('class match plus explicit no-lessons case', () {
    final text = buildPlanQaContext(
      question: 'Was hat die 10a? Und Frau Schmidt?',
      stunden: [stunden.first],
      lehrer: [mueller, schmidt],
      classNames: classNames,
      roomNames: roomNames,
      fachNames: fachNames,
      klassenRaum: klassenRaum,
    );
    expect(text, contains('Klasse 10a:'));
    expect(text, contains('Lehrkraft Sch (Schmidt): keine Stunden im Plan.'));
  });

  test('no match falls back to a counts-only summary', () {
    final text = build('Wie voll ist der Plan insgesamt?');
    expect(text, contains('Übersicht (Stunden im Plan):'));
    expect(text, contains('Klasse 10a: 2'));
    expect(text, contains('Lehrkraft Mül: 2'));
    expect(text, isNot(contains('Mo 1.'))); // no per-lesson lines
  });

  test('output is capped and marked as truncated', () {
    final text = build('Wann hat Herr Müller frei?', maxLines: 2);
    expect(text.split('\n'), hasLength(3)); // 2 lines + truncation marker
    expect(text, contains('gekürzt'));
  });
}
