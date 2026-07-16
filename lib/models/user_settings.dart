import 'dart:convert';

import 'package:dart_mappable/dart_mappable.dart';
import 'package:dart_couch/dart_couch.dart';

// Full import (not `show AnchorRef`) so the generated part can reach
// `AnchorRefMapper` / `AnchorRefCopyWith`.
import 'user_wall_layout.dart';

part 'user_settings.mapper.dart';

/// The **single** per-user settings document — one doc per user, live-synced
/// across that user's devices (a [LiveDocHandle] in `UserSettingsService`
/// watches it by id and merges concurrent per-field edits).
///
/// It consolidates what used to be two separate docs plus the Vorplanung-matrix
/// view preferences:
/// - **Wall layout** ([klassenOrder] / [lehrerOrder] / [raumOrder] /
///   [hybridLayout]) — was `userWallLayout`.
/// - **Planer sidebar** ([activePresetId] / [autosave]) — was `userPlanSettings`
///   (with the legacy [selectedKlasseIds] / [nlConstraints], kept for decode).
/// - **Vorplanung matrix** ([matrixWeightCells] / [matrixWeightSums] /
///   [matrixIstCells] / [matrixIstSums]) — the four Gewichte/Ist checkboxes.
///
/// Addressed by the deterministic [docIdFor]. The two legacy docs are folded in
/// once, lazily, by `UserSettingsService.start` and then left inert.
@MappableClass(discriminatorValue: 'userSettings')
class UserSettings extends CouchDocumentBase with UserSettingsMappable {
  @MappableField()
  final String username;

  // ── Wall layout (was UserWallLayout) ────────────────────────────────────────

  /// Klasse ids in user-defined column order for the Klassen preset. Empty →
  /// alphabetic default (newly created klassen auto-append at render time).
  @MappableField()
  final List<String> klassenOrder;

  @MappableField()
  final List<String> lehrerOrder;

  @MappableField()
  final List<String> raumOrder;

  /// Curated mixed-kind list for the Custom preset (does **not** auto-append
  /// new anchors).
  @MappableField()
  final List<AnchorRef> hybridLayout;

  // ── Planer sidebar (was UserPlanSettings) ───────────────────────────────────

  /// Id of the last-active `PlanPresetDoc` (null = the virtual Standard preset).
  @MappableField()
  final String? activePresetId;

  /// Planer autosave preference (recalled for whatever preset is active).
  @MappableField()
  final bool autosave;

  /// **Legacy** — class selection now belongs to the active preset. Written
  /// empty, ignored on load; kept so old data decodes.
  @MappableField()
  final List<String> selectedKlasseIds;

  /// **Legacy** — the last free-text planning rules. Kept for old-doc decode.
  @MappableField()
  final String nlConstraints;

  // ── Vorplanung matrix view (new) ────────────────────────────────────────────

  /// "Gewichte" for the matrix **cells** — weight the per-teacher cell values.
  /// Default off.
  @MappableField()
  final bool matrixWeightCells;

  /// "Gewichte" for the matrix **sums** — weight the teacher-header totals.
  /// Default on (the totals are compared against `weeklyHours` soll).
  @MappableField()
  final bool matrixWeightSums;

  /// "Ist-Werte" for the matrix **cells** — show `planned / real`. Default on.
  @MappableField()
  final bool matrixIstCells;

  /// "Ist-Werte" for the matrix **sums** — show the `Ist: …` header line.
  /// Default on.
  @MappableField()
  final bool matrixIstSums;

  UserSettings({
    required this.username,
    this.klassenOrder = const [],
    this.lehrerOrder = const [],
    this.raumOrder = const [],
    this.hybridLayout = const [],
    this.activePresetId,
    this.autosave = true,
    this.selectedKlasseIds = const [],
    this.nlConstraints = '',
    this.matrixWeightCells = false,
    this.matrixWeightSums = true,
    this.matrixIstCells = true,
    this.matrixIstSums = true,
    super.id,
    super.rev,
    super.attachments,
    super.revisions,
    super.revsInfo,
    super.deleted,
    super.unmappedProps,
  });

  /// Deterministic doc id for [username] (base64-url so `.` / `/` in a username
  /// don't leak into the id).
  static String docIdFor(String username) {
    final slug = base64Url.encode(utf8.encode(username)).replaceAll('=', '');
    return 'userSettings-$slug';
  }

  static final fromMap = UserSettingsMapper.fromMap;
  static final fromJson = UserSettingsMapper.fromJson;
}
