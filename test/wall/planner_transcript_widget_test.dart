import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/widgets/planner_transcript.dart';

/// plan.md Item 4: the sidebar transcript accumulates typed entries in order,
/// streams answer updates in place, and clears.
void main() {
  Future<TranscriptController> pump(WidgetTester tester) async {
    final controller = TranscriptController();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: PlannerTranscript(controller: controller),
        ),
      ),
    ));
    return controller;
  }

  testWidgets('empty transcript shows the session hint', (tester) async {
    await pump(tester);
    expect(find.text('Noch keine Nachrichten in dieser Sitzung.'),
        findsOneWidget);
  });

  testWidgets('a scripted rule exchange accumulates entries in order',
      (tester) async {
    final controller = await pump(tester);

    controller
        .add(UserChatMessage('Herr Müller nur mittwochs', intentLabel: 'Regel'));
    await tester.pump();
    expect(find.text('Herr Müller nur mittwochs'), findsOneWidget);

    controller.add(RuleResultEntry(
        savedLabels: const ['Müller: nur Mi'], skipped: 1));
    await tester.pump();
    expect(find.text('1 Regel(n) gespeichert:'), findsOneWidget);
    expect(find.text('• Müller: nur Mi'), findsOneWidget);
    expect(find.text('1 bereits vorhanden.'), findsOneWidget);

    controller.add(SolveResultEntry('Plan erstellt: 12 Stunden platziert.',
        success: true));
    await tester.pump();

    // Order: the user message renders above the rule result, which renders
    // above the solve outcome.
    final userY = tester.getTopLeft(find.text('Herr Müller nur mittwochs')).dy;
    final ruleY = tester.getTopLeft(find.text('• Müller: nur Mi')).dy;
    final solveY = tester
        .getTopLeft(find.text('Plan erstellt: 12 Stunden platziert.'))
        .dy;
    expect(userY, lessThan(ruleY));
    expect(ruleY, lessThan(solveY));

    expect(controller.entries, hasLength(3));
  });

  testWidgets('streaming answer updates the same trailing entry in place',
      (tester) async {
    final controller = await pump(tester);
    final started = DateTime.now();

    controller.add(
        UserChatMessage('Welche Regeln gelten?', intentLabel: 'Frage'));
    controller.add(AnswerEntry('', done: false, time: started));
    await tester.pump();
    expect(find.text('…'), findsOneWidget);

    controller.replaceLast(AnswerEntry('Es gel', done: false, time: started));
    await tester.pump();
    expect(find.text('Es gel'), findsOneWidget);

    controller
        .replaceLast(AnswerEntry('Es gelten 3 Regeln.', done: true, time: started));
    await tester.pump();
    expect(find.text('Es gelten 3 Regeln.'), findsOneWidget);
    expect(find.text('Es gel'), findsNothing);
    // Still one user message + one answer — streaming never appended.
    expect(controller.entries, hasLength(2));
  });

  testWidgets('clear empties the transcript back to the hint', (tester) async {
    final controller = await pump(tester);
    controller.add(ErrorEntry('Antwort fehlgeschlagen: kaputt'));
    await tester.pump();
    expect(find.text('Antwort fehlgeschlagen: kaputt'), findsOneWidget);

    controller.clear();
    await tester.pump();
    expect(find.text('Antwort fehlgeschlagen: kaputt'), findsNothing);
    expect(find.text('Noch keine Nachrichten in dieser Sitzung.'),
        findsOneWidget);
  });
}
