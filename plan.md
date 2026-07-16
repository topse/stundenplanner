# Planer "Vibe Planning" — Implementation Plan

Improvement roadmap for the automatic-plan feature (CLAUDE.md §"Automatic plan
generation"), turning the PlannerSidebar from a dialog-launcher into an
interactive planning conversation. Grew out of the 2026-07 feature review; the
review's correctness fixes (rules-in-edits, room catalog, conflict-tolerant
writes, dialog wording, dedup) are already merged and are **not** part of this
plan.

## How to use this document

- Each item is a **self-contained implementation brief**: an agent (or a
  session) should be able to implement it from the brief + CLAUDE.md alone.
  Hand one item to one agent; don't split an item across agents.
- Update the **status table** below when starting/finishing an item
  (`todo → in progress → review → done`, add the PR/commit).
- Every item ends with **acceptance criteria** — the implementing agent must
  demonstrate them (test, or a described manual verification) before marking
  review.
- Non-negotiable guardrails for every item, from CLAUDE.md:
  - §⚑1 UX: same gesture → same outcome across all four presets; touch-first
    (deployed web + touchscreen, no keyboard/hover assumptions).
  - §⚑2 Data: every plan write goes through `TimetableDataModel.
    applyGeneratedPlan` as one undo entry, behind a diff-confirm. Never add a
    parallel write path.
  - Trust boundary: the LLM only translates/narrates; all structured output is
    re-parsed locally (`ConstraintParser` / `parseEditSpecs`).
  - Stable widget-tree shape in cell builders (Engineering Principle 7) and the
    Draggable depth invariant — conditional overlays are later children of an
    always-present Stack, never wrappers.
  - Flat JSON schemas only (**never `oneOf`**) — local grammar-constrained
    models break on unions.
  - Run `flutter analyze` + the planner test suites
    (`test/planner`, `test/wall/plan_generation_test.dart`) before review.

## Status

| # | Item                                   | Phase | Effort | Depends on | Status | Ref |
|---|----------------------------------------|-------|--------|------------|--------|-----|
| 1 | Targeted rule-relax on infeasibility   | A     | S      | —          | review |     |
| 2 | Inline solve progress + cancel         | A     | M      | —          | review |     |
| 3 | Rule-from-gesture (wall context menu)  | A     | S      | —          | review |     |
| 4 | Sidebar chat transcript                | B     | M      | —          | review |     |
| 5 | Auto-classified chat intent            | B     | S      | 4          | review |     |
| 6 | Multi-turn chat context                | B     | M      | 4          | review |     |
| 7 | Wall ghost preview of proposals        | C     | L      | —          | review | |
| 8 | Rule-lint badges on the wall           | C     | M      | needs design decision | on hold | |
| 9 | Plan Q&A (questions about placements)  | C     | M      | 4 (nice-to-have) | review | |

Effort: S ≈ ≤1 day, M ≈ 2–3 days, L ≈ a week. Phases are the recommended
order (A = friction removal, B = conversation, C = trust); items within a
phase are independent unless noted.

---

## Phase A — Quick wins

### Item 1: Targeted rule-relax on infeasibility

**Problem.** On an infeasible solve, `solvePreviewApply` names the minimal
conflicting rule set but only offers "Ohne Regeln planen" — all or nothing.
The sidebar already has per-rule enable toggles; the infeasibility core
already names specific rules. Connect them.

**Design.**
- `analyzeInfeasibilityInIsolate` returns `List<String>` **labels**. To offer
  a disable button we must map a core label back to its `PlanConstraintDoc`.
  Build the map on the caller side: for each enabled doc, compile its spec
  *individually* (`compileConstraintSpecs([spec], …)`) and record every
  produced constraint label → doc. One spec can emit many constraints with the
  same label (e.g. `doppelstunden` → many `Consecutive`) — that's fine, the
  label is the join key. Ad-hoc specs (currently none in the sidebar path) and
  structural labels simply won't match a doc.
- Replace `_confirmRelax` ([generate_plan_flow.dart](lib/screens/wall/generate_plan_flow.dart))
  with a dialog listing the core: each label that maps to a persisted doc gets
  a **"Diese Regel deaktivieren"** action; footer keeps **"Alle Regeln
  ignorieren und planen"** (the old behaviour, needed for ad-hoc/unmatched
  cores) and **Abbrechen**.
- Disabling = `upsert(doc.copyWith(enabled: false))` via
  `saveToleratingConflict` (tier-3 write; the sidebar list updates via
  `watchAll`). Then **automatically re-run** the solve with the reduced rule
  set (loop back into the existing solve path — recursion depth is bounded by
  the number of enabled rules).
