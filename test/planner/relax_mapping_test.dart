import 'package:flutter_test/flutter_test.dart';
import 'package:stundenplanner/planner/llm/constraint_compiler.dart';
import 'package:stundenplanner/planner/llm/constraint_spec.dart';
import 'package:stundenplanner/planner/plan_generation_service.dart';

/// plan.md Item 1: the infeasibility relax dialog joins core labels back to the
/// active preset's working-set specs via [constraintSpecsByLabel]. The labels
/// the mapping produces must be exactly the labels a *real* solve's compiled
/// constraints carry — several tests assert that by compiling the same specs
/// through the production compiler and looking the emitted labels up in the
/// mapping. (Enabled/soft filtering happens in the sidebar before these specs
/// are handed over, so the function only ever sees enabled specs.)
void main() {
  const catalog = EntityCatalog(
    teacherNames: {'T1': 'Müller'},
    classNames: {'K1': '10a'},
    roomNames: {'R1': 'Sporthalle'},
    blueprintLabels: {'B1': '10a · Müller'},
  );

  test('domain rule maps by its own label', () {
    const spec = ForbidSlotSpec(resourceId: 'T1', slots: {0, 1}, days: {0});
    final map = constraintSpecsByLabel([spec], catalog);
    expect(map[spec.label(catalog)], [spec]);
  });

  test('consecutive (blueprint-bound) maps by its label', () {
    const spec = ConsecutiveSpec(blueprintId: 'B1', count: 2);
    final map = constraintSpecsByLabel([spec], catalog);
    expect(map[spec.label(catalog)], [spec]);
  });

  test(
      'doppelstunden: every label of a real multi-blueprint compile '
      'maps to the spec (many constraints per spec)', () {
    const spec = DoppelstundenSpec(); // null blueprint = all blueprints
    final map = constraintSpecsByLabel([spec], catalog);

    // A real solve compiles this spec against many blueprints → many
    // Consecutive constraints, any of which can be named by the core.
    final real = compileConstraintSpecs(
      const [spec],
      unitIdsByBlueprint: {
        'B1': ['B1#0', 'B1#1'],
        'B2': ['B2#0', 'B2#1', 'B2#2'],
      },
      catalog: catalog,
    );
    expect(real.hard.length, greaterThan(1));
    for (final c in real.hard) {
      expect(map[c.label], [spec], reason: 'core label "${c.label}" must map');
    }
  });

  test('roomAvailability: merged (unioned) label maps to every contributing spec',
      () {
    const s1 = RoomAvailabilitySpec(roomId: 'R1', days: {1}, slots: {2, 3});
    const s2 = RoomAvailabilitySpec(roomId: 'R1', days: {2}, slots: {0, 1});
    final map = constraintSpecsByLabel([s1, s2], catalog);

    // The compiler unions all specs of one room into ONE constraint whose
    // merged label is what an infeasibility core names — not either
    // single-spec label.
    final real = compileConstraintSpecs(const [s1, s2],
        unitIdsByBlueprint: const {}, catalog: catalog);
    expect(real.hard, hasLength(1));
    expect(map[real.hard.single.label], containsAll([s1, s2]));
  });

  test('a soft spec emits no hard constraint, so it produces no mapping', () {
    const soft = ForbidSlotSpec(resourceId: 'T1', slots: {1}, soft: true);
    expect(constraintSpecsByLabel([soft], catalog), isEmpty);
  });

  test('a label that matches no spec simply has no entry', () {
    const spec = DayOffSpec(resourceId: 'T1', day: 0);
    final map = constraintSpecsByLabel([spec], catalog);
    expect(map['irgendein anderes Label'], isNull);
  });
}
