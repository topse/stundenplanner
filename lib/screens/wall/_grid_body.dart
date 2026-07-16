part of 'wall_screen.dart';

class _GridBody extends StatelessWidget {
  const _GridBody({
    required this.model,
    required this.anchors,
    required this.ui,
  });

  final TimetableDataModel model;
  final List<ColumnAnchor> anchors;
  final _WallUiState ui;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _LabelsColumn(ui: ui),
        for (final anchor in anchors)
          _AnchorColumn(model: model, anchor: anchor, ui: ui),
      ],
    );
  }
}

// â”€â”€ Labels column (always full per-slot, no collapsing) â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

/// Left-most column showing the weekday label (first slot of each day) and the
/// slot number for every slot. Never collapses â€” one [_RowLabel] per slot so
/// the label rows always align with the individual [_CellView] dividers.
class _LabelsColumn extends StatelessWidget {
  const _LabelsColumn({required this.ui});

  final _WallUiState ui;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (var day = 1; day <= ui.numDays; day++) {
      for (var slot = 1; slot <= ui.numSlots; slot++) {
        children.add(_RowLabel(day: day, slot: slot, isFirstOfDay: slot == 1));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }
}

// â”€â”€ Per-klasse column (supports collapsed slot pairs)

/// One column of cells anchored on a [ColumnAnchor]. Iterates day Ã— slot
/// stepping by **2** through slots so each odd-numbered slot forms a
/// [_SlotGroup] with its even successor — enabling the collapsed-pair render.
///
/// Phase 0 always receives a [KlasseAnchor]; Phase 1 will pass Lehrer/Raum
/// anchors and the body branches on [ColumnAnchor].
class _AnchorColumn extends StatelessWidget {
  const _AnchorColumn({
    required this.model,
    required this.anchor,
    required this.ui,
  });

  final TimetableDataModel model;
  final ColumnAnchor anchor;
  final _WallUiState ui;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (var day = 1; day <= ui.numDays; day++) {
      // Iterate over "slot groups": each odd slot starts a group of 1 or 2.
      for (var slot = 1; slot <= ui.numSlots; slot += 2) {
        final hasEvenPair = slot + 1 <= ui.numSlots;
        children.add(
          _SlotGroup(
            model: model,
            anchor: anchor,
            day: day,
            oddSlot: slot,
            isFirstOfDay: slot == 1,
            hasEvenPair: hasEvenPair,
            ui: ui,
          ),
        );
      }
    }
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
    // Full coupled drag → whole-column disable for every column that can't
    // take the drop (see [_ColumnCoupledDragDim]). Always-present wrapper
    // (toggles by value) so the cells below never remount on drag start.
    return _ColumnCoupledDragDim(
      anchor: anchor,
      ui: ui,
      child: _buildTinted(column),
    );
  }

  /// The column with its anchor-colour tint (and the selected-klasse border),
  /// exactly as before the coupled-drag dim was layered on top.
  Widget _buildTinted(Widget column) {
    // Tint the column with the anchor's identifying colour at low alpha.
    // Klassen + Lehrer have explicit colours; Räume have none, so they
    // render with no tint (the contained Plättchen carry the klasse colour
    // per D1, which is enough visual signal).
    if (anchor is KlasseAnchor) {
      return ValueListenableBuilder<Klasse?>(
        valueListenable: model.klasseFor(anchor.id),
        builder: (context, klasse, _) {
          if (klasse == null) return column;
          final color = Color(klasse.color);
          // Background color of the column
          final tinted = ColoredBox(
            color: color.withValues(alpha: 0.20),
            child: column,
          );
          // When this klasse's Pre-Plan sidebar is open, outline the whole
          // column in its colour (alpha 0.8) so the selection is obvious.
          return ValueListenableBuilder<String?>(
            valueListenable: ui.selectedKlasseForSidebar,
            builder: (context, selectedId, child) {
              // Not selected → return the column untouched (no wrapper), so an
              // unselected wall is pixel-identical to before this feature.
              if (selectedId != anchor.id) return child!;
              // Selected → stronger tint (double the resting alpha) + a
              // full-height border in the class colour, so the selection
              // reads clearly even on a crowded wall.
              final side = BorderSide(color: color.withValues(alpha: 0.8), width: 3);
              return DecoratedBox(
                decoration: BoxDecoration(border: Border(left: side, right: side)),
                child: ColoredBox(
                  color: color.withValues(alpha: 0.40),
                  child: column,
                ),
              );
            },
            child: tinted,
          );
        },
      );
    }
    if (anchor is LehrerAnchor) {
      return ValueListenableBuilder<Lehrer?>(
        valueListenable: model.lehrerFor(anchor.id),
        builder: (context, lehrer, _) {
          if (lehrer == null) return column;
          final bg = Color(lehrer.color).withValues(alpha: 0.13);
          return ColoredBox(color: bg, child: column);
        },
      );
    }
    return column;
  }
}