- Files: [generate_plan_flow.dart](lib/screens/wall/generate_plan_flow.dart)
  (`solvePreviewApply`, relax dialog),
  [plan_generation_service.dart](lib/planner/plan_generation_service.dart)
  (label→doc map helper, unit-testable),
  [plan_constraint_repository.dart](lib/db/repositories/plan_constraint_repository.dart)
  (no change expected).

**Acceptance criteria.**
- Infeasible run whose core names a persisted rule → dialog offers disabling
  exactly the named rule(s); tapping one persists `enabled: false` (visible in
  the sidebar) and re-solves without further input.
- Core that names no persisted rule (structural) → unchanged generic message.
- Unit test for the label→doc mapping incl. the multi-constraint-per-spec case.

**Evidence (implemented, in review).**
- Mapping: `constraintDocsByLabel` + `_syntheticUnitIdsFor` (top-level, pure)
  and `loadConstraintDocs()` in `lib/planner/plan_generation_service.dart`.
  Handles the per-room union (compiles room groups through the production
  compiler so the merged label matches) and blueprint-bound specs (synthetic
  unit ids). Soft/disabled/malformed docs excluded.
- Flow: `solvePreviewApply` infeasibility branch is now a relax **loop**
  (`_RelaxChoice` = `_DisableRule` / `_PlanWithoutRules`); each disable writes
  `enabled: false` via `saveToleratingConflict` (tier-3), reloads stored
  specs, and re-solves automatically. Structural core (empty) still exits with
  the generic message; "Ohne Regeln planen" retained as fallback.
- Dialog: `_confirmRelax` lists the core with per-rule "Deaktivieren" buttons
  for mapped labels (`lib/screens/wall/generate_plan_flow.dart`).
- Tests: `test/planner/relax_mapping_test.dart` — 7 cases incl. real-compile
  label round-trips for `doppelstunden` (many constraints per spec) and the
  unioned `roomAvailability` (merged label → both docs). `flutter analyze`
  clean; `flutter test test/planner test/wall/plan_generation_test.dart`
  all green (177). Manual wall run of an actual infeasible solve still pending.

### Item 2: Inline solve progress + cancel ("stop & use best")

**Problem.** `_withProgress` is a non-dismissible modal with no cancel; the
solve isolate can't be stopped. A long/hung solve traps the user (touch
deployment has no escape hatch).

**Design.**
- **Heartbeats carry the incumbent.** Extend the isolate protocol in
  [plan_solve_isolate.dart](lib/planner/plan_solve_isolate.dart): whenever the
  solver finds a *new best* solution, send `(steps, bestCost, placements)` —
  not just the numbers. The main isolate retains the last incumbent. (The
  solver is anytime branch-and-bound; the incumbent is always a *feasible,
  hard-constraint-satisfying* plan.)
- **Cancel = `Isolate.kill`.** Two buttons while solving: **Abbrechen**
  (kill, discard) and **„Beste bisher verwenden"** (kill, then continue the
  normal preview/diff-confirm flow with the retained incumbent) — the latter
  enabled only once an incumbent exists. Web (`compute` fallback) cannot
  cancel: hide both buttons on web, keep the ticker.
- **Move progress into the sidebar.** While `_busy`, the Berechnen button area
  becomes a progress row (elapsed, steps, best cost, the two buttons). The
  wall stays interactive (no modal barrier). Guard: disable a *second*
  concurrent solve; wall edits during a solve are acceptable — the diff-confirm
  re-reads live state at apply time via `applyGeneratedPlan`'s optimistic path,
  and stale proposals surface in the diff numbers. Keep the *edit-intent*
  re-solve on the existing modal for now (it is short); only Berechnen moves.
- Files: [plan_solve_isolate.dart](lib/planner/plan_solve_isolate.dart),
  [plan_generation_service.dart](lib/planner/plan_generation_service.dart)
  (`solve`/`solveAdjust` expose cancel handle + incumbent),
  [planner_sidebar.dart](lib/widgets/planner_sidebar.dart) (progress row),
  [generate_plan_flow.dart](lib/screens/wall/generate_plan_flow.dart)
  (`solvePreviewApply` accepts an externally-produced proposal / cancel token).

**Acceptance criteria.**
- Berechnen shows inline progress (elapsed/steps/best cost) with the wall
  still pannable; Abbrechen ends the run with no write and no dialog debris.
- "Beste bisher verwenden" yields the normal diff-confirm with the incumbent;
  applying it is one undo entry.
