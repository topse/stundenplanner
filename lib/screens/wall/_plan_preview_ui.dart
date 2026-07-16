part of 'wall_screen.dart';

/// Wall widgets for the plan ghost preview (plan.md Item 7): the per-cell
/// ghost overlay ([_PlanPreviewCellOverlay]), the interaction guard that
/// blocks cell gestures while a preview is active
/// ([_PlanPreviewPointerGuard]), and the floating Anwenden/Abbrechen bar
/// ([_PlanPreviewBar]). The preview *state* lives in [PlanPreviewController]
/// (lib/wall/plan_preview.dart); everything here is render-only.

/// Per-cell ghost overlay. Mounted unconditionally (inside every `_CellView`
/// and every collapsed-run `_PlaettchenCell` wrapper) so the cell's tree shape
/// never changes with preview state — Engineering Principle 7 / the Draggable
/// depth invariant. Renders nothing unless the active [PlanPreview] holds a
/// change for one of [cellKeys]; a preview toggle therefore only re-runs this
/// tiny leaf builder per cell, never the settled Plättchen subtree.
///
/// Visual language (THEMENSPEICHER "just show the preview"): an affected cell
/// renders its complete **post-apply** content as an opaque layer over the
/// settled state — the old content is never visible in the background:
/// * **arriving** lessons (created / moved-in) → an opaque card in the
///   lesson's *own* colour with a diagonal **cross-hatch** ("proposed");
/// * **surviving** settled lessons (untouched at an affected cell) → a plain
///   opaque card, exactly like the settled wall renders them;
/// * **removed / moved-out** lessons → simply gone; the cover shows the
///   column's empty-cell look (no strikethrough, no leftover chips).
/// The overlay fans out across all three anchor kinds via the preview map, so
/// Lehrer / Räume / Custom presets get the same clean post-apply view.
class _PlanPreviewCellOverlay extends StatelessWidget {
  const _PlanPreviewCellOverlay({
    required this.model,
    required this.cellKeys,
    required this.ui,
  });

  final TimetableDataModel model;

  /// One key for a single cell; a collapsed run passes every covered key so
  /// changes at any of its slots render on the merged cell.
  final List<CellKey> cellKeys;

