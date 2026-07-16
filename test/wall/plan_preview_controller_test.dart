import 'dart:async';

import 'package:dart_couch/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:stundenplanner/db/sanity_checks.dart';
import 'package:stundenplanner/db/stundenplanner_migration.dart';
import 'package:stundenplanner/models/models.dart';
import 'package:stundenplanner/wall/plan_preview.dart';
import 'package:stundenplanner/wall/timetable_data_model.dart';

/// [PlanPreviewController] lifecycle against a real model: confirm/apply/
/// cancel decision plumbing and the remote-change auto-cancel
/// (plan.md Item 7).
void main() {
  late Directory dir;
  late LocalDartCouchServer server;
  late DartCouchDb db;
  late StreamController<ChangeEntry> changesCtrl;
  late TimetableDataModel model;
  late PlanPreviewController controller;
  late List<String> notices;

  setUpAll(() async {
    DartCouchDb.ensureInitialized();
    initializeMappers();
    SanityChecker.enabled = false;
  });

  setUp(() async {
    dir = Directory(
      p.join(
        Directory.systemTemp.path,
        'sp_preview_test_${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    server = LocalDartCouchServer(dir, migration: StundenplannerMigration());
    var existing = await server.db('testdb');
    if (existing == null) {
      await server.createDatabase('testdb');
      existing = await server.db('testdb');
    }
    db = existing!;
    changesCtrl = StreamController<ChangeEntry>.broadcast();

    await db.put(Klasse(id: 'k1', name: '3a', color: 0));
    await db.put(
        Lehrer(id: 'l1', name: 'Müller', shortName: 'MU', color: 0, weeklyHours: 24));
    await db.put(Stunde(
        id: 's1', klasseId: 'k1', day: 1, slot: 1, teacherId: 'l1'));
    model = TimetableDataModel(db: db, testChanges: changesCtrl.stream);
    await model.init();

    notices = [];
    controller = PlanPreviewController(
      model: model,
      onNotice: notices.add,
      liveUpdateThrottle: Duration.zero,
    );
  });

  tearDown(() async {
    controller.dispose();
    model.dispose();
    await changesCtrl.close();
    await server.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  /// Single-solution confirm — the shape every pre-variant call site used.
  Future<PreviewVariant?> confirmOne(List<Stunde> planned) =>
      controller.confirm(
        variants: [PreviewVariant(planned: planned)],
        replacing: const [],
      );

  test(
      'confirm builds the preview from live wall state; apply resolves the '
      'selected variant', () async {
    final live = model.stundeById('s1')!;
    final decision = confirmOne([live.copyWith(day: 3)]);
    final preview = controller.preview.value!;
    expect(preview.movedCount, 1);
    expect(preview.affectedStundeIds, {'s1'});
    expect(controller.searching.value, isFalse,
        reason: 'a complete-list confirm is never "still searching"');

    controller.apply();
    expect((await decision)?.planned.single.day, 3);
    expect(controller.preview.value, isNull);
  });

  test('cancel resolves null and clears the preview', () async {
    final decision = confirmOne([
      Stunde(id: 'new1', klasseId: 'k1', day: 2, slot: 2, teacherId: 'l1'),
    ]);
    expect(controller.preview.value!.createdCount, 1);
    controller.cancel();
    expect(await decision, isNull);
    expect(controller.preview.value, isNull);
  });

  test('a second confirm cancels the first pending decision', () async {
    final live = model.stundeById('s1')!;
    final first = confirmOne([live.copyWith(day: 2)]);
    final second = confirmOne([live.copyWith(day: 4)]);
    expect(await first, isNull);
    controller.apply();
    expect((await second)?.planned.single.day, 4);
  });

  test('variant paging switches the ghosts; apply returns the shown variant',
      () async {
    final live = model.stundeById('s1')!;
    final decision = controller.confirm(
      variants: [
        PreviewVariant(planned: [live.copyWith(day: 3)], cost: 5),
        PreviewVariant(planned: [live.copyWith(day: 4)], cost: 9),
      ],
      replacing: const [],
    );
    expect(controller.variantCount, 2);
    expect(controller.variantIndex.value, 0);
    expect(controller.costOf(1), 9);
    final firstPreview = controller.preview.value!;

    controller.selectVariant(1);
    expect(controller.variantIndex.value, 1);
    expect(controller.preview.value, isNot(same(firstPreview)),
        reason: 'the ghosts must re-render for the newly selected solution');

    controller.apply();
    expect((await decision)?.cost, 9);
    expect(controller.preview.value, isNull);
  });

  group('live session (solutions stream in while the solver runs)', () {
    test(
        'first solution shows the ghosts; the focus never moves on its own '
        '(THEMENSPEICHER solution list view)', () async {
      final live = model.stundeById('s1')!;
      final decision = controller.beginSession(replacing: const []);
      expect(controller.preview.value, isNull,
          reason: 'nothing renders before the first solution');
      expect(controller.searching.value, isTrue);

      final v9 = PreviewVariant(planned: [live.copyWith(day: 2)], cost: 9);
      controller.updateVariants([v9]);
      expect(controller.preview.value, isNotNull);
      expect(controller.variantCount, 1);

      // A better solution arrives (appended in arrival order) — the shown
      // ghosts stay on the focused first solution.
      final v5 = PreviewVariant(planned: [live.copyWith(day: 3)], cost: 5);
      controller.updateVariants([v9, v5]);
      expect(controller.variantCount, 2);
      expect(controller.variantIndex.value, 0,
          reason: 'a new solution must not change the view focus');

      controller.apply();
      expect((await decision)?.cost, 9,
          reason: 'apply takes the still-focused solution, not the new best');
    });

    test('a manual pick is kept as more solutions stream in', () async {
      final live = model.stundeById('s1')!;
      final decision = controller.beginSession(replacing: const []);
      final v9 = PreviewVariant(planned: [live.copyWith(day: 2)], cost: 9);
      final v5 = PreviewVariant(planned: [live.copyWith(day: 3)], cost: 5);
      controller.updateVariants([v9, v5]);

      controller.selectVariant(1); // pick the newer cost-5 solution
      final v3 = PreviewVariant(planned: [live.copyWith(day: 4)], cost: 3);
      controller.updateVariants([v9, v5, v3]);
      expect(controller.variantIndex.value, 1,
          reason: 'the pick is kept by identity while the list grows');

      controller.apply();
      expect((await decision)?.cost, 5,
          reason: 'apply takes the picked solution, not the new best');
    });

    test('multi-solution: a same-cost update keeps the paged plan, not index 0',
        () async {
      // Regression: in multi-solution mode many plans tie at the optimum (all
      // cost 896). The old cost fallback in _indexOfVariant snapped a paged plan
      // to the FIRST same-cost plan (index 0) on the next update; identity by the
      // stable `.planned` list must keep the pick instead. Variants are re-wrapped
      // each update (as the sidebar does), so this exercises the .planned path,
      // not object identity.
      final live = model.stundeById('s1')!;
      final decision = controller.beginSession(replacing: const []);
      final plannedA = [live.copyWith(day: 2)];
      final plannedB = [live.copyWith(day: 3)];
      controller.updateVariants([
        PreviewVariant(planned: plannedA, cost: 896),
        PreviewVariant(planned: plannedB, cost: 896),
      ]);
      controller.selectVariant(1); // pick plannedB
      expect(controller.variantIndex.value, 1);

      // A new distinct plan arrives; A/B are re-wrapped (new objects, same
      // `.planned`) and plannedB now sits at index 2.
      controller.updateVariants([
        PreviewVariant(planned: [live.copyWith(day: 4)], cost: 896),
        PreviewVariant(planned: plannedA, cost: 896),
        PreviewVariant(planned: plannedB, cost: 896),
      ]);
      expect(controller.variantIndex.value, 2,
          reason: 'plannedB kept by identity at its new index, not snapped to 0');

      controller.apply();
      expect((await decision)?.planned.single.day, 3,
          reason: 'apply takes the still-selected plannedB');
    });

    test('searchDone keeps the pending decision and flips searching off',
        () async {
      final live = model.stundeById('s1')!;
      final decision = controller.beginSession(replacing: const []);
      controller
          .updateVariants([PreviewVariant(planned: [live.copyWith(day: 2)], cost: 4)]);
      controller.searchDone();
      expect(controller.searching.value, isFalse);
      expect(controller.preview.value, isNotNull,
          reason: 'the ghosts stay until the planner decides');
      controller.apply();
      expect((await decision)?.cost, 4);
    });

    test('a late update after the decision cannot resurrect the session',
        () async {
      final live = model.stundeById('s1')!;
      final decision = controller.beginSession(replacing: const []);
      final v9 = PreviewVariant(planned: [live.copyWith(day: 2)], cost: 9);
      controller.updateVariants([v9]);
      controller.apply();
      expect((await decision)?.cost, 9);

      controller.updateVariants(
          [PreviewVariant(planned: [live.copyWith(day: 3)], cost: 5)]);
      expect(controller.preview.value, isNull);
      expect(controller.variantCount, 0);
    });

    test('an all-empty solution stays hidden while searching', () async {
      final live = model.stundeById('s1')!;
      controller.beginSession(replacing: const []);
      // The adjust mode's "keep everything" incumbent: planned docs identical
      // to the wall → the derived preview is empty → nothing to show yet.
      controller.updateVariants([PreviewVariant(planned: [live], cost: 2)]);
      expect(controller.preview.value, isNull);

      // A solution with a real change arrives → the ghosts appear.
      controller.updateVariants([
        PreviewVariant(planned: [live.copyWith(day: 3)], cost: 1),
        PreviewVariant(planned: [live], cost: 2),
      ]);
      expect(controller.preview.value, isNotNull);
      controller.cancel();
    });

    test('remote change during a live session cancels the pending decision',
        () async {
      final live = model.stundeById('s1')!;
      final decision = controller.beginSession(replacing: const []);
      controller
          .updateVariants([PreviewVariant(planned: [live.copyWith(day: 3)], cost: 1)]);

      changesCtrl.add(ChangeEntry(
        id: 's1',
        seq: '97',
        changes: [RevisionListEntry(rev: '9-remote')],
        doc: live.copyWith(slot: 2, rev: '9-remote'),
      ));
      await pumpEventQueue();

      expect(await decision, isNull);
      expect(controller.preview.value, isNull);
      expect(notices, hasLength(1));
    });
  });

  test('remote change hitting only a non-visible variant still cancels',
      () async {
    final live = model.stundeById('s1')!;
    // Variant 0 creates a fresh lesson; variant 1 moves s1. The remote edit
    // touches s1 — invisible in the shown variant 0, but the user could page
    // to variant 1, so the whole preview must go.
    final decision = controller.confirm(
      variants: [
        PreviewVariant(planned: [
          Stunde(id: 'new1', klasseId: 'k1', day: 4, slot: 4, teacherId: 'l1'),
        ]),
        PreviewVariant(planned: [live.copyWith(day: 3)]),
      ],
      replacing: const [],
    );
    changesCtrl.add(ChangeEntry(
      id: 's1',
      seq: '98',
      changes: [RevisionListEntry(rev: '9-remote')],
      doc: live.copyWith(slot: 2, rev: '9-remote'),
    ));
    await pumpEventQueue();

    expect(await decision, isNull);
    expect(controller.preview.value, isNull);
    expect(notices, hasLength(1));
  });

  test('remote change to an affected id auto-cancels with a notice', () async {
    final live = model.stundeById('s1')!;
    final decision = confirmOne([live.copyWith(day: 3)]);
    expect(controller.preview.value, isNotNull);

    // Concurrent editor moves s1 — a rev the model never wrote locally.
    changesCtrl.add(ChangeEntry(
      id: 's1',
      seq: '99',
      changes: [RevisionListEntry(rev: '9-remote')],
      doc: live.copyWith(slot: 2, rev: '9-remote'),
    ));
    await pumpEventQueue();

    expect(await decision, isNull);
    expect(controller.preview.value, isNull);
    expect(notices, hasLength(1));
  });

  test('remote change into an affected cell (fresh id) also cancels',
      () async {
    // The proposal creates a lesson at k1 (2,2); a concurrent editor writes a
    // different stunde into that exact cell — the previewed arrival is stale.
    final decision = confirmOne([
      Stunde(id: 'new1', klasseId: 'k1', day: 2, slot: 2, teacherId: 'l1'),
    ]);
    changesCtrl.add(ChangeEntry(
      id: 'other1',
      seq: '100',
      changes: [RevisionListEntry(rev: '1-remote')],
      doc: Stunde(
        id: 'other1',
        klasseId: 'k1',
        day: 2,
        slot: 2,
        teacherId: 'l1',
        rev: '1-remote',
      ),
    ));
    await pumpEventQueue();

    expect(await decision, isNull);
    expect(controller.preview.value, isNull);
  });

  test('unrelated remote change leaves the preview alone', () async {
    final live = model.stundeById('s1')!;
    confirmOne([live.copyWith(day: 3)]);
    changesCtrl.add(ChangeEntry(
      id: 'elsewhere',
      seq: '101',
      changes: [RevisionListEntry(rev: '1-remote')],
      doc: Stunde(
        id: 'elsewhere',
        klasseId: 'k1',
        day: 5,
        slot: 4,
        teacherId: 'l1',
        rev: '1-remote',
      ),
    ));
    await pumpEventQueue();

    expect(controller.preview.value, isNotNull);
    expect(notices, isEmpty);
    controller.cancel();
  });
}