- Killing mid-run leaks no ports/isolates (verify via repeated runs).
- Web build compiles; cancel affordances hidden there.

**Evidence (implemented, in review).**
- Solver: `TimetableSolver.onIncumbent` fires on every new best complete plan
  (`lib/planner/solver/timetable_solver.dart`); always hard-constraint-feasible.
- Isolate: incumbents cross the port as `(cost, placements)` records;
  `SolveCancelToken` (reactive `incumbent` notifier, pre-attach cancel
  buffered) kills the isolate and completes the pending future with the
  incumbent (`useBest`) or throws `SolveCancelled`
  (`lib/planner/plan_solve_isolate.dart`). Web `compute` path unchanged
  (token never attaches).
- Service: `solve` / `solveAdjust` forward `cancelToken`; the incumbent flows
  through the *normal* result mapping, so "Beste verwenden" reuses the whole
  preview/diff/apply tail unchanged (one undo entry).
- Flow: `solvePreviewApply` takes a `SolveDriver`; the relax loop re-invokes
  it, so cancel works on every re-solve pass. Modal `_runSolve` remains the
  fallback driver (and stays for the chat-edit path, per the brief).
- Sidebar: `_driveSolve` + progress row in `_calculateBar`
  (`LinearProgressIndicator`, elapsed/steps/best-cost line, Abbrechen +
  "Beste verwenden" — the latter enabled reactively on first incumbent,
  both hidden on web via `kIsWeb`).
- Tests: `test/planner/solve_cancel_test.dart` — pre-attach cancel throws
  `SolveCancelled`; incumbent record round-trips the isolate port and
  `cancel(useBest)` completes with a full feasible plan; token-less run
  unchanged. `flutter analyze` clean; planner + plan-generation suites green.
  Pending manual: wall-interactivity while solving + repeated-cancel leak
  check on a real device run.

### Item 3: Rule-from-gesture (wall context menu → prefilled rule)

**Problem.** Rules must be typed from memory. The wall already knows the
teacher/klasse/slot the user is pointing at.

**Design.**
- New context-menu entry **„Planungsregel…"** in `_showPlaettchenContextMenu`
  ([_plaettchen_shared.dart](lib/screens/wall/_plaettchen_shared.dart)),
  offered identically for singles/runs/all anchor kinds (§⚑1). Submenu of
  templates resolved from the hit-tested stunde:
  - „{Lehrer} nie {Tag} {N}. Stunde" → prefill `"Herr/Frau X nicht {Tag} in
    der {N}. Stunde"`,
  - „{Lehrer} hat {Tag} frei",
  - „{Klasse} nie {Tag} {N}. Stunde".
- The entry **prefills the sidebar chat** (intent = Regel) and opens the
  sidebar if closed — the user still confirms via the normal translate+confirm
  path (keeps the trust boundary; no direct spec construction from the menu,
  so the same validation/label/confirm UX applies).
- Wiring: new `AppEvents` portal (`openPlannerWithRuleText:
  ValueNotifier<String?>` or a callback notifier, mirroring
  `openPlanGenerator`), published by `_WallBody`, consumed by
  [wall_screen.dart](lib/screens/wall/wall_screen.dart) (opens sidebar) and
  [planner_sidebar.dart](lib/widgets/planner_sidebar.dart) (sets `_chat.text`,
  `_intent = rule`).
- Files: [_plaettchen_shared.dart](lib/screens/wall/_plaettchen_shared.dart),
  [wall_screen.dart](lib/screens/wall/wall_screen.dart),
  [planner_sidebar.dart](lib/widgets/planner_sidebar.dart), `AppEvents`.

**Acceptance criteria.**
- Right-click *and* touch-tap menu on any Plättchen (all presets) shows the
  entry; choosing a template opens the sidebar with the German sentence
  prefilled and Regel intent selected; sending it round-trips to the expected
  spec (manual check with a configured provider, or assert the prefill text).
- No behaviour change for the existing menu entries.

**Evidence (implemented, in review).**
- Menu: "Planungsregel…" entry in `_showPlaettchenContextMenu`
  (`lib/screens/wall/_plaettchen_shared.dart`), unconditional so it appears
  identically on every anchor kind and cell shape (§⚑1; both right-click and
  touch-tap reach the same menu). `_pickPlanRuleTemplate` offers three
  sentences resolved from the hit-tested stunde (teacher-forbid-slot,
  teacher-day-off, class-forbid-slot; full weekday names, 1-based slots,
  shortName/klasse names = what the LLM catalog resolves).