/// Whole-column grey-out during a **full coupled** drag (THEMENSPEICHER "grey
/// out the wall for paired drags"): the couple can only move vertically inside
/// its own klasse column(s) — every other column offers no drop at all, so
/// instead of relying on the per-cell 0.35 fade alone, the entire column greys
/// under a scrim and its Plättchen read as disabled. The drag's own klasse
/// column and the partner klassen (where the ghost markers show the couple's
/// landing row) stay fully alive. Split-coupled drags ("Paare öffnen") keep
/// the whole wall live — they move horizontally to other klassen and are
/// validated per cell.
///
/// **Visual only — the scrim must not block hit-testing.** The greyed columns
/// already reject every coupled drop (their cells' `onWillAccept` gates say
/// no), but their DragTargets have to stay in the drag's hit path: the outer
/// [_OutsideDropZone]'s `onWillAccept` is evaluated at *entry* — during the
/// deferred-publish window the session is still null, so it rejects — and
/// Flutter only re-evaluates it when the hit-tested target list changes.
/// An `IgnorePointer` here removed every such change along a drag straight to
/// the whitespace, leaving the outer zone permanently rejected and silently
/// breaking the trash drop (caught by `wall_drag_coupled_test` B11).
///
/// Tree-shape rules (Engineering Principle 7): the wrapper is **always
/// present** — only the scrim's opacity toggles by value, so drag start/end
/// never remounts the cell subtree below.
class _ColumnCoupledDragDim extends StatelessWidget {
  const _ColumnCoupledDragDim({
    required this.anchor,
    required this.ui,
    required this.child,
  });

  final ColumnAnchor anchor;
  final _WallUiState ui;
  final Widget child;

