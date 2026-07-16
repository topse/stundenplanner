import 'package:dart_mappable/dart_mappable.dart';
import 'package:dart_couch/dart_couch.dart';

part 'user_plan_settings.mapper.dart';

/// Per-user planning UI settings — the single per-user "read on open" prefs doc
/// (the only other per-user doc, [UserWallLayout], is separate because it is
/// live-synced across devices via a view). Holds the automatic Planer sidebar's
/// [activePresetId] (so a re-open restores which preset was active) and
/// [autosave] preference (recalled for every preset), **and** the Vorplanung
/// matrix's four Gewichte/Ist checkbox states ([matrixWeightCells] /
/// [matrixWeightSums] / [matrixIstCells] / [matrixIstSums]). The **class
/// selection is not** stored here — it belongs to the active preset (see
/// [selectedKlasseIds]); the virtual Standard preset owns none and so always
/// opens empty (a careless confirm can't replan the whole school — §10.7). The
/// generation **mode** is preset state too ([PlanPresetDoc.mode]), not here.
///
/// One doc per user (id pattern `userPlanSettings-<base64url(username)>` via
/// [UserPlanSettingsRepository.docIdFor]). Looked up by that deterministic id —
/// no view, because only the owning user writes it and we read it once when a
/// screen opens (no cross-device live sync needed, unlike [UserWallLayout]).
/// Replicates with the schuljahr db so the settings follow the user across
/// devices. An absent doc = "no remembered settings" = the field defaults.
@MappableClass(discriminatorValue: 'userPlanSettings')
class UserPlanSettings extends CouchDocumentBase with UserPlanSettingsMappable {
  @MappableField()
  final String username;

  /// **Legacy — no longer written or applied.** Class selection is now owned by
  /// the active [PlanPresetDoc] (a saved preset carries its own `klasseIds`; the
  /// virtual Standard preset starts empty). The sidebar writes this empty and
  /// ignores it on load, so the Planer never silently preselects classes on a
  /// fresh open. Kept only so old docs still decode.
  @MappableField()
  final List<String> selectedKlasseIds;

  /// The last-used free-text planning rules ("Klasse 10a keine Freistunden",
  /// …) the LLM translated into constraints. Remembered so a re-run pre-fills
  /// them — same fast-recalculation goal as the selection. Empty = no rules.
  @MappableField()
  final String nlConstraints;

  /// Id of the [PlanPresetDoc] the user last had active in the Planer sidebar,
  /// so a re-open (or another device) restores it. `null` = the virtual
  /// built-in "Standard" preset (which is not stored as a doc).
  @MappableField()
  final String? activePresetId;

  /// Per-user preference: when true, the Planer sidebar autosaves every edit to
  /// the active **saved** preset (debounced), with no manual "Speichern". It is
  /// a user setting — recalled for whatever preset is active — **not** a
  /// property of any preset (the virtual Standard preset is never stored, so it
  /// has no effect there). Defaults on; absent on old docs → decodes to `true`.
  @MappableField()
  final bool autosave;

  /// Vorplanung-matrix "Gewichte" checkbox for the **cells** — weight the
  /// per-teacher cell values (raw count vs. weighted hours). Default off.
  @MappableField()
  final bool matrixWeightCells;

  /// Vorplanung-matrix "Gewichte" checkbox for the **sums** — weight the
  /// teacher-header column totals. Default on (the totals are compared against
  /// `weeklyHours` soll, so weighted is the useful default).
  @MappableField()
  final bool matrixWeightSums;

  /// Vorplanung-matrix "Ist-Werte" checkbox for the **cells** — show
  /// `planned / real` in each cell. Default on.
  @MappableField()
  final bool matrixIstCells;

  /// Vorplanung-matrix "Ist-Werte" checkbox for the **sums** — show the second
  /// `Ist: …` placed-total line under each teacher header. Default on.
  @MappableField()
  final bool matrixIstSums;

  UserPlanSettings({
    required this.username,
    this.selectedKlasseIds = const [],
    this.nlConstraints = '',
    this.activePresetId,
    this.autosave = true,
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

  static final fromMap = UserPlanSettingsMapper.fromMap;
  static final fromJson = UserPlanSettingsMapper.fromJson;
}
