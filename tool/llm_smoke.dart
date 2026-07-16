// ignore_for_file: avoid_print
// Live smoke test of the LLM surface against a real OpenAI-compatible endpoint
// (LM Studio). NOT part of the test suite — run manually:
//   dart run tool/llm_smoke.dart [baseUrl] [model]
// Exercises the real network call, structured output, parsing, and the trust
// boundary for both call sites (NL rules → constraints, chat → moves).

import 'package:stundenplanner/planner/llm/constraint_spec.dart';
import 'package:stundenplanner/planner/llm/constraint_translator.dart';
import 'package:stundenplanner/planner/llm/llm_provider.dart';
import 'package:stundenplanner/planner/llm/openai_compatible_provider.dart';

Future<void> main(List<String> args) async {
  final baseUrl = args.isNotEmpty ? args[0] : 'http://192.168.42.204:1234/v1';
  // Default to the small model; the big MoE one can exhaust RAM. Override via arg.
  final model = args.length > 1 ? args[1] : 'google/gemma-4-e2b';

  final config = LlmConfig(
    kind: LlmProviderKind.openAiCompatible,
    baseUrl: baseUrl,
    model: model,
  );
  final provider = OpenAiCompatibleProvider(config: config);

  const catalog = EntityCatalog(
    teacherNames: {'T1': 'Müller', 'T2': 'Schmidt'},
    classNames: {'K1': '10a', 'K2': '10b'},
    blueprintLabels: {'bp1': '10a · Mü'},
  );

  print('Endpoint: $baseUrl  Model: $model\n');

  try {
    print('=== Call site 1: NL rules → typed constraints ===');
    final r = await ConstraintTranslator(provider).translate(
      nlText: 'Klasse 10a soll keine Freistunden haben. '
          'Herr Müller darf montags nicht in der 1. und 2. Stunde unterrichten. '
          'Klasse 10b möglichst früh am Tag. '
          'Frau Schmidt möglichst nicht freitags.',
      catalog: catalog,
    );
    for (final s in r.specs) {
      print('  ✓ ${s.type.padRight(18)} ${s.label(catalog)}');
    }
    if (r.unsupported.isNotEmpty) print('  unsupported: ${r.unsupported}');
    if (r.unresolved.isNotEmpty) print('  unresolved:  ${r.unresolved}');

    print('\n=== Call site 3: chat → edit deltas (move/swap/delete/add) ===');
    final m = await ConstraintTranslator(provider).translateEdits(
      nlText: 'Verschiebe die Stunde der 10a von Montag 1. auf Dienstag 3. Stunde. '
          'Lösche die Stunde der 10b am Freitag 5. Stunde. '
          'Füge der 10a montags 2. Stunde eine Stunde bei Herrn Müller hinzu.',
      catalog: catalog,
    );
    for (final ed in m.edits) {
      print('  ✓ ${ed.label(catalog)}');
    }
    if (m.unsupported.isNotEmpty) print('  unsupported: ${m.unsupported}');
    if (m.unresolved.isNotEmpty) print('  unresolved:  ${m.unresolved}');

    print('\n=== Call site 2: infeasibility → German prose ===');
    final prose = await ConstraintTranslator(provider).explainInfeasibility([
      'Klasse 10a: keine Freistunden',
      'Müller nicht Mo 1./2. Stunde',
    ]);
    print('  $prose');
  } on LlmException catch (e) {
    print('\n✗ LlmException: ${e.message}'
        '${e.statusCode != null ? ' (HTTP ${e.statusCode})' : ''}');
  } finally {
    provider.close();
  }
}