  final _WallUiState ui;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ValueListenableBuilder<PlanPreview?>(
        valueListenable: ui.planPreview,
        builder: (context, preview, _) {
          if (preview == null) return const SizedBox.shrink();
          if (!cellKeys.any(preview.cells.containsKey)) {
            return const SizedBox.shrink();
          }

          // Affected cell → cover it opaquely with the post-apply content.
          // Layout mirrors the settled wall: one row per covered slot,
          // multiple teachers side-by-side, and a proposed Doppelstunde
          // merges into one double-height ghost by the settled collapse rule
          // (see [_previewRunPartner]). No Positioned here — the overlay's
          // mount site already sizes it to the cell via `Positioned.fill`.

          // Settled-run mount (already double-height): the two covered
          // slots' incoming either merge into one full-size ghost or stack
          // per slot.
          if (cellKeys.length > 1) {
            if (_mergesAcross(preview, cellKeys.first, cellKeys.last)) {
              return _cover(
                context,
                _slotGhostRow(preview.cells[cellKeys.first]!.incoming),
              );
            }
            return _cover(context, _perSlotColumn(preview));
          }
          // Single-cell mount: when this cell and its slot-pair partner
          // form a preview run, both mounts render the *same* merged 2×
          // ghost at the same absolute coords via the OverflowBox anchor/
          // mirror pattern (the multi-slot drop-zone rules) — the odd cell
          // extends down, the even cell extends up over its own settled
          // content and slot divider, so the pair reads as one continuous
          // card. Space (expand) splits it back into per-slot ghosts, same
          // as it expands settled runs.
          final key = cellKeys.first;
          final partnerKey = _previewRunPartner(preview);
          if (partnerKey != null) {
            final anchorKey = key.slot.isOdd ? key : partnerKey;
            return ValueListenableBuilder<bool>(
              valueListenable: ui.expandEffective,
              builder: (context, expand, _) {
                if (expand) return _cover(context, _perSlotColumn(preview));
                return OverflowBox(
                  alignment: key.slot.isOdd
                      ? Alignment.topCenter
                      : Alignment.bottomCenter,
                  minHeight: collapsedRunOverlayHeight(2),
                  maxHeight: collapsedRunOverlayHeight(2),
                  child: _cover(
                    context,
                    _slotGhostRow(preview.cells[anchorKey]!.incoming),
                  ),
                );
              },
            );
          }
          return _cover(context, _perSlotColumn(preview));
        },
      ),
    );
  }

  /// Opaque backdrop matching the column's empty-cell look, so removed
  /// lessons read as *gone* instead of showing the settled content through.
  Widget _cover(BuildContext context, Widget child) =>
      ColoredBox(color: _coverColor(context), child: child);

  /// The composite background an empty cell of this column shows: the theme
  /// surface with the column's identity tint on top (mirrors `_AnchorColumn`'s
  /// tint alphas — klasse 0.20, lehrer 0.13, raum none).
  Color _coverColor(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    final anchor = cellKeys.first.anchor;
    if (anchor is KlasseAnchor) {
      final k = model.klasseFor(anchor.id).value;
      if (k == null) return surface;
      return Color.alphaBlend(Color(k.color).withValues(alpha: 0.20), surface);
    }
    if (anchor is LehrerAnchor) {
      final l = model.lehrerFor(anchor.id).value;
      if (l == null) return surface;
      return Color.alphaBlend(Color(l.color).withValues(alpha: 0.13), surface);
    }
    return surface;
  }

  /// Non-merged fallback: one [_slotGhostRow] per covered slot, stacked
  /// vertically like the expanded wall view. Each slot shows its post-apply
  /// content — survivors + incoming; a slot losing everything renders empty.
  Widget _perSlotColumn(PlanPreview preview) {
    return Column(
      children: [
        for (final k in cellKeys)
          Expanded(
            child: _slotGhostRow(
              preview.cells[k]?.incoming ?? const [],
              survivors: _survivorsAt(k, preview.cells[k]),
            ),
          ),
      ],
    );
  }

  /// Settled stunden at [k] the proposal does **not** remove — still part of
  /// the post-apply state, so the opaque cover must re-render them (plain,
  /// unhatched). A key without its own change (the untouched slot of an
  /// affected run) keeps everything. Plain by-value read — cell content can't
  /// change under an active preview (interaction is guarded; a remote change
  /// cancels it).
  List<Stunde> _survivorsAt(CellKey k, PreviewCellChange? c) {
    final settled = model.cellAt(k).value.stunden;
    if (settled.isEmpty || c == null) return settled;
    final outgoingIds = <String?>{for (final e in c.outgoing) e.stunde.id};
    return [
      for (final s in settled)
        if (!outgoingIds.contains(s.id)) s,
    ];
  }

  /// The slot-pair partner key when this single-cell mount's incoming forms a
  /// **preview run** with it — mirroring the settled collapse conditions of
  /// [TimetableDataModel.runAt]: klasse columns only, odd/even slot pair,
  /// identical content per the shared signature rule. Null = render single.
  CellKey? _previewRunPartner(PlanPreview preview) {
    final key = cellKeys.first;
    if (!key.isKlasse) return null;
    final partnerSlot = key.slot.isOdd ? key.slot + 1 : key.slot - 1;
    if (partnerSlot < 1) return null;
    final partnerKey = CellKey.of(key.anchor, key.day, partnerSlot);
    return _mergesAcross(preview, key, partnerKey) ? partnerKey : null;
  }

  /// True when the incoming ghosts at [a] and [b] render as one merged
  /// double-height card: both klasse cells receive matching content (the
  /// settled wall's own [TimetableDataModel.signaturesMatch] rule) and
  /// neither keeps a surviving settled stunde the opaque merged ghost would
  /// hide (a preview cell only fully describes its post-apply state when
  /// everything settled there is outgoing).
  bool _mergesAcross(PlanPreview preview, CellKey a, CellKey b) {
    if (!a.isKlasse) return false;
    final ca = preview.cells[a];
    final cb = preview.cells[b];
    if (ca == null || cb == null) return false;
    if (ca.incoming.isEmpty || cb.incoming.isEmpty) return false;
    if (_hasSettledSurvivors(a, ca) || _hasSettledSurvivors(b, cb)) {
      return false;
    }
    return TimetableDataModel.signaturesMatch(
      [for (final e in ca.incoming) e.stunde],
      [for (final e in cb.incoming) e.stunde],
    );
  }

  /// True when [k] holds settled stunden the proposal does *not* remove.
  bool _hasSettledSurvivors(CellKey k, PreviewCellChange c) {
    final outgoingIds = <String?>{for (final e in c.outgoing) e.stunde.id};
    return model
        .cellAt(k)
        .value
        .stunden
        .any((s) => !outgoingIds.contains(s.id));
  }

  /// One covered slot's post-apply content: [survivors] (plain settled cards)
  /// and the arriving [entries] (hatched ghost cards), side-by-side like a
  /// settled multi-teacher cell (same alphabetical-by-teacher order as the
  /// wall). Empty on both counts → the slot renders as the bare cover (the
  /// lesson is gone).
  Widget _slotGhostRow(
    List<PreviewEntry> entries, {
    List<Stunde> survivors = const [],
  }) {
    if (entries.isEmpty && survivors.isEmpty) return const SizedBox.expand();
    final anchor = cellKeys.first.anchor;
    String nameOf(Stunde s) => model.lehrerById(s.teacherId)?.shortName ?? '';
    final cards = <({String name, Widget child})>[
      for (final s in survivors)
        (
          name: nameOf(s),
          child: _SurvivorCard(model: model, anchor: anchor, stunde: s),
        ),
      for (final e in entries)
        (
          name: nameOf(e.stunde),
          child: _PreviewGhostCard(model: model, anchor: anchor, entry: e),
        ),
    ]..sort((a, b) => a.name.compareTo(b.name));
    return Row(
      children: [for (final c in cards) Expanded(child: c.child)],
    );
  }
}