- Wiring: simpler than briefed — new `AppEvents.plannerRulePrefill`
  (`lib/wall/app_events.dart`) carries the sentence; the menu then invokes
  the **existing** `openPlanGenerator` portal to open the sidebar, so
  `wall_screen.dart` needed no change. The sidebar consumes the prefill in
  `initState` + listener (`_onRulePrefill`: sets chat text + Regel intent,
  clears the portal so remounts don't replay).
- Trust boundary intact: text-only prefill; the rule still passes
  translate + confirm before persisting.
- Verified: `flutter analyze` clean, **full** test suite green (472 tests,
  incl. the wall widget tests covering the context menu). Pending manual:
  live round-trip with a configured provider.

---

## Phase B — The sidebar becomes a conversation

### Item 4: Sidebar chat transcript

**Problem.** Every exchange evaporates into modals: interpreted rules,
edit diffs, Q&A answers, solve outcomes. No history = no conversation.

**Design.**
- In-memory, session-only transcript in `_PlannerSidebarState`:
  `List<ChatEntry>` where `ChatEntry` is a small sealed type —
  `UserMessage`, `RuleResult` (saved/skipped labels), `EditResult` (applied
  edit labels + counts), `Answer` (streaming text, `done` flag),
  `SolveResult` (feasible/infeasible/applied summary), `ErrorEntry`.
- Rendered as a scrollable list **between the constraint list and the chat
  input** (the middle `ListView` gains the transcript section, or the layout
  flips to transcript-dominant with Modus/Klassen/Regeln collapsible —
  implementer's choice, but the constraint list must stay reachable).
- **Q&A streams inline**: replace the `_StreamingAnswerDialog` call site with
  an `Answer` entry updated via `onDelta` (delete the dialog when unused).
- **Confirm dialogs stay** (diff-confirm is load-bearing, §⚑2); after each
  action its outcome is *also* appended to the transcript, so dismissing the
  dialog doesn't lose the information.
- Auto-scroll to bottom on append; entries carry timestamps; a small „Leeren"
  affordance clears the session.
- Files: [planner_sidebar.dart](lib/widgets/planner_sidebar.dart) (main),
  [generate_plan_flow.dart](lib/screens/wall/generate_plan_flow.dart)
  (helpers return structured outcomes where they currently only show dialogs —
  e.g. `solvePreviewApply` already returns `bool`; extend to a small result
  record instead of widening side channels).

**Acceptance criteria.**
- Sending a rule / edit / question each appends the user message + a typed
  result card; the Q&A answer visibly streams into the card.
- Berechnen outcomes (applied / infeasible / cancelled) appear as entries.
- Transcript survives switching intents and closing/reopening dialogs, resets
  on sidebar unmount (wall remount is acceptable loss).
- Widget test: transcript accumulates entries in order for a scripted
  rule-add (mock provider or injected result).

**Evidence (implemented, in review).**
- New `lib/widgets/planner_transcript.dart`: sealed `ChatEntry`
  (`UserChatMessage` / `RuleResultEntry` / `EditResultEntry` / `AnswerEntry` /
  `SolveResultEntry` / `ErrorEntry`, timestamps preserved across streaming
  replaces), `TranscriptController` (add / replaceLast / clear), and the
  `PlannerTranscript` renderer (chat-style cards; user bubble right-aligned).
- Sidebar: "Verlauf" section at the end of the scrollable (auto-scroll on
  append; "Leeren" affordance), entries appended for every chat intent and
  every Berechnen outcome. Q&A streams **inline** via `_streamAnswer`
  (`AnswerEntry` replaced per delta); the modal `_StreamingAnswerDialog` +
  `answerConstraintQuestion` are deleted.
- Structured outcomes: `solvePreviewApply` returns `PlanFlowResult`
  (`applied`/`nothingToPlan`/`infeasible`/`aborted` + counts);
  `applyEditFromText` returns applied edit labels + counts (null when nothing
  applied). Confirm dialogs unchanged (§⚑2) — outcomes are *additionally*
  logged to the transcript.
- Tests: `test/wall/planner_transcript_widget_test.dart` — empty hint,
  scripted exchange accumulates in rendered order, streaming replaces the
  trailing entry in place, clear resets. Full suite green (476).
  Pending manual: streamed answer look-and-feel with a live provider.

### Item 5: Auto-classified chat intent

**Problem.** The Regel / Plan ändern / Frage segmented button makes the user
classify their own message.

**Design.**
- **Two-step, not union-schema** (flat-schema rule): a cheap classify call
  with schema `{ "intent": "rule" | "edit" | "question" }` (single enum
  field — flat, strict-safe), then the existing per-intent call. Latency cost
  is one small round-trip; acceptable, and local models handle it.
- New prompt `intentClassificationSystemPrompt` in
  [llm_prompts.dart](lib/planner/llm/llm_prompts.dart) (German, 3 labelled
  examples per intent, "answer with the single field"). New
  `ConstraintTranslator.classifyIntent(text)` with local re-validation
  (unknown value → fall back to asking the user via the segmented button).
- UI: the segmented button gains an **„Auto"** default state; explicit
  selection overrides classification for that message and stays sticky until
  reset to Auto. Show the classified intent on the transcript entry ("als
  Regel erkannt") so misclassification is visible and correctable.
- Files: [llm_prompts.dart](lib/planner/llm/llm_prompts.dart),
  [constraint_translator.dart](lib/planner/llm/constraint_translator.dart),
  [planner_sidebar.dart](lib/widgets/planner_sidebar.dart).

**Acceptance criteria.**
- Auto mode routes the three example-style messages to the right handler
  (goldens against the classify prompt with a mocked provider; live check via
  [tool/llm_smoke.dart](tool/llm_smoke.dart) extension).
- Unknown/failed classification degrades to the manual segmented choice with
  a clear hint, never a silent wrong action.

**Evidence (implemented, in review).**
- `intentClassificationSystemPrompt` + `intentClassificationJsonSchema()` in
  `lib/planner/llm/llm_prompts.dart` (single-enum flat schema, strict-safe;
  9 German examples; instructs follow-ups to inherit the prior intent).
- `ConstraintTranslator.classifyIntent` (`ChatIntentKind`): local
  re-validation, off-vocabulary → null.
- Sidebar: `_ChatIntent.auto` is the new default segment ("Auto" / "Regel" /
  "Ändern" / "Frage"); `_classifyIntent` snacks and stops on null/`LlmException`
  (never a silent wrong action); transcript user bubbles are tagged
  "… · Auto" so a misclassification is visible; the rule-from-gesture prefill
  still forces the explicit Regel segment.
- Tests: `test/planner/chat_history_intent_test.dart` — all three vocabulary
  values map, off-vocabulary degrades to null, history forwarded. Full suite
  green (485). Live-provider round-trip pending manual.

### Item 6: Multi-turn chat context

**Problem.** Follow-ups ("und dienstags auch", "nur für die 10b") need prior
turns; every call today is single-shot.

**Design.**
- Extend `LlmRequest` with `history: List<(role, text)>` (user/assistant
  pairs); both providers map it to their messages array (Claude `messages`,
  OpenAI-compatible `messages`). The static system prompt stays first and
  cacheable (`cache_control` placement unchanged — history goes *after* the
  cached block).
- Source of history = the Item-4 transcript: last N (default 6) user+result
  turns, serialized compactly (result cards → their German labels, not raw
  JSON). Applies to `translate`, `translateEdits`, `answerQuestion`.
- The trust boundary is unchanged: history only adds context; outputs are
  still schema-bound and re-parsed.
- Files: [llm_provider.dart](lib/planner/llm/llm_provider.dart) (+ both
  provider impls), [constraint_translator.dart](lib/planner/llm/constraint_translator.dart),
  [planner_sidebar.dart](lib/widgets/planner_sidebar.dart) (history assembly).

**Acceptance criteria.**
- Provider unit tests: history serializes into the correct wire format for
  both providers; system block stays first.
- Manual: "Herr Müller nicht montags 1. Stunde" → confirm → "und dienstags
  auch" yields a `forbidSlot` for Tuesday for the same teacher (live smoke).

**Evidence (implemented, in review).**
- `LlmRequest.history: List<LlmTurn>` with a documented contract (strictly
  alternating, starts user / ends assistant — Anthropic rejects
  non-alternating roles). Both providers insert the turns between the system
  block and the current user message (`claude_provider.dart` `_buildBody`
  covers stream + non-stream; `openai_compatible_provider.dart` both paths).
  The Claude cacheable system prefix is untouched.
- `historyFromEntries` (`lib/widgets/planner_transcript.dart`): transcript →
  compact German turns (result cards become label lines; streaming answers
  skipped), consecutive same-role merged, tail `maxTurns` (default 6), edges
  trimmed to honour the contract.
- Threaded through `translate` / `translateEdits` / `answerQuestion` /
  `classifyIntent` and the flow helpers (`translateAndConfirmRules`,
  `applyEditFromText`); the sidebar captures history *before* appending the
  current message.
- Tests: `test/planner/chat_history_intent_test.dart` — serialization rules
  (mapping, merge, trim, maxTurns re-trim) and exact wire format for both
  providers (Claude: system as separate cacheable block; OpenAI: system
  message first). Full suite green (485). Live follow-up smoke pending manual.

---

## Phase C — Trust builders

### Item 7: Wall ghost preview of proposals

**Problem.** The diff-confirm shows counts, not consequences. A planner can't
judge "37 Stunden platziert" without seeing where they land.

**Design sketch** (largest item; implementer should sub-plan):
- New preview state on `_WallUiState`: `ValueNotifier<PlanPreview?>` where
  `PlanPreview` maps `CellKey → PreviewCellChange`
  (`created | movedIn(fromKey) | movedOut(toKey) | deleted`), derived from a
  `PlanProposal` (planned docs with existing ids = moves; fresh ids = creates;
  `replacing` = deletes). Build the derivation as a pure function with unit
  tests ([lib/wall/](lib/wall/) or [lib/planner/](lib/planner/), Flutter-free).
- Rendering follows the drag-session pattern (`ui.dragSession` is the
  precedent for a wall-wide transient mode): cells read the notifier they
  already rebuild on; ghost visuals are **later children of the existing
  always-present Stacks** in `_EmptyCell` / `_OccupiedCell` (tree-shape
  invariant, Draggable depth invariant). Reuse the established ghost language
  (`isCoupledPartnerGhostTarget` drop-marker style) — ghost Plättchen body at
  target cells, dimmed/struck source cells, red-tinted deletions.
- Flow change in `solvePreviewApply` / `applyEditFromText`: instead of the
  count-only `AlertDialog`, enter **preview mode** — wall shows ghosts, a
  floating confirm bar (matching `WallToolbar` styling) shows the counts +
  **Anwenden / Abbrechen**. Apply path unchanged (`service.apply`, one undo
  entry). Esc/Abbrechen clears the notifier. While preview is active, drags
  are suppressed (read `previewActive` where drag sessions start).
- Hidden columns holding affected cells: append transient reveal columns like
  `revealedAnchorsForHover` does (cosmetic only, cleared with the preview).
- Preview must tolerate concurrent remote changes: a remote change to any
  affected id cancels the preview with a snackbar (mirror `WallHistory.
  noteRemoteChange`'s philosophy).
- Files: [wall_screen.dart](lib/screens/wall/wall_screen.dart) (`_WallUiState`,
  confirm bar), [_single_cell.dart](lib/screens/wall/_single_cell.dart),
  [_grid_body.dart](lib/screens/wall/_grid_body.dart), new pure
  `plan_preview.dart`, [generate_plan_flow.dart](lib/screens/wall/generate_plan_flow.dart).

**Acceptance criteria.**
- A generate/edit proposal renders every create/move/delete on the wall
  before anything is written; Anwenden commits exactly the previewed set as
  one undo entry; Abbrechen leaves zero trace.
- Same rendering across all four presets (fan-out across anchor kinds:
  a moved stunde ghosts in Klassen, Lehrer *and* Raum columns).
- Drag start is blocked during preview with a visible hint, not silently.
- Perf: preview on/off does not rebuild cells unaffected by the proposal
  (spot-check with the existing drag-start perf log pattern).
- Unit tests for the proposal→PreviewCellChange derivation (move vs create vs
  delete, coupled groups, multi-teacher cells).

**Evidence (implemented, in review).**
- Pure derivation: new `lib/wall/plan_preview.dart` — `buildPlanPreview`
  (planned/replacing → `Map<CellKey, PreviewCellChange>` with
  `created`/`movedIn`/`movedOut`/`deleted` entries; existing-id = move,
  fresh-id = create, replacing expanded **group-atomically to coupling
  partners** mirroring `applyGeneratedPlan`; unchanged planned docs skipped).
  Every change fans out to klasse + lehrer + effective-raum cell keys, so the
  ghosts render identically on all four presets. `previewRevealAnchors` is the
  reveal counterpart (kind-aware: reveals hidden anchors of the kinds the
  active layout shows).
- State: `PlanPreviewController` (same file) — `confirm()` returns the awaited
  Anwenden/Abbrechen decision; auto-cancels (with SnackBar via `AppEvents`)
  when a **remote** change hits an affected id or previewed cell
  (`RemoteChange` gained `stundeId` for the id match). Owned by `_WallBody`,
  handed to `PlannerSidebar`.
- Rendering: `_PlanPreviewCellOverlay` (new part
  `lib/screens/wall/_plan_preview_ui.dart`) mounted **unconditionally** as a
  later child of an always-present Stack in `_CellView` and the collapsed-run
  branch of `_SlotGroup` (tree-shape + Draggable-depth invariants hold; a
  preview toggle re-runs only this leaf builder per cell, never the Plättchen
  subtree). Ghost cards use the drop-marker language (primary tint + border,
  anchor-kind-correct primary line, "neu"/"von Mo 3." origin); move-out = dim
  scrim + "→ Di 4." chip; delete = red scrim/border.
- Interaction: `_PlanPreviewPointerGuard` (opaque overlay over `_GridBody`
  inside the viewport) blocks every cell gesture with a throttled SnackBar
  hint while pan/zoom stay live (the viewport's raw-pointer listeners are
  ancestors); Esc cancels, Delete/Ctrl+Z are blocked with a hint. A drop
  falling through blocked cells is already no-op'd by `_OutsideDropZone`'s
  `_pointerInEmpty` gate. Floating `_PlanPreviewBar` (counts + notes +
  Anwenden/Abbrechen) replaces the count dialogs; `solvePreviewApply` /
  `applyEditFromText` take an optional `PreviewConfirm` hook (modal dialogs
  remain the no-wall fallback). Apply path unchanged — `service.apply` /
  `applyGeneratedPlan`, one undo entry (§⚑2).
- Perf: preview on/off logs `plan-preview setup: sync=Xms frame=Yms (N
  affected cells, R revealed columns, …)` — same pattern as the drag-start
  log.
- Tests: `test/wall/plan_preview_test.dart` (12 — fan-out, move/create/delete,
  coupling expansion, multi-teacher aggregation, out+in meeting at one cell,
  reveal kind-filtering) and `test/wall/plan_preview_controller_test.dart`
  (6 — decision plumbing, second-confirm supersede, remote-change auto-cancel
  by id and by cell, unrelated-change no-op). `flutter analyze` clean; full
  suite green (508). Known accepted edge: a preview landing while a wall drag
  is mid-flight lets that one drop finish (or harmlessly no-op) — same
  staleness window Item 2 accepted for the inline solve. Pending manual: live
  Berechnen → ghosts → Anwenden on a real wall incl. touch.

### Item 8: Rule-lint badges on the wall  ⚠ ON HOLD (2026-07-03)

**Decision so far:** deliberately not built yet — hard to judge its value in
the abstract. If/when picked up, build it **maximally removable**: evaluator
as one isolated pure file, UI as a single off-by-default toggle, zero change
to the wall unless active (removal = delete two pieces). Confidence
assessment: the **domain-filter rules** (forbidSlot / dayOff / onlyDays /
latestSlot / roomAvailability) have crisp per-lesson attribution and would
tint well; the **counting rules** (noGaps / maxPerDay / maxGapsPerDay /
doppelstunden) have *ill-defined attribution* (which Plättchen "is" the gap?)
and should stay out of any wall tinting — at most a rule-level "Regel X ist
aktuell verletzt" note in the sidebar. A v1 must cover only the former.

**Problem.** Hand-placed lessons can violate enabled rules; nobody sees it
until a solve reshuffles things "for no reason" (especially after the
rules-in-edits fix).

**Open design questions — resolve with the user before implementing:**
1. Visual: the four Plättchen affordance corners are all taken (CLAUDE.md
   §canonical affordance corners). Candidates: amber *border* variant of
   `_CollisionVisual` (risk: dilutes the red = conflict language), or an
   amber chip in the `_AttributeBadgeStack` corner, or lint shown only in a
   dedicated toggle mode (like Konflikt-Modus). Recommendation: **toolbar
   toggle „Regel-Check"** that tints violating Plättchen amber while active —
   no permanent visual noise, no corner conflict.
2. Scope: hard rules only, or soft too (soft "violations" are just costs)?
   Recommendation: hard rules only.

**Design (after decision).**
- Pure evaluation: compile enabled specs, evaluate against
  `unitsFromStunden(wall.allStunden, …)` — needs an "evaluate constraint on a
  complete assignment" entry point on the hard constraints (they exist for the
  solver's incremental checks; add a `violations(assignment)` helper in
  [plan_constraints.dart](lib/planner/solver/plan_constraints.dart) or a
  separate evaluator to keep solver hot paths untouched). Returns
  `stundeId → List<String ruleLabel>`.
- Run in an isolate (`compute`) on demand (toggle activation + debounced after
  `_processBatch` while the toggle is on). Result in a
  `ValueNotifier<Map<String, List<String>>>` on the model or `_WallUiState`.
- Tap/context menu on a flagged Plättchen shows the violated rule labels
  (reuse the transcript/Q&A wording).
- Files: [plan_constraints.dart](lib/planner/solver/plan_constraints.dart) or
  new evaluator, [planner_sidebar.dart](lib/widgets/planner_sidebar.dart) or
  [wall_toolbar.dart](lib/widgets/wall_toolbar.dart) (toggle),
  [_plaettchen_shared.dart](lib/screens/wall/_plaettchen_shared.dart) (tint).

**Acceptance criteria** (to finalize post-decision): toggling shows/clears
amber tint on exactly the violating stunden; evaluation runs off the UI
thread; unit tests per rule type against hand-built assignments.

### Item 9: Plan Q&A (questions about placements, not just rules)

**Problem.** "Frage" only answers about rules. "Wann hat Herr Müller frei?"
is the more natural question and is answerable read-only.

**Design.**
- Extend the Frage path: before the call, detect referenced entities by
  simple name matching of the question against the full catalog (teachers,
  classes, rooms — case-insensitive substring on names/shortNames; no LLM
  needed for this step). Serialize the matched entities' **current placements**
  as compact German lines ("Müller: Mo 1. 10a Mathe R102, Mo 2. …"), capped
  (e.g. ≤ 80 lines; if nothing matches, send a per-teacher/klasse summary of
  counts only). Append to the existing rules text in the user message.
- New/extended prompt: the model answers strictly from the supplied rules +
  placements, says so when the answer isn't derivable, still never proposes
  edits (keep the read-only contract of `constraintQuestionSystemPrompt`).
- Streams into the transcript like Item 4 (works standalone with the modal
  dialog if 4 isn't done yet — hence "nice-to-have" dependency).
- Files: [planner_sidebar.dart](lib/widgets/planner_sidebar.dart) (grounding
  assembly — or better: a pure helper next to
  [plan_generation_service.dart](lib/planner/plan_generation_service.dart) for
  testability), [llm_prompts.dart](lib/planner/llm/llm_prompts.dart),
  [constraint_translator.dart](lib/planner/llm/constraint_translator.dart).

**Acceptance criteria.**
- Unit tests: entity matching + serialization (matched teacher → their
  lessons; no match → summary; cap respected).
- Manual/live: "Wann hat {teacher} frei?" answered from actual wall state;
  a question about an unknown person → honest "geht aus den Daten nicht
  hervor" style answer.

**Evidence (implemented, in review).**
- New pure `lib/planner/plan_qa_context.dart` (`buildPlanQaContext`):
  case-insensitive substring matching of teacher (shortName + surname), class
  and room names; matched entities' lessons serialized as German lines
  ("Mo 1. 10a Ma Raum 102") with the wall's effective-room rule
  (`raumId ?? klassenRaum`); explicit "keine Stunden im Plan" for a matched
  entity without lessons; counts-only summary fallback when nothing matches;
  `maxLines` cap (default 80) with a visible "gekürzt" marker.
- `answerQuestion` gained `planText` ("Aktueller Stundenplan (Auszug)"
  section); `constraintQuestionSystemPrompt` extended (grounded strictly in
  the supplied data, truncation-aware, free slots = the not-listed ones,
  read-only contract unchanged).
- Sidebar `_streamAnswer` assembles the excerpt from the live wall model on
  every Frage; streams into the transcript as before.
- Tests: `test/planner/plan_qa_context_test.dart` — surname match, effective
  room, no-lessons case, counts fallback, cap. Full suite green (490).
  Pending manual: live "Wann hat X frei?" round-trip.

---

## Explicitly out of scope (decided against)

- **LLM proposes placements** — breaks the load-bearing trust boundary; the
  solver is strictly better at placement.
- **Persisting the chat transcript to CouchDB** — session memory suffices;
  cross-device chat sync adds complexity without planning value.
- **Web-worker solve offload** — platform plumbing; the `compute` fallback is
  acceptable for single-school instances until real usage says otherwise.

## Working model (agents & tracking)

- One item = one agent run (worktree isolation recommended), sequential
  within a phase when touching the same files
  ([planner_sidebar.dart](lib/widgets/planner_sidebar.dart) is the hotspot:
  items 2, 3, 4, 5, 6, 9 all touch it — run those serially, Phase A items 1–3
  and Phase C item 7 can go in parallel with each other).
- Agent prompt template: *"Implement Item N of plan.md exactly as specified.
  Read CLAUDE.md first. Respect the guardrails section. Run flutter analyze +
  the planner tests. Update the status table + acceptance-criteria evidence in
  plan.md as part of the change."*
- Item 8 is blocked on a user decision (visual language + scope) — ask before
  dispatching it.
