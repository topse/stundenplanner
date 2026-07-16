import 'package:dart_couch/dart_couch.dart';

import '../models/models.dart';

class StundenplannerMigration extends DatabaseMigration {
  bool removeAllStundenForDebugging = false;

  @override
  int get targetVersion => removeAllStundenForDebugging == true ? 12 : 11;

  @override
  Future<void> migrate(DartCouchDb db) async {
    final fromVersion = await getCurrentDbVersion(db);

    if (removeAllStundenForDebugging == true) {
      final alldocs = await db.allDocs();

      for (final d in alldocs.rows) {
        final doc = await db.getRaw(d.id!);
        if (doc!['!doc_type'] == 'stunde') {
          await db.remove(doc['_id'], doc['_rev']);
        }
      }
      return;
    }
    if (fromVersion < 1) {
      final ddoc = DesignDocument(
        id: '_design/stundenplanner',
        views: {
          'klassenByOrder': ViewData(
            map:
                "function(doc) { if (doc['!doc_type'] === 'klasse') emit(doc.order, null); }",
          ),
          'faecher': ViewData(
            map:
                "function(doc) { if (doc['!doc_type'] === 'fach') emit(doc.shortName, null); }",
          ),
          'lehrer': ViewData(
            map:
                "function(doc) { if (doc['!doc_type'] === 'lehrer') emit(doc.shortName, null); }",
          ),
          'stundenByKlasse': ViewData(
            map:
                "function(doc) { if (doc['!doc_type'] === 'stunde') emit([doc.klasseId, doc.day, doc.slot], null); }",
          ),
          'stundenByTeacherSlot': ViewData(
            map:
                "function(doc) { if (doc['!doc_type'] === 'stunde') emit([doc.teacherId, doc.day, doc.slot], doc.klasseId); }",
          ),
          'stundenByCouplingGroup': ViewData(
            map:
                "function(doc) { if (doc['!doc_type'] === 'stunde' && doc.couplingGroupId) emit(doc.couplingGroupId, null); }",
          ),
        },
      );
      await db.put(ddoc);

      await updateMigrationVersion(db, 1);
    }

    if (fromVersion < 2) {
      final raw = await db.getRaw('_design/stundenplanner');
      if (raw != null) {
        final rev = raw['_rev'] as String?;
        final ddoc = DesignDocument(
          id: '_design/stundenplanner',
          rev: rev,
          views: {
            'klassenByOrder': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'klasse') emit(doc.order, null); }",
            ),
            'faecher': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'fach') emit(doc.shortName, null); }",
            ),
            'lehrer': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'lehrer') emit(doc.shortName, null); }",
            ),
            'stundenByKlasse': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde') emit([doc.klasseId, doc.day, doc.slot], null); }",
            ),
            'stundenByTeacherSlot': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde') emit([doc.teacherId, doc.day, doc.slot], doc.klasseId); }",
            ),
            'stundenByCouplingGroup': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde' && doc.couplingGroupId) emit(doc.couplingGroupId, null); }",
            ),
            'raeume': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'raum') emit(doc.name, null); }",
            ),
          },
        );
        await db.put(ddoc);
      }
      await updateMigrationVersion(db, 2);
    }

    if (fromVersion < 3) {
      final raw = await db.getRaw('_design/stundenplanner');
      if (raw != null) {
        final rev = raw['_rev'] as String?;
        final ddoc = DesignDocument(
          id: '_design/stundenplanner',
          rev: rev,
          views: {
            'klassenByOrder': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'klasse') emit(doc.order, null); }",
            ),
            'faecher': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'fach') emit(doc.shortName, null); }",
            ),
            'lehrer': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'lehrer') emit(doc.shortName, null); }",
            ),
            'stundenByKlasse': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde') emit([doc.klasseId, doc.day, doc.slot], null); }",
            ),
            'stundenByTeacherSlot': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde') emit([doc.teacherId, doc.day, doc.slot], doc.klasseId); }",
            ),
            'stundenByCouplingGroup': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde' && doc.couplingGroupId) emit(doc.couplingGroupId, null); }",
            ),
            'raeume': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'raum') emit(doc.name, null); }",
            ),
          },
        );
        await db.put(ddoc);
      }
      await updateMigrationVersion(db, 3);
    }

    if (fromVersion < 4) {
      // v4: introduce attribute system. Adds two views and seeds the three
      // predefined categories (Halbjahr, Woche, Ausbildungsjahr) with their
      // entries and factors. Seed is keyed by deterministic ids so re-running
      // is a no-op; renames/factor edits by the user are preserved.
      final raw = await db.getRaw('_design/stundenplanner');
      if (raw != null) {
        final rev = raw['_rev'] as String?;
        final ddoc = DesignDocument(
          id: '_design/stundenplanner',
          rev: rev,
          views: {
            'klassenByOrder': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'klasse') emit(doc.order, null); }",
            ),
            'faecher': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'fach') emit(doc.shortName, null); }",
            ),
            'lehrer': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'lehrer') emit(doc.shortName, null); }",
            ),
            'stundenByKlasse': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde') emit([doc.klasseId, doc.day, doc.slot], null); }",
            ),
            'stundenByTeacherSlot': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde') emit([doc.teacherId, doc.day, doc.slot], doc.klasseId); }",
            ),
            'stundenByCouplingGroup': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde' && doc.couplingGroupId) emit(doc.couplingGroupId, null); }",
            ),
            'raeume': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'raum') emit(doc.name, null); }",
            ),
            'attributeCategoriesByOrder': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'attributeCategory') emit(doc.order, null); }",
            ),
            'attributesByCategory': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'attribute') emit([doc.categoryId, doc.order], null); }",
            ),
          },
        );
        await db.put(ddoc);
      }
      await _seedAttributeDefaults(db);
      await updateMigrationVersion(db, 4);
    }

    if (fromVersion < 5) {
      // v5: drop `Klasse.order` in favour of alphabetic default + per-user
      // `UserWallLayout` (Phase 2). Replace `klassenByOrder` with
      // `klassenByName`, add the `userWallLayoutByUsername` view. Existing
      // klasse docs keep their stale `order` field on disk — CouchDB
      // ignores unknown fields on decode and the field is now unmapped.
      final raw = await db.getRaw('_design/stundenplanner');
      if (raw != null) {
        final rev = raw['_rev'] as String?;
        final ddoc = DesignDocument(
          id: '_design/stundenplanner',
          rev: rev,
          views: {
            'klassenByName': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'klasse') emit(doc.name, null); }",
            ),
            'faecher': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'fach') emit(doc.shortName, null); }",
            ),
            'lehrer': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'lehrer') emit(doc.shortName, null); }",
            ),
            'stundenByKlasse': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde') emit([doc.klasseId, doc.day, doc.slot], null); }",
            ),
            'stundenByTeacherSlot': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde') emit([doc.teacherId, doc.day, doc.slot], doc.klasseId); }",
            ),
            'stundenByCouplingGroup': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde' && doc.couplingGroupId) emit(doc.couplingGroupId, null); }",
            ),
            'raeume': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'raum') emit(doc.name, null); }",
            ),
            'attributeCategoriesByOrder': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'attributeCategory') emit(doc.order, null); }",
            ),
            'attributesByCategory': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'attribute') emit([doc.categoryId, doc.order], null); }",
            ),
            'userWallLayoutByUsername': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'userWallLayout') emit(doc.username, null); }",
            ),
          },
        );
        await db.put(ddoc);
      }
      await updateMigrationVersion(db, 5);
    }

    if (fromVersion < 6) {
      // v6: Pre-Plan (Vorplanung). Adds the `preplanBlueprint` doc type and
      // two views. `blueprintsByKlasse` emits one row per *member* class so a
      // paired (cross-class) blueprint surfaces in every involved class's
      // sidebar; value is null (callers include_docs). `blueprintsByTeacherKlasse`
      // keys [memberKlasseId, member.teacherId] for the admin matrix.
      final raw = await db.getRaw('_design/stundenplanner');
      if (raw != null) {
        final rev = raw['_rev'] as String?;
        final ddoc = DesignDocument(
          id: '_design/stundenplanner',
          rev: rev,
          views: {
            'klassenByName': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'klasse') emit(doc.name, null); }",
            ),
            'faecher': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'fach') emit(doc.shortName, null); }",
            ),
            'lehrer': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'lehrer') emit(doc.shortName, null); }",
            ),
            'stundenByKlasse': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde') emit([doc.klasseId, doc.day, doc.slot], null); }",
            ),
            'stundenByTeacherSlot': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde') emit([doc.teacherId, doc.day, doc.slot], doc.klasseId); }",
            ),
            'stundenByCouplingGroup': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde' && doc.couplingGroupId) emit(doc.couplingGroupId, null); }",
            ),
            'raeume': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'raum') emit(doc.name, null); }",
            ),
            'attributeCategoriesByOrder': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'attributeCategory') emit(doc.order, null); }",
            ),
            'attributesByCategory': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'attribute') emit([doc.categoryId, doc.order], null); }",
            ),
            'userWallLayoutByUsername': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'userWallLayout') emit(doc.username, null); }",
            ),
            'blueprintsByKlasse': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'preplanBlueprint') { var seen = {}; (doc.members || []).forEach(function(m) { if (m.klasseId && !seen[m.klasseId]) { seen[m.klasseId] = 1; emit([m.klasseId, doc.order], null); } }); } }",
            ),
            'blueprintsByTeacherKlasse': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'preplanBlueprint') { (doc.members || []).forEach(function(m) { emit([m.klasseId, m.teacherId], doc.count); }); } }",
            ),
          },
        );
        await db.put(ddoc);
      }
      await updateMigrationVersion(db, 6);
    }

    if (fromVersion < 7) {
      // v7: persistent automatic-plan constraints (CLAUDE.md §"Automatic plan
      // generation"). Adds the `planConstraint` doc type + `planConstraints`
      // view and seeds the school-wide default rules (idempotent by id, so a
      // user who disabled/deleted one keeps that choice — this block runs once).
      final raw = await db.getRaw('_design/stundenplanner');
      if (raw != null) {
        final rev = raw['_rev'] as String?;
        final ddoc = DesignDocument(
          id: '_design/stundenplanner',
          rev: rev,
          views: {
            'klassenByName': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'klasse') emit(doc.name, null); }",
            ),
            'faecher': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'fach') emit(doc.shortName, null); }",
            ),
            'lehrer': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'lehrer') emit(doc.shortName, null); }",
            ),
            'stundenByKlasse': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde') emit([doc.klasseId, doc.day, doc.slot], null); }",
            ),
            'stundenByTeacherSlot': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde') emit([doc.teacherId, doc.day, doc.slot], doc.klasseId); }",
            ),
            'stundenByCouplingGroup': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde' && doc.couplingGroupId) emit(doc.couplingGroupId, null); }",
            ),
            'raeume': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'raum') emit(doc.name, null); }",
            ),
            'attributeCategoriesByOrder': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'attributeCategory') emit(doc.order, null); }",
            ),
            'attributesByCategory': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'attribute') emit([doc.categoryId, doc.order], null); }",
            ),
            'userWallLayoutByUsername': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'userWallLayout') emit(doc.username, null); }",
            ),
            'blueprintsByKlasse': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'preplanBlueprint') { var seen = {}; (doc.members || []).forEach(function(m) { if (m.klasseId && !seen[m.klasseId]) { seen[m.klasseId] = 1; emit([m.klasseId, doc.order], null); } }); } }",
            ),
            'blueprintsByTeacherKlasse': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'preplanBlueprint') { (doc.members || []).forEach(function(m) { emit([m.klasseId, m.teacherId], doc.count); }); } }",
            ),
            'planConstraints': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'planConstraint') emit(doc.createdAt || '', null); }",
            ),
          },
        );
        await db.put(ddoc);
      }
      await _seedPlanConstraintDefaults(db);
      await updateMigrationVersion(db, 7);
    }

    if (fromVersion < 8) {
      // v8: add the "Doppelstunden" default rule. Re-runs the idempotent seeder
      // so a DB already at v7 picks up the new key (existing keys are skipped).
      await _seedPlanConstraintDefaults(db);
      await updateMigrationVersion(db, 8);
    }

    if (fromVersion < 9) {
      // v9: add the "mindestens 4 Stunden pro Unterrichtstag" default rule.
      // Same idempotent re-seed pattern as v8.
      await _seedPlanConstraintDefaults(db);
      await updateMigrationVersion(db, 9);
    }

    if (fromVersion < 10) {
      // v10: constraint **presets** (THEMENSPEICHER "automatic plan
      // calculation"). Presets replace the always-on `planConstraint` model:
      // a run uses only the active preset's constraints, and the built-in
      // "Standard" preset (the six software defaults) is virtual. Adds the
      // `planPresets` view. Old `planConstraint` docs are left inert; any
      // *user*-authored ones are folded once into a saved preset so no
      // hand-written rule is lost (deterministic id ⇒ idempotent).
      final raw = await db.getRaw('_design/stundenplanner');
      if (raw != null) {
        final rev = raw['_rev'] as String?;
        final ddoc = DesignDocument(
          id: '_design/stundenplanner',
          rev: rev,
          views: {
            'klassenByName': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'klasse') emit(doc.name, null); }",
            ),
            'faecher': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'fach') emit(doc.shortName, null); }",
            ),
            'lehrer': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'lehrer') emit(doc.shortName, null); }",
            ),
            'stundenByKlasse': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde') emit([doc.klasseId, doc.day, doc.slot], null); }",
            ),
            'stundenByTeacherSlot': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde') emit([doc.teacherId, doc.day, doc.slot], doc.klasseId); }",
            ),
            'stundenByCouplingGroup': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'stunde' && doc.couplingGroupId) emit(doc.couplingGroupId, null); }",
            ),
            'raeume': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'raum') emit(doc.name, null); }",
            ),
            'attributeCategoriesByOrder': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'attributeCategory') emit(doc.order, null); }",
            ),
            'attributesByCategory': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'attribute') emit([doc.categoryId, doc.order], null); }",
            ),
            'userWallLayoutByUsername': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'userWallLayout') emit(doc.username, null); }",
            ),
            'blueprintsByKlasse': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'preplanBlueprint') { var seen = {}; (doc.members || []).forEach(function(m) { if (m.klasseId && !seen[m.klasseId]) { seen[m.klasseId] = 1; emit([m.klasseId, doc.order], null); } }); } }",
            ),
            'blueprintsByTeacherKlasse': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'preplanBlueprint') { (doc.members || []).forEach(function(m) { emit([m.klasseId, m.teacherId], doc.count); }); } }",
            ),
            'planConstraints': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'planConstraint') emit(doc.createdAt || '', null); }",
            ),
            'planPresets': ViewData(
              map:
                  "function(doc) { if (doc['!doc_type'] === 'planPreset') emit(doc.name, null); }",
            ),
          },
        );
        await db.put(ddoc);
      }
      await _foldConstraintsIntoPreset(db);
      await updateMigrationVersion(db, 10);
    }

    if (fromVersion < 11) {
      // v11: "Fixierte Stunden" planning rule (`Stunde.fixed` lock flag). The
      // rule joins the software defaults (virtual "Standard" preset); existing
      // *saved* presets get it appended **enabled** here so a lesson the user
      // locks is respected by every preset by default — a preset without the
      // rule would silently delete locked lessons in Ersetzen mode. Users can
      // still disable it per preset afterwards. Idempotent: presets already
      // carrying a `fixedStunden` spec are skipped.
      await _addFixedStundenRuleToPresets(db);
      await updateMigrationVersion(db, 11);
    }
  }

  /// Append the `fixedStunden` rule (enabled) to every saved [PlanPresetDoc]
  /// that doesn't carry one yet. See the v11 block for the rationale.
  Future<void> _addFixedStundenRuleToPresets(DartCouchDb db) async {
    final result =
        await db.query('stundenplanner/planPresets', includeDocs: true);
    for (final row in result?.rows ?? const []) {
      final doc = row.doc;
      if (doc is! PlanPresetDoc) continue;
      final hasRule =
          doc.constraints.any((c) => c.spec['type'] == 'fixedStunden');
      if (hasRule) continue;
      await db.put(doc.copyWith(constraints: [
        ...doc.constraints,
        PresetConstraint(spec: const {'type': 'fixedStunden'}, enabled: true),
      ]));
    }
  }

  /// Non-destructive fold-forward for the presets migration: if the DB carries
  /// any **user**-authored `planConstraint` docs (from the retired always-on
  /// model), snapshot the current *enabled* constraint set into one saved
  /// [PlanPresetDoc] "Übernommene Regeln" so no hand-written rule is lost. Keyed
  /// by a deterministic id so re-running is a no-op; the old `planConstraint`
  /// docs are left untouched (inert). When only untouched system defaults exist,
  /// nothing is written — the virtual "Standard" preset reproduces them.
  Future<void> _foldConstraintsIntoPreset(DartCouchDb db) async {
    const presetId = 'planpreset-migrated-constraints';
    if (await db.getRaw(presetId) != null) return; // already folded

    final result =
        await db.query('stundenplanner/planConstraints', includeDocs: true);
    final docs = [
      for (final row in result?.rows ?? const [])
        if (row.doc is PlanConstraintDoc) row.doc as PlanConstraintDoc,
    ];
    final hasUserRule = docs.any((d) => d.origin == 'user');
    if (!hasUserRule) return;

    final constraints = [
      for (final d in docs)
        if (d.enabled) PresetConstraint(spec: d.spec, enabled: true),
    ];
    await db.put(PlanPresetDoc(
      id: presetId,
      name: 'Übernommene Regeln',
      constraints: constraints,
    ));
  }

  /// Seeds the school-wide automatic-plan default rules, keyed by stable
  /// [PlanConstraintDoc.systemKey] so re-running is a no-op and a planner who
  /// disabled or removed one keeps that choice. Each `spec` is a
  /// `ConstraintSpec.toJson()` map (the planner-layer vocabulary), written here
  /// as raw JSON to keep the migration free of a planner dependency.
  Future<void> _seedPlanConstraintDefaults(DartCouchDb db) async {
    Future<void> seed(String key, Map<String, dynamic> spec) async {
      final id = PlanConstraintDoc.systemDocId(key);
      if (await db.getRaw(id) == null) {
        await db.put(PlanConstraintDoc(
          id: id,
          spec: spec,
          origin: 'system',
          systemKey: key,
        ));
      }
    }

    // "Klassen beginnen in der 1. Stunde, wenn nicht ausgenommen."
    await seed('startsAtFirstSlot', {'type': 'startsAtFirstSlot'});
    // "Klassen haben keine Freistunden zwischendurch."
    await seed('noGaps', {'type': 'noGaps'});
    // "Stunden möglichst gleichmäßig über die Tage verteilen."
    await seed('spreadEvenly', {'type': 'spreadEvenly', 'weight': 1});
    // "Lehrkräfte haben höchstens 2 Freistunden pro Tag."
    await seed('maxGapsPerDay', {'type': 'maxGapsPerDay', 'maxGaps': 2});
    // "Unterricht in Doppelstunden (Dreierblock bei ungerader Anzahl)."
    await seed('doppelstunden', {'type': 'doppelstunden'});
    // "Klassen haben an jedem Unterrichtstag mindestens 4 Stunden."
    await seed('minPerDay', {'type': 'minPerDay', 'min': 4});
  }

  /// Seeds the three predefined attribute categories and their entries.
  /// Idempotent: any pre-existing doc with the same id is skipped, so a
  /// user who already renamed "Halbjahr" → "Semester" keeps their edit.
  Future<void> _seedAttributeDefaults(DartCouchDb db) async {
    Future<void> seedCategory(
      String id,
      String name,
      double order,
      List<({String id, String name, double factor, double order})> entries,
    ) async {
      if (await db.getRaw(id) == null) {
        await db.put(
          AttributeCategory(id: id, name: name, order: order),
        );
      }
      for (final e in entries) {
        if (await db.getRaw(e.id) == null) {
          await db.put(
            Attribute(
              id: e.id,
              categoryId: id,
              name: e.name,
              factor: e.factor,
              order: e.order,
            ),
          );
        }
      }
    }

    await seedCategory(
      'attrcat-halbjahr',
      'Halbjahr',
      1,
      [
        (id: 'attr-halbjahr-1', name: '1.Hj', factor: 0.5, order: 1),
        (id: 'attr-halbjahr-2', name: '2.Hj', factor: 0.5, order: 2),
      ],
    );
    await seedCategory(
      'attrcat-woche',
      'Woche',
      2,
      [
        (id: 'attr-woche-a', name: 'A-W', factor: 0.5, order: 1),
        (id: 'attr-woche-b', name: 'B-W', factor: 0.5, order: 2),
      ],
    );
    await seedCategory(
      'attrcat-ausbildungsjahr',
      'Ausbildungsjahr',
      3,
      [
        (id: 'attr-ausbjahr-1', name: '1', factor: 0.33, order: 1),
        (id: 'attr-ausbjahr-2', name: '2', factor: 0.33, order: 2),
        (id: 'attr-ausbjahr-3', name: '3', factor: 0.33, order: 3),
        (id: 'attr-ausbjahr-4', name: '4', factor: 0.15, order: 4),
      ],
    );
  }
}