/// A settled lesson the proposal keeps at an affected cell — rendered by the
/// overlay's opaque cover exactly like the settled wall would (plain
/// [_PlaettchenBody], no hatch, no border), so "unchanged" and "proposed"
/// stay visually distinct while the old cell content underneath is hidden.
class _SurvivorCard extends StatelessWidget {
  const _SurvivorCard({
    required this.model,
    required this.anchor,
    required this.stunde,
  });

  final TimetableDataModel model;
  final ColumnAnchor anchor;
  final Stunde stunde;

  @override
  Widget build(BuildContext context) {
    final item = _itemFor(stunde, model);
    return _PlaettchenBody(
      anchor: anchor,
      klasse: item.klasse,
      lehrer: item.lehrer,
      fach: item.fach,
      teacherConflict: false,
      roomConflict: false,
      raumName: item.raumName,
      raumIsInherited: item.raumIsInherited,
    );
  }
}

/// Opaque ghost Plättchen for an arriving lesson: the settled wall's own
/// [_PlaettchenBody] (fed by the same [_itemFor] snapshot the drag feedback
/// uses) renders the body, so the ghost looks exactly like the applied result
/// will — primary/secondary line swap per anchor kind, lesson colour,
/// inherited-room italics all come from the one shared render path and can't
/// drift. Preview-specific marking sits on top: a diagonal cross-hatch +
/// primary-colour border ("proposed, not yet applied", THEMENSPEICHER
/// redesign) and a "von Di 4." origin chip for moved-in lessons. It covers
/// the old cell content completely, so there is no illegible overlap.
class _PreviewGhostCard extends StatelessWidget {
  const _PreviewGhostCard({
    required this.model,
    required this.anchor,
    required this.entry,
  });

  final TimetableDataModel model;
  final ColumnAnchor anchor;
  final PreviewEntry entry;

