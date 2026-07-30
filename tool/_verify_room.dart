// ignore_for_file: avoid_print
// TEMP verifier — room-availability compound sentence regression. Delete after.
import 'package:logging/logging.dart';
import 'package:stundenplanner/planner/llm/constraint_spec.dart';
import 'package:stundenplanner/planner/llm/constraint_translator.dart';
import 'package:stundenplanner/planner/llm/llm_provider.dart';
import 'package:stundenplanner/planner/llm/openai_compatible_provider.dart';

const catalog = EntityCatalog(
  teacherNames: {'t-bau': 'BAU'},
  classNames: {'k-eit': 'EIT'},
  roomNames: {'r-sport': 'Sporthalle'},
  numDays: 5,
  slotsPerDay: 10,
);

const inputs = [
  'Die Sporthalle steht nur dienstags in der 3. und 4. Stunde zur Verfügung',
  'Die Sporthalle steht nur Montag in der 1. und 2., Dienstag in der 3. und 4. und Mittwoch in der 5. und 6. Stunde zur Verfügung',
  'Die Sporthalle steht nur montags im 1. und 2. Block und dienstags im 3. Block zur Verfügung',
];

Future<void> main(List<String> args) async {
  final baseUrl = args.isNotEmpty ? args[0] : 'http://localhost:11434/v1';
  final model = args.length > 1 ? args[1] : 'qwen2.5:7b';
  final verbose = args.contains('-v');
  if (verbose) {
    Logger.root.level = Level.ALL;
    Logger.root.onRecord.listen((r) => print('    · ${r.message}'));
  }
  final translator = ConstraintTranslator(
    OpenAiCompatibleProvider(
      config: LlmConfig(
        kind: LlmProviderKind.openAiCompatible,
        baseUrl: baseUrl,
        model: model,
      ),
    ),
  );
  print('endpoint=$baseUrl model=$model\n');
  for (final text in inputs) {
    final sw = Stopwatch()..start();
    print('"$text"');
    try {
      final r = await translator.translate(nlText: text, catalog: catalog);
      print(
        '  [${sw.elapsedMilliseconds}ms] specs=${r.specs.length}: '
        '${r.specs.map((s) => s.label(catalog)).join(' | ')}',
      );
      if (r.unsupported.isNotEmpty) print('  unsupported=${r.unsupported}');
      if (r.unresolved.isNotEmpty) print('  unresolved=${r.unresolved}');
    } catch (e) {
      print('  [${sw.elapsedMilliseconds}ms] EXCEPTION: $e');
    }
    print('');
  }
}