  bool _dimmedFor(DragSession? session) {
    if (session == null || !session.isFullCoupled) return false;
    final a = anchor;
    if (a is! KlasseAnchor) return true;
    for (final p in session.partners) {
      if (p.klasseId == a.id) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final scrim = Theme.of(context).colorScheme.surface.withValues(alpha: 0.55);
    return ValueListenableBuilder<DragSession?>(
      valueListenable: ui.dragSession,
      child: child,
      builder: (context, session, column) {
        return Stack(
          fit: StackFit.passthrough,
          children: [
            column!,
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  // Stable key so tests can assert which columns are dimmed.
                  key: ValueKey('columnDim:${anchor.id}'),
                  opacity: _dimmedFor(session) ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 140),
                  child: ColoredBox(color: scrim),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Renders one "slot group": either a single slot (when no even pair exists or
/// when the two slots don't match) or a collapsed pair cell (when both slots
/// are content-identical and the pair is not ALT-expanded).
class _SlotGroup extends StatelessWidget {
  const _SlotGroup({
    required this.model,
    required this.anchor,
    required this.day,
    required this.oddSlot,
    required this.isFirstOfDay,
    required this.hasEvenPair,
    required this.ui,
  });

  final TimetableDataModel model;
  final ColumnAnchor anchor;
  final int day;
  final int oddSlot;
  final bool isFirstOfDay;

  /// True when [oddSlot]+1 is within [1..ui.numSlots].
  final bool hasEvenPair;

  final _WallUiState ui;

  @override
  Widget build(BuildContext context) {
    if (!hasEvenPair) {
      // Last slot with no even partner â€” render normally.
      return _CellView(
        model: model,
        cellKey: CellKey.of(anchor, day, oddSlot),
        isFirstOfDay: isFirstOfDay,
        ui: ui,
      );
    }

    final oddKey = CellKey.of(anchor, day, oddSlot);
    final evenKey = CellKey.of(anchor, day, oddSlot + 1);

    // Listen to both cell notifiers + expand-held notifier so the widget
    // rebuilds whenever the collapse state might change. Collapsed-pair
    // detection is currently klasse-only (Phase 1 generalises [runAt]).
    return ValueListenableBuilder<bool>(
      valueListenable: ui.expandEffective,
      builder: (context, expandActive, _) {
        final forceExpanded = expandActive;
        return ListenableBuilder(
          listenable: Listenable.merge([
            model.cellAt(oddKey),
            model.cellAt(evenKey),
          ]),
          builder: (context, _) {
            final run = (forceExpanded || anchor is! KlasseAnchor)
                ? null
                : model.runAt(anchor.id, day, oddSlot);
            if (run != null) {
              // The plan-preview ghost overlay covers the merged run cell
              // (all covered slot keys) — same always-present pattern as the
              // per-cell overlay in `_CellView`. Clip.none preserves the
              // run's floating affordances.
              return Stack(
                fit: StackFit.passthrough,
                clipBehavior: Clip.none,
                children: [
                  _PlaettchenCell(
                    model: model,
                    anchor: anchor,
                    cellKeys: run.keys,
                    isFirstOfDay: isFirstOfDay,
                    ui: ui,
                  ),
                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: _cellHorizontalPadding,
                      ),
                      child: _PlanPreviewCellOverlay(
                        model: model,
                        cellKeys: run.keys,
                        ui: ui,
                      ),
                    ),
                  ),
                ],
              );
            }
            // Not collapsed (or force-expanded): render two separate cells.
            // Divider suppression for the even cell during a multi-slot
            // drag (so the OverflowBox-mirror stripes from the odd cell
            // above aren't bisected by the slot-divider line) is owned
            // by `_CellView` itself — only cells with slot.isEven &&
            // slot > 1 take the dragSession listener cost.
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _CellView(
                  model: model,
                  cellKey: oddKey,
                  isFirstOfDay: isFirstOfDay,
                  ui: ui,
                ),
                _CellView(
                  model: model,
                  cellKey: evenKey,
                  isFirstOfDay: false,
                  ui: ui,
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _HeaderRow extends StatelessWidget {
  const _HeaderRow({
    required this.model,
    required this.anchors,
    required this.layout,
    required this.activePreset,
    required this.onAddColumn,
    this.onSelectKlasse,
  });

  /// Left-click / tap on a Klasse header selects the class and opens the
  /// class sidebar (Pre-Plan). Right-click / long-press still opens the
  /// per-column edit menu. Null on Lehrer/Raum presets — only klasse
  /// columns are selectable.
  final void Function(String klasseId)? onSelectKlasse;

  final TimetableDataModel model;
  final List<ColumnAnchor> anchors;

  /// The same layout notifier owned by `_WallBody`; the per-column drag-to-
  /// reorder mutates it directly and persists through
  /// `UserWallLayoutRepository.save` (Phase 2 T2-5).
  final ValueNotifier<List<ColumnAnchor>> layout;

  /// Which preset is currently driving the layout. The Custom-only
  /// header menu actions (Replace / Insert right / Remove) and the
  /// trailing "+ Spalte" button gate on this — kind-presets never
  /// surface them.
  final ValueListenable<WallPreset> activePreset;

  /// Invoked when the user taps the trailing "+ Spalte" button in
  /// Custom mode. The wall opens the column picker and appends the
  /// chosen anchor at the end of the layout.
  final VoidCallback onAddColumn;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _headerHeight,
      child: ValueListenableBuilder<WallPreset>(
        valueListenable: activePreset,
        builder: (context, preset, _) {
          final isCustom = preset == WallPreset.custom;
          return Row(
            children: [
              const SizedBox(width: _leadingWidth),
              for (var i = 0; i < anchors.length; i++)
                _AnchorHeader(
                  model: model,
                  anchor: anchors[i],
                  index: i,
                  layout: layout,
                  isCustom: isCustom,
                  onSelectKlasse: onSelectKlasse,
                ),
              if (isCustom) _AddColumnButton(onPressed: onAddColumn),
            ],
          );
        },
      ),
    );
  }
}

/// Header tile for a single column. Klasse anchors retain the full
/// drag-to-reorder + per-klasse menu affordance; Lehrer / Raum anchors
/// render a simple labelled card. In Custom mode every header gains
/// extra menu entries to reorder the layout itself (replace this column,
/// insert another to the right, remove).
class _AnchorHeader extends StatelessWidget {
  const _AnchorHeader({
    required this.model,
    required this.anchor,
    required this.index,
    required this.layout,
    required this.isCustom,
    this.onSelectKlasse,
  });

  final TimetableDataModel model;
  final ColumnAnchor anchor;
  final int index;
  final ValueNotifier<List<ColumnAnchor>> layout;

  /// True when the wall is rendering the Custom preset — the header
  /// menus carry layout-edit actions only in that mode.
  final bool isCustom;

  /// Select-this-klasse callback (left-click / tap). See [_HeaderRow].
  final void Function(String klasseId)? onSelectKlasse;

  String get klasseId => anchor.id;

  @override
  Widget build(BuildContext context) {
    final kind = anchor;
    if (kind is LehrerAnchor) return _buildLehrerHeader(context);
    if (kind is RaumAnchor) return _buildRaumHeader(context);
    return _buildKlasseHeader(context);
  }

  Widget _buildLehrerHeader(BuildContext context) {
    return SizedBox(
      width: _cellWidth,
      child: Builder(
        builder: (ctx) => ValueListenableBuilder<Lehrer?>(
          valueListenable: model.lehrerFor(anchor.id),
          builder: (ctx, lehrer, _) {
            if (lehrer == null) return const SizedBox.shrink();
            return ValueListenableBuilder<Map<String, double>>(
              valueListenable: model.stundeCountByTeacher,
              builder: (ctx, counts, _) {
                // P6-1: surface weighted Stundenzahl vs. weeklyHours
                // target. The sidebar shows the same number — this is
                // the in-header version so the planner doesn't have to
                // pop the sidebar open just to spot under/over-loads.
                final assigned = counts[lehrer.id!] ?? 0.0;
                final target = lehrer.weeklyHours;
                final diff = assigned - target;
                final counter = _formatHoursPair(assigned, target);
                return _ReorderableHeader(
                  anchor: anchor,
                  index: index,
                  layout: layout,
                  model: model,
                  isCustom: isCustom,
                  // Always tappable (consistency fix) — menu surfaces
                  // "In Verwaltung öffnen…" in every preset plus the
                  // Custom-mode layout actions when applicable.
                  onTap: () => _openHeaderActions(ctx),
                  child: _SimpleHeaderCard(
                    label: lehrer.shortName,
                    color: Color(lehrer.color),
                    counter: counter,
                    counterTooltip:
                        'Zugewiesen / Soll · Differenz ${_formatHoursSigned(diff)}',
                    counterHighlight: diff < 0,
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildRaumHeader(BuildContext context) {
    return SizedBox(
      width: _cellWidth,
      child: Builder(
        builder: (ctx) => ValueListenableBuilder<Raum?>(
          valueListenable: model.raumFor(anchor.id),
          builder: (ctx, raum, _) {
            if (raum == null) return const SizedBox.shrink();
            return ValueListenableBuilder<Map<String, int>>(
              valueListenable: model.stundeCountByRoom,
              builder: (ctx, counts, _) {
                // P6-2: occupied-slot count for the raum. Same shape as
                // the klasse counter; the spec sketched "utilisation"
                // but raw count is a clearer first cut and matches what
                // klasse/raum already track in the model.
                final occupied = counts[raum.id!] ?? 0;
                return _ReorderableHeader(
                  anchor: anchor,
                  index: index,
                  layout: layout,
                  model: model,
                  isCustom: isCustom,
                  // Always tappable (consistency fix) — menu surfaces
                  // "In Verwaltung öffnen…" in every preset plus the
                  // Custom-mode layout actions when applicable.
                  onTap: () => _openHeaderActions(ctx),
                  child: _SimpleHeaderCard(
                    label: raum.name,
                    color: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerHighest,
                    counter: '$occupied',
                    counterTooltip: 'Belegte Stunden',
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  /// "12,5 / 24,5" — German decimal-comma formatting that matches the
  /// Lehrer admin screen's `formatHoursDe`. Inlined here so the wall
  /// package doesn't depend on the admin package.
  static String _formatHoursPair(double assigned, double target) =>
      '${_formatHours(assigned)} / ${_formatHours(target)}';

  static String _formatHoursSigned(double v) {
    final s = _formatHours(v.abs());
    if (v == 0) return '0';
    return v < 0 ? '-$s' : '+$s';
  }

  static String _formatHours(double v) {
    if (v == v.truncateToDouble()) return v.toInt().toString();
    return v.toStringAsFixed(1).replaceAll('.', ',');
  }

  /// Lehrer / Raum header tap → menu with "In Verwaltung öffnen…" plus
  /// the Custom-mode layout-edit entries when applicable. Anchored to
  /// the tapped header's RenderBox so the popup lands directly under
  /// the card.
  ///
  /// Klasse headers use [_openHeaderMenu] instead — their menu carries
  /// the wall-level rename / color / klassenraum quick edits that the
  /// other kinds don't have, plus the same "In Verwaltung öffnen…"
  /// entry for consistency.
  Future<void> _openHeaderActions(BuildContext ctx) async {
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null) return;
    final overlay = Overlay.of(ctx).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final size = box.size;

    final items = <PopupMenuEntry<String>>[
      const PopupMenuItem(
        value: 'admin',
        child: ListTile(
          leading: Icon(Icons.open_in_new),
          title: Text('In Verwaltung öffnen…'),
          dense: true,
        ),
      ),
      if (isCustom) ...const [
        PopupMenuDivider(),
        PopupMenuItem(
          value: 'replace',
          child: ListTile(
            leading: Icon(Icons.swap_horiz),
            title: Text('Spalte ersetzen…'),
            dense: true,
          ),
        ),
        PopupMenuItem(
          value: 'insert',
          child: ListTile(
            leading: Icon(Icons.add),
            title: Text('Spalte rechts einfügen…'),
            dense: true,
          ),
        ),
        PopupMenuItem(
          value: 'remove',
          child: ListTile(
            leading: Icon(Icons.close),
            title: Text('Spalte entfernen'),
            dense: true,
          ),
        ),
      ],
    ];

    final choice = await showMenu<String>(
      context: ctx,
      position: RelativeRect.fromLTRB(
        topLeft.dx,
        topLeft.dy + size.height,
        overlay.size.width - topLeft.dx - size.width,
        0,
      ),
      items: items,
    );
    if (!ctx.mounted || choice == null) return;

    switch (choice) {
      case 'admin':
        await Navigator.push(
          ctx,
          MaterialPageRoute(
            builder: (_) => anchor is LehrerAnchor
                ? const LehrerScreen()
                : const RaeumeScreen(),
          ),
        );
      case 'replace':
        final picked = await _pickColumnAnchor(
          ctx,
          model,
          excluded: layout.value.toSet().difference({anchor}),
        );
        if (picked == null) return;
        final next = [...layout.value]..[index] = picked;
        layout.value = List<ColumnAnchor>.unmodifiable(next);
        model.persistHybridLayout(layout.value);
      case 'insert':
        final picked = await _pickColumnAnchor(
          ctx,
          model,
          excluded: layout.value.toSet(),
        );
        if (picked == null) return;
        final next = [...layout.value]..insert(index + 1, picked);
        layout.value = List<ColumnAnchor>.unmodifiable(next);
        model.persistHybridLayout(layout.value);
      case 'remove':
        final next = [...layout.value]..removeAt(index);
        layout.value = List<ColumnAnchor>.unmodifiable(next);
        model.persistHybridLayout(layout.value);
    }
  }

  Widget _buildKlasseHeader(BuildContext context) {
    return SizedBox(
      width: _cellWidth,
      child: ValueListenableBuilder<Klasse?>(
        valueListenable: model.klasseFor(klasseId),
        builder: (context, klasse, _) {
          if (klasse == null) return const SizedBox.shrink();
          final raumId = klasse.klassenRaumId;
          return ValueListenableBuilder<Raum?>(
            valueListenable: raumId != null
                ? model.raumFor(raumId)
                : ValueNotifier(null),
            builder: (context, raum, _) {
              final raumName = raum?.name;
              // Unified on Draggable<ColumnAnchor> so Klasse / Lehrer /
              // Raum headers all drop on one another in Custom mode.
              // Pre-Phase-6-fix the Klasse header used Draggable<String>
              // (klasseId), which silently failed against the other
              // kinds' DragTarget<ColumnAnchor>.
              return Draggable<ColumnAnchor>(
                data: KlasseAnchor(klasseId),
                feedback: _HeaderCard(
                  klasse: klasse,
                  elevation: 6,
                  widthOverride: _cellWidth,
                  raumName: raumName,
                ),
                childWhenDragging: Opacity(
                  opacity: 0.3,
                  child: _HeaderCard(
                    klasse: klasse,
                    elevation: 0,
                    raumName: raumName,
                  ),
                ),
                child: DragTarget<ColumnAnchor>(
                  onWillAcceptWithDetails: (d) => d.data != anchor,
                  onAcceptWithDetails: (d) {
                    _wallLog.info('Header: reorder ${d.data} → index $index');
                    reorderLayoutAnchor(layout, d.data, index);
                    _persistLayoutChange(
                      model,
                      layout.value,
                      isCustom: isCustom,
                    );
                  },
                  builder: (context, candidate, _) {
                    final hovering = candidate.isNotEmpty;
                    return GestureDetector(
                      // Left-click / tap → select the class + open the
                      // Pre-Plan sidebar. Right-click (mouse) and long-press
                      // (touch) keep the per-column edit menu; drag reorders.
                      onTap: () {
                        _wallLog.info('Header: select ${klasse.name}');
                        if (onSelectKlasse != null) {
                          onSelectKlasse!(klasseId);
                        } else {
                          _openHeaderMenu(context, klasse);
                        }
                      },
                      onSecondaryTap: () => _openHeaderMenu(context, klasse),
                      onLongPress: () => _openHeaderMenu(context, klasse),
                      child: Tooltip(
                        message: 'Klick: Klasse öffnen  ·  Rechtsklick/Halten: '
                            'Menü  ·  Ziehen: Reihenfolge',
                        waitDuration: const Duration(milliseconds: 700),
                        child: ValueListenableBuilder<Map<String, int>>(
                          valueListenable: model.stundeCountByKlasse,
                          builder: (context, counts, _) => _HeaderCard(
                            klasse: klasse,
                            elevation: hovering ? 4 : 1,
                            highlight: hovering,
                            raumName: raumName,
                            occupiedSlots: counts[klasse.id!] ?? 0,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _openHeaderMenu(BuildContext context, Klasse klasse) async {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final size = box.size;

    // Per-column quick edits (rename / color / klassenraum) always show
    // — they target the Klasse *doc* and are independent of the layout
    // preset. "In Verwaltung öffnen" is the consistent shortcut to the
    // admin screen across all anchor kinds. In Custom mode we append
    // layout-edit actions below a divider so the user can replace /
    // insert / remove this column.
    final items = <PopupMenuEntry<String>>[
      const PopupMenuItem(
        value: 'rename',
        child: ListTile(
          leading: Icon(Icons.edit_outlined),
          title: Text('Umbenennen'),
          dense: true,
        ),
      ),
      const PopupMenuItem(
        value: 'color',
        child: ListTile(
          leading: Icon(Icons.palette_outlined),
          title: Text('Farbe ändern'),
          dense: true,
        ),
      ),
      const PopupMenuItem(
        value: 'klassenraum',
        child: ListTile(
          leading: Icon(Icons.meeting_room_outlined),
          title: Text('Klassenraum'),
          dense: true,
        ),
      ),
      const PopupMenuDivider(),
      const PopupMenuItem(
        value: 'admin',
        child: ListTile(
          leading: Icon(Icons.open_in_new),
          title: Text('In Verwaltung öffnen…'),
          dense: true,
        ),
      ),
      if (isCustom) ...const [
        PopupMenuDivider(),
        PopupMenuItem(
          value: 'replace',
          child: ListTile(
            leading: Icon(Icons.swap_horiz),
            title: Text('Spalte ersetzen…'),
            dense: true,
          ),
        ),
        PopupMenuItem(
          value: 'insert',
          child: ListTile(
            leading: Icon(Icons.add),
            title: Text('Spalte rechts einfügen…'),
            dense: true,
          ),
        ),
        PopupMenuItem(
          value: 'remove',
          child: ListTile(
            leading: Icon(Icons.close),
            title: Text('Spalte entfernen'),
            dense: true,
          ),
        ),
      ],
    ];

    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        topLeft.dx,
        topLeft.dy + size.height,
        overlay.size.width - topLeft.dx - size.width,
        0,
      ),
      items: items,
    );
    if (!context.mounted || choice == null) return;

    switch (choice) {
      case 'rename':
        final name = await _promptKlasseName(context, initial: klasse.name);
        if (name != null && name.isNotEmpty && context.mounted) {
          await model.renameKlasse(klasse, name);
        }
      case 'color':
        final color = await _pickColor(context, initial: klasse.color);
        if (color != null && context.mounted) {
          await model.setKlasseColor(klasse, color);
        }
      case 'klassenraum':
        final raumId = await _pickKlassenRaum(
          context,
          currentRaumId: klasse.klassenRaumId,
        );
        if (raumId != null && context.mounted) {
          // raumId == '' means "kein Raum" (remove)
          await model.setKlassenRaum(klasse, raumId.isEmpty ? null : raumId);
        }
      case 'admin':
        if (!context.mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const KlassenScreen()),
        );
      case 'replace':
        final picked = await _pickColumnAnchor(
          context,
          model,
          excluded: layout.value.toSet().difference({anchor}),
        );
        if (picked == null) return;
        final next = [...layout.value]..[index] = picked;
        layout.value = List<ColumnAnchor>.unmodifiable(next);
        model.persistHybridLayout(layout.value);
      case 'insert':
        final picked = await _pickColumnAnchor(
          context,
          model,
          excluded: layout.value.toSet(),
        );
        if (picked == null) return;
        final next = [...layout.value]..insert(index + 1, picked);
        layout.value = List<ColumnAnchor>.unmodifiable(next);
        model.persistHybridLayout(layout.value);
      case 'remove':
        final next = [...layout.value]..removeAt(index);
        layout.value = List<ColumnAnchor>.unmodifiable(next);
        model.persistHybridLayout(layout.value);
    }
  }
}

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({
    required this.klasse,
    this.elevation = 1,
    this.highlight = false,
    this.widthOverride,
    this.raumName,
    this.occupiedSlots,
  });

  final Klasse klasse;
  final double elevation;
  final bool highlight;
  final double? widthOverride;
  final String? raumName;

  /// P6-105: occupied-slot count for the klasse. Null for the drag
  /// feedback / childWhenDragging variants where the counter would
  /// just be visual noise.
  final int? occupiedSlots;

  @override
  Widget build(BuildContext context) {
    final bg = Color(klasse.color);
    final fg = ThemeData.estimateBrightnessForColor(bg) == Brightness.dark
        ? Colors.white
        : Colors.black87;
    return Material(
      elevation: elevation,
      color: bg,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: widthOverride,
        height: _headerHeight,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: highlight
              ? Border.all(
                  color: Theme.of(context).colorScheme.primary,
                  width: 2,
                )
              : null,
        ),
        child: Stack(
          children: [
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: raumName != null
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            klasse.name,
                            style: TextStyle(
                              color: fg,
                              fontWeight: FontWeight.w600,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            raumName!,
                            style: TextStyle(
                              color: fg.withValues(alpha: 0.75),
                              fontSize: 11,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      )
                    : Text(
                        klasse.name,
                        style: TextStyle(
                          color: fg,
                          fontWeight: FontWeight.w600,
                        ),
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                      ),
              ),
            ),
            if (occupiedSlots != null)
              Positioned(
                top: 2,
                right: 4,
                child: _HeaderCounterBadge(
                  text: '$occupiedSlots',
                  fill: fg,
                  tooltip: 'Belegte Stunden',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Plain header tile used for Lehrer / Raum columns. Optional [counter]
/// shows a top-right pill — used by Phase 6 (P6-1, P6-2) to display
/// the lehrer's weighted Stundenzahl / weeklyHours target and the
/// raum's occupied-slot count.
class _SimpleHeaderCard extends StatelessWidget {
  const _SimpleHeaderCard({
    required this.label,
    required this.color,
    this.counter,
    this.counterTooltip,
    this.counterHighlight = false,
  });

  final String label;
  final Color color;
  final String? counter;
  final String? counterTooltip;

  /// When true, render the counter in the theme's `error` colour. Used
  /// by the Lehrer header to flag negative Stundendifferenz at a glance.
  final bool counterHighlight;

  @override
  Widget build(BuildContext context) {
    final fg = ThemeData.estimateBrightnessForColor(color) == Brightness.dark
        ? Colors.white
        : Colors.black87;
    return Material(
      elevation: 1,
      color: color,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        height: _headerHeight,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        alignment: Alignment.center,
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(8)),
        child: Stack(
          children: [
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Text(
                  label,
                  style: TextStyle(color: fg, fontWeight: FontWeight.w600),
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (counter != null)
              Positioned(
                top: 2,
                right: 4,
                child: _HeaderCounterBadge(
                  text: counter!,
                  fill: counterHighlight
                      ? Theme.of(context).colorScheme.error
                      : fg,
                  tooltip: counterTooltip,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Compact pill used at the top-right of every header card to surface
/// the per-anchor counter (occupied-slot count for klasse/raum, weighted
/// Stundenzahl for lehrer). Stays a single widget so the three header
/// builders share one visual vocabulary.
class _HeaderCounterBadge extends StatelessWidget {
  const _HeaderCounterBadge({
    required this.text,
    required this.fill,
    this.tooltip,
  });

  final String text;

  /// Opaque fill of the pill. The text colour is auto-contrasted against it,
  /// so the chip stays fully readable on any header background (the previous
  /// translucent tint washed out against coloured klasse headers).
  final Color fill;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final solid = fill.withValues(alpha: 1.0);
    final textColor =
        ThemeData.estimateBrightnessForColor(solid) == Brightness.dark
            ? Colors.white
            : Colors.black87;
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: solid,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: textColor,
          fontSize: 10,
          fontWeight: FontWeight.w600,
          height: 1.1,
        ),
      ),
    );
    if (tooltip == null) return pill;
    return Tooltip(message: tooltip!, child: pill);
  }
}

/// Wraps a Lehrer/Raum header tile with the same drag-to-reorder
/// affordance the Klasse header has. The Klasse header has its own
/// bespoke drag/drop because it also owns a tap-to-edit menu and a
/// klassen-raum subtext — keeping it in one place is simpler than
/// retrofitting this generic wrapper.
///
/// When [onTap] is supplied (Custom mode) the wrapper also fires the
/// layout-edit menu on tap so Lehrer/Raum headers gain the same
/// Replace / Insert / Remove affordance the Klasse header has.
class _ReorderableHeader extends StatelessWidget {
  const _ReorderableHeader({
    required this.anchor,
    required this.index,
    required this.layout,
    required this.model,
    required this.isCustom,
    required this.child,
    this.onTap,
  });

  final ColumnAnchor anchor;
  final int index;
  final ValueNotifier<List<ColumnAnchor>> layout;
  final TimetableDataModel model;
  final bool isCustom;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Draggable<ColumnAnchor>(
      data: anchor,
      feedback: Material(
        color: Colors.transparent,
        child: SizedBox(width: _cellWidth, child: child),
      ),
      childWhenDragging: Opacity(opacity: 0.3, child: child),
      child: DragTarget<ColumnAnchor>(
        // Allow cross-kind drag-reorder in Custom mode — kind-presets
        // contain only one kind anyway, so the constraint added nothing
        // there and blocked legitimate Custom-mode reorders.
        onWillAcceptWithDetails: (d) => d.data != anchor,
        onAcceptWithDetails: (d) {
          reorderLayoutAnchor(layout, d.data, index);
          _persistLayoutChange(model, layout.value, isCustom: isCustom);
        },
        builder: (context, candidate, _) {
          final hovering = candidate.isNotEmpty;
          final tile = Tooltip(
            message: onTap != null
                ? 'Klick: Spaltenmenü  ·  Ziehen: Reihenfolge ändern'
                : 'Ziehen: Reihenfolge ändern',
            waitDuration: const Duration(milliseconds: 700),
            child: Container(
              decoration: hovering
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.primary,
                        width: 2,
                      ),
                    )
                  : null,
              child: child,
            ),
          );
          if (onTap == null) return tile;
          return GestureDetector(onTap: onTap, child: tile);
        },
      ),
    );
  }
}

/// Persistence path for layout reorders. Custom-mode reorders need to
/// write the full mixed-kind list to `hybridLayout`; kind-preset reorders
/// stay in their per-kind field. Centralised here so the Klasse header
/// and the generic [_ReorderableHeader] share the same branch.
void _persistLayoutChange(
  TimetableDataModel model,
  List<ColumnAnchor> layout, {
  required bool isCustom,
}) {
  if (isCustom) {
    model.persistHybridLayout(layout);
  } else {
    model.persistPresetOrder(layout);
  }
}

/// Trailing "+ Spalte" cell in the Custom-mode header row. Mirrors the
/// shape of the old `_AddKlasseButton` (Phase 3 removed) so the visual
/// vocabulary stays consistent across "add an anchor of any kind".
class _AddColumnButton extends StatelessWidget {
  const _AddColumnButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: _cellWidth,
      height: _headerHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: OutlinedButton.icon(
          icon: const Icon(Icons.add),
          label: const Text('Spalte'),
          onPressed: onPressed,
        ),
      ),
    );
  }
}

class _RowLabel extends StatelessWidget {
  const _RowLabel({
    required this.day,
    required this.slot,
    required this.isFirstOfDay,
  });

  final int day;
  final int slot;
  final bool isFirstOfDay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dividerColor = theme.dividerColor;
    final dividerWidth = isFirstOfDay ? _dayDividerWidth : _slotDividerWidth;
    return Container(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: dividerColor, width: dividerWidth),
        ),
      ),
      child: SizedBox(
        width: _leadingWidth,
        height: _cellHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (isFirstOfDay)
                Text(
                  _weekdayLabels[day - 1],
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              Text('$slot.', style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}