  /// Must match [_PlaettchenBody]'s own container margin + corner radius so
  /// the hatch/border overlay sits exactly on the body card.
  static const _bodyMargin = EdgeInsets.symmetric(horizontal: 1, vertical: 2);
  static final _bodyRadius = BorderRadius.circular(6);

  @override
  Widget build(BuildContext context) {
    final item = _itemFor(entry.stunde, model);
    final bg = plaettchenBackgroundColor(
      anchor: anchor,
      lehrer: item.lehrer,
      klasse: item.klasse,
      context: context,
    );
    // Contrast-aware hatch colour so it reads on any lesson colour.
    final onBg = ThemeData.estimateBrightnessForColor(bg) == Brightness.dark
        ? Colors.white
        : Colors.black;

    return Stack(
      fit: StackFit.expand,
      children: [
        _PlaettchenBody(
          anchor: anchor,
          klasse: item.klasse,
          lehrer: item.lehrer,
          fach: item.fach,
          teacherConflict: false,
          roomConflict: false,
          raumName: item.raumName,
          raumIsInherited: item.raumIsInherited,
        ),
        Positioned.fill(
          child: Padding(
            padding: _bodyMargin,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: _bodyRadius,
                border: Border.all(
                  color: Theme.of(context).colorScheme.primary,
                  width: 1.5,
                ),
              ),
              child: ClipRRect(
                borderRadius: _bodyRadius,
                child: CustomPaint(
                  painter: _HatchPainter(color: onBg.withValues(alpha: 0.28)),
                ),
              ),
            ),
          ),
        ),
        if (entry.kind == PreviewChangeKind.movedIn)
          Align(
            alignment: Alignment.bottomCenter,
            child: _PreviewChip(
              label:
                  'von ${_weekdayLabels[entry.otherDay! - 1]} ${entry.otherSlot}.',
            ),
          ),
      ],
    );
  }
}

/// Diagonal cross-hatch fill marking a ghost card as a *proposed* change.
class _HatchPainter extends CustomPainter {
  const _HatchPainter({required this.color});

  final Color color;

  static const _spacing = 7.0;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;
    // 45° lines sweeping across the whole box (offset by the box height so the
    // start point is off the left edge and the whole area is covered).
    for (double x = -size.height; x < size.width; x += _spacing) {
      canvas.drawLine(
          Offset(x, 0), Offset(x + size.height, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(_HatchPainter old) => old.color != color;
}

class _PreviewChip extends StatelessWidget {
  const _PreviewChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.all(2),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: theme.colorScheme.inverseSurface.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onInverseSurface,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Full-body overlay that blocks cell interaction while a preview is active.
/// Sits as a later Stack child over `_GridBody` inside the viewport, so the
/// viewport's own raw-pointer pan/zoom (an *ancestor* Listener) keeps working
/// while every cell gesture below — drag pickup, tap, context menu — is
/// swallowed. Any attempt shows a hint instead of failing silently (§⚑1),
/// throttled so a drag attempt doesn't stack SnackBars.
class _PlanPreviewPointerGuard extends StatefulWidget {
  const _PlanPreviewPointerGuard({required this.preview});

  final ValueListenable<PlanPreview?> preview;

  @override
  State<_PlanPreviewPointerGuard> createState() =>
      _PlanPreviewPointerGuardState();
}

class _PlanPreviewPointerGuardState extends State<_PlanPreviewPointerGuard> {
  DateTime? _lastHint;

  void _hint() {
    final now = DateTime.now();
    if (_lastHint != null &&
        now.difference(_lastHint!) < const Duration(seconds: 2)) {
      return;
    }
    _lastHint = now;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text(
        'Plan-Vorschau aktiv — Änderungen erst nach „Anwenden" oder '
        '„Abbrechen".',
      ),
      duration: Duration(seconds: 2),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<PlanPreview?>(
      valueListenable: widget.preview,
      builder: (context, preview, _) {
        // Inactive → a child-less box that never hit-tests, so the guard is
        // free when no preview is shown.
        if (preview == null) return const SizedBox.shrink();
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _hint,
          onLongPress: _hint,
          onSecondaryTap: _hint,
          onPanStart: (_) => _hint(),
          child: const SizedBox.expand(),
        );
      },
    );
  }
}

/// Floating confirm bar shown while a preview is active — the wall-level
/// replacement for the count-only diff dialog. Anwenden hands the awaited
/// decision (the selected solution) back to the flow, which applies through
/// the normal `applyGeneratedPlan` path (one undo entry, §⚑2); Abbrechen /
/// Esc leaves zero trace. Solutions are presented in the fixed-size
/// [_SolutionPanes] (scrollable arrival-ordered list + per-goal detail pane);
/// clicking a row switches the ghosts to that solution.
///
/// During a **live** solve session the bar appears with the *first* solution
/// found while the search keeps running: a "Suche läuft" indicator
/// ([PlanPreviewController.searching]) shows that more solutions may still
/// stream in, and Anwenden stops the search and takes the shown solution.
///
/// **Draggable:** the bar can be moved so it never permanently hides part of
/// the plan underneath. It self-anchors bottom-centre and is repositioned by a
/// raw pointer [Listener] wrapping the whole bar — grab anywhere and drag
/// (mouse *and* touch tap-and-hold-then-move). A raw Listener is used *instead
/// of* a `GestureDetector`/pan recogniser on purpose: a pan recogniser joins
/// the gesture arena and steals taps from the Abbrechen / Anwenden / pager
/// buttons it wraps (they stopped reacting, and the drag itself was flaky). A
/// Listener never enters the arena, so the buttons' own tap recognisers win
/// uncontested (a stationary press = the button fires; a press-that-moves =
/// the bar drags). The position is clamped to the wall bounds and reset to the
/// default spot whenever a fresh preview session opens.
class _PlanPreviewBar extends StatefulWidget {
  const _PlanPreviewBar({required this.controller});

  final PlanPreviewController controller;

  @override
  State<_PlanPreviewBar> createState() => _PlanPreviewBarState();
}

class _PlanPreviewBarState extends State<_PlanPreviewBar> {
  /// Bar top-left in the wall Stack's coordinate space. `null` = not yet
  /// dragged → render at the default bottom-centre anchor (no size needed).
  /// Once dragging starts we pin an explicit position via [Positioned] so the
  /// bar's *layout* box (and therefore its hit region) moves with it. We
  /// deliberately do **not** use `Transform.translate`: that moves only the
  /// paint, while hit-testing still guards on the un-moved layout box, so after
  /// the first move pointer events fall through to the wall behind.
  Offset? _pos;
  final GlobalKey _barKey = GlobalKey();
  bool _wasActive = false;

  /// The pointer currently dragging the bar (one at a time — ignore extra
  /// touches so a second finger can't fight the drag).
  int? _activePointer;

  @override
  void initState() {
    super.initState();
    widget.controller.preview.addListener(_onPreviewChanged);
  }

  @override
  void dispose() {
    widget.controller.preview.removeListener(_onPreviewChanged);
    super.dispose();
  }

  /// Reset to the default spot on every inactive → active transition so a
  /// position dragged in a previous run doesn't carry over unpredictably.
  void _onPreviewChanged() {
    final active = widget.controller.preview.value != null;
    if (active && !_wasActive && _pos != null) {
      setState(() => _pos = null);
    }
    _wasActive = active;
  }

  void _onPointerMove(PointerMoveEvent event, Size container) {
    if (event.pointer != _activePointer) return;
    final box = _barKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    // Start from the current top-left (the default bottom-centre anchor on the
    // first move) and shift by the pointer delta, clamped to the wall.
    final current = _pos ?? _defaultTopLeft(box.size, container);
    final next = _clampToBounds(current + event.delta, box.size, container);
    if (next == _pos) return;
    setState(() => _pos = next);
  }

  /// Bottom-centre top-left with a 16px margin — matches the pre-drag anchor.
  Offset _defaultTopLeft(Size bar, Size container) {
    const margin = 16.0;
    return Offset(
      (container.width - bar.width) / 2,
      container.height - margin - bar.height,
    );
  }

  /// Keep the whole bar rect inside `[0,0]..container`. If the bar is larger
  /// than the container on an axis, that axis is left unclamped.
  Offset _clampToBounds(Offset pos, Size bar, Size container) {
    double clampAxis(double v, double extent, double size) {
      final hi = extent - size;
      return hi <= 0 ? v : v.clamp(0.0, hi);
    }

    return Offset(
      clampAxis(pos.dx, container.width, bar.width),
      clampAxis(pos.dy, container.height, bar.height),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<PlanPreview?>(
      valueListenable: widget.controller.preview,
      builder: (context, preview, _) {
        if (preview == null) return const SizedBox.shrink();
        final pos = _pos;
        // Positioned drives the bar's actual layout position, so its hit
        // region always tracks the visual (unlike Transform.translate).
        // Not yet dragged → default bottom-centre via left/right/bottom.
        final draggable = Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) => _activePointer = e.pointer,
          onPointerMove: (e) => _onPointerMove(e, _containerSize(context)),
          onPointerUp: (e) {
            if (e.pointer == _activePointer) _activePointer = null;
          },
          onPointerCancel: (e) {
            if (e.pointer == _activePointer) _activePointer = null;
          },
          child: MouseRegion(
            cursor: SystemMouseCursors.move,
            child: _buildBar(context, preview),
          ),
        );
        return Stack(
          children: [
            if (pos == null)
              Positioned(
                left: 16,
                right: 16,
                bottom: 16,
                child: Center(child: draggable),
              )
            else
              Positioned(left: pos.dx, top: pos.dy, child: draggable),
          ],
        );
      },
    );
  }

  /// The wall Stack size — the drag bounds. Read from this widget's own render
  /// box (it fills via `Positioned.fill`).
  Size _containerSize(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    return box?.hasSize == true ? box!.size : Size.zero;
  }

  /// The solution panes appear whenever there is something to choose or a
  /// score to explain; a single cost-less plan (plain chat-edit confirm)
  /// keeps the compact bar.
  static bool _showSolutionPanes(PlanPreviewController c) =>
      c.variantCount > 1 || (c.variantCount == 1 && c.costOf(0) != null);

  Widget _buildBar(BuildContext context, PlanPreview preview) {
    final controller = widget.controller;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      key: _barKey,
      elevation: 6,
      borderRadius: BorderRadius.circular(16),
      color: scheme.surfaceContainerHigh,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 560),
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Drag-handle affordance: signals the bar is movable.
                Icon(Icons.drag_indicator,
                    size: 18, color: scheme.onSurfaceVariant),
                const SizedBox(width: 4),
                Icon(Icons.visibility_outlined,
                    size: 18, color: scheme.primary),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Vorschau: ${preview.summary}',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                const SizedBox(width: 16),
                TextButton(
                  onPressed: controller.cancel,
                  child: const Text('Abbrechen'),
                ),
                const SizedBox(width: 4),
                FilledButton.icon(
                  icon: const Icon(Icons.check, size: 18),
                  onPressed: controller.apply,
                  label: const Text('Anwenden'),
                ),
              ],
            ),
            if (_showSolutionPanes(controller))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _SolutionPanes(controller: controller),
              ),
            ValueListenableBuilder<bool>(
              valueListenable: controller.searching,
              builder: (context, searching, _) => !searching
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Suche läuft — es können weitere Lösungen '
                            'hinzukommen. „Anwenden" stoppt die Suche.',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
            ),
            if (preview.notes.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final n in preview.notes.take(4))
                      Text(
                        '• $n',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    if (preview.notes.length > 4)
                      Text('…', style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Noch nichts geschrieben — „Anwenden" übernimmt alles in '
                'einem Schritt (Strg+Z macht es rückgängig).',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Fixed height of both solution panes: room for [_kSolutionVisibleRows] rows;
/// everything beyond scrolls (THEMENSPEICHER solution list view — the bar must
/// not grow as solutions stream in).
const int _kSolutionVisibleRows = 6;
const double _kSolutionRowHeight = 24;
const double _kSolutionPaneHeight = _kSolutionVisibleRows * _kSolutionRowHeight;

/// Score at or above which an unproven solution is named „Gute Lösung"
/// instead of „Luft nach oben" — still static (the score depends only on the
/// solution + instance bounds), just a friendlier word for "close to the
/// provable floor".
const double _kGoodSolutionScore = 9.0;

/// The **static, per-solution** name (THEMENSPEICHER solution list view: a
/// solution's name must describe the solution itself and never depend on — or
/// change relative to — other found solutions):
///  * **Besser-geht-nicht-Lösung** — certified optimal (cost reached the
///    summed soft floor, or an optimise pass exhausted its tree). The one
///    sanctioned name *change* is the upgrade to this when a proof arrives
///    later — a knowledge upgrade, never a re-ranking.
///  * **Gute Lösung** — no proof, but scored ≥ [_kGoodSolutionScore]: close
///    to the provable floor.
///  * **Luft nach oben** — a valid plan without a proof: all hard rules hold,
///    soft goals may or may not be improvable (the score says how far off the
///    provable floor it is).
///  * **Gültige Lösung** — no objective existed (cost unknown).
({IconData icon, Color color, String label}) _solutionNameOf(
    PlanPreviewController controller, int index, ThemeData theme) {
  if (controller.costOf(index) == null) {
    return (
      icon: Icons.check_circle_outline,
      color: theme.colorScheme.onSurfaceVariant,
      label: 'Gültige Lösung',
    );
  }
  if (controller.provenOptimalOf(index)) {
    return (
      icon: Icons.workspace_premium_outlined,
      color: Colors.green.shade700,
      label: 'Besser-geht-nicht-Lösung',
    );
  }
  final score = controller.scoreOf(index);
  if (score != null && score >= _kGoodSolutionScore) {
    return (
      icon: Icons.thumb_up_outlined,
      color: Colors.green.shade700,
      label: 'Gute Lösung',
    );
  }
  return (
    icon: Icons.tune,
    color: Colors.amber.shade800,
    label: 'Luft nach oben',
  );
}

/// "8.5/10" — scores are floored to one decimal so an unproven solution never
/// rounds up to a perfect "10/10"; a certified-optimal one always reads 10
/// (nothing better exists, even when a loose floor puts its raw score below).
String? _solutionScoreLabel(PlanPreviewController controller, int index) {
  if (controller.provenOptimalOf(index)) return '10/10';
  final score = controller.scoreOf(index);
  if (score == null) return null;
  return '${_scoreText(score)}/10';
}

String _scoreText(double score) {
  final floored = (score * 10).floorToDouble() / 10;
  return floored == 10 ? '10' : floored.toStringAsFixed(1);
}

/// The solver-result view (THEMENSPEICHER solution list view): a scrollable
/// **arrival-ordered list** of every kept solution ("1. Besser-geht-nicht-
/// Lösung · 10/10") next to a **detail pane** scoring the selected solution
/// per soft goal. Both panes are [_kSolutionPaneHeight] tall regardless of
/// content, so the bar keeps one size while solutions stream in; new rows
/// only append (the pool never reorders) and never move the scroll position
/// or the selection. Clicking a row switches the wall ghosts
/// ([PlanPreviewController.selectVariant]).
class _SolutionPanes extends StatefulWidget {
  const _SolutionPanes({required this.controller});

  final PlanPreviewController controller;

  @override
  State<_SolutionPanes> createState() => _SolutionPanesState();
}

class _SolutionPanesState extends State<_SolutionPanes> {
  /// Own controllers so the scroll offsets survive the rebuild every streamed
  /// solution triggers (the default position would snap back to the top).
  final ScrollController _listScroll = ScrollController();
  final ScrollController _detailScroll = ScrollController();

  @override
  void dispose() {
    _listScroll.dispose();
    _detailScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final theme = Theme.of(context);
    return ValueListenableBuilder<int>(
      valueListenable: controller.variantIndex,
      builder: (context, selected, _) => SizedBox(
        height: _kSolutionPaneHeight,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: 236, child: _list(theme, controller, selected)),
            VerticalDivider(
              width: 17,
              thickness: 1,
              color: theme.colorScheme.outlineVariant,
            ),
            Expanded(child: _detail(theme, controller, selected)),
          ],
        ),
      ),
    );
  }

  Widget _list(
      ThemeData theme, PlanPreviewController controller, int selected) {
    return ListView.builder(
      controller: _listScroll,
      itemExtent: _kSolutionRowHeight,
      itemCount: controller.variantCount,
      itemBuilder: (context, i) {
        final name = _solutionNameOf(controller, i, theme);
        final score = _solutionScoreLabel(controller, i);
        final isSelected = i == selected;
        return InkWell(
          onTap: () => controller.selectVariant(i),
          borderRadius: BorderRadius.circular(6),
          child: Container(
            decoration: BoxDecoration(
              color: isSelected
                  ? theme.colorScheme.secondaryContainer
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  child: Text(
                    '${i + 1}.',
                    style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                Icon(name.icon, size: 14, color: name.color),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    name.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: name.color,
                      fontWeight:
                          isSelected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                if (score != null)
                  Text(
                    score,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: name.color,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Per-soft-goal scoring of the selected solution, worst excess first. A
  /// goal at its provable floor reads „Minimum erreicht (N)" — never a
  /// deviation (THEMENSPEICHER "876 shown as deviation is strange"); shown
  /// deviations are the **excess over the floor**, scored between the goal's
  /// floor (10) and worst case (0).
  Widget _detail(
      ThemeData theme, PlanPreviewController controller, int selected) {
    final breakdown = controller.costBreakdownOf(selected);
    if (breakdown == null || breakdown.isEmpty) {
      return Align(
        alignment: Alignment.topLeft,
        child: Text(
          'Keine Bewertungsdetails — für diese Lösung gab es keine '
          'weichen Regeln.',
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      );
    }
    final floors = controller.costFloorsOf(selected) ?? const <String, int>{};
    final ceilings =
        controller.costCeilingsOf(selected) ?? const <String, int>{};
    int excessOf(MapEntry<String, int> e) {
      final excess = e.value - (floors[e.key] ?? 0);
      return excess < 0 ? 0 : excess; // floors are sound; clamp defensively
    }

    final entries = breakdown.entries.toList()
      ..sort((a, b) => excessOf(b).compareTo(excessOf(a)));
    final name = _solutionNameOf(controller, selected, theme);
    final score = _solutionScoreLabel(controller, selected);
    final cost = controller.costOf(selected);

    Widget row(IconData icon, Color color, String text, {String? trailing}) =>
        SizedBox(
          height: _kSolutionRowHeight,
          child: Row(
            children: [
              Icon(icon, size: 13, color: color),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: color),
                ),
              ),
              if (trailing != null)
                Text(
                  trailing,
                  style: theme.textTheme.bodySmall?.copyWith(
                      color: color, fontWeight: FontWeight.w700),
                ),
            ],
          ),
        );

    return ListView(
      controller: _detailScroll,
      children: [
        row(
          name.icon,
          name.color,
          'Gesamt · Kosten $cost',
          trailing: score,
        ),
        for (final e in entries)
          if (excessOf(e) == 0)
            row(
              Icons.check,
              Colors.green.shade700,
              e.value == 0
                  ? '${e.key}: erreicht'
                  : '${e.key}: Minimum erreicht (${e.value})',
              trailing: '10/10',
            )
          else
            row(
              Icons.remove,
              Colors.amber.shade800,
              '${e.key}: Abweichung +${excessOf(e)}',
              trailing:
                  '${_scoreText(solutionScore(cost: e.value, floor: floors[e.key] ?? 0, ceiling: ceilings[e.key] ?? 0))}/10',
            ),
      ],
    );
  }
}
