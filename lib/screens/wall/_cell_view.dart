part of 'wall_screen.dart';

class _CellView extends StatelessWidget {
  const _CellView({
    required this.model,
    required this.cellKey,
    required this.isFirstOfDay,
    required this.ui,
  });

  final TimetableDataModel model;
  final CellKey cellKey;

  /// True when this cell is the first slot of a new day — renders a thicker
  /// top border (`_dayDividerWidth`) instead of the thin slot divider.
  final bool isFirstOfDay;
  final _WallUiState ui;

  /// True when a multi-slot drag would render OverflowBox-mirror stripes
  /// over this cell's top divider — i.e. an even-slot cell that isn't the
  /// first slot of the day. Used to scope the dragSession listener to
  /// cells where suppression can actually apply; odd cells and slot-1
  /// cells skip the listener and stay constant.
  bool get _canHaveMirrorAbove => cellKey.slot.isEven && cellKey.slot > 1;

  @override
  Widget build(BuildContext context) {
    final dividerWidth = isFirstOfDay ? _dayDividerWidth : _slotDividerWidth;
    // Body is allocated once per _CellView build pass and passed via
    // ValueListenableBuilder.child for the cells that need it, so a drag
    // session change only rebuilds the lightweight border wrapper — the
    // BlinkOverlay / SizedBox / Padding / CellState listener / occupied
    // or empty cell subtree below is reused element-by-element.
    final body = _BlinkOverlay(
      model: model,
      matches: (k) => k == cellKey,
      child: SizedBox(
        width: _cellWidth,
        height: _cellHeight,
        // Always-present Stack (Engineering Principle 7): the plan-preview
        // ghost overlay is a permanent later child, rendering zero-size
        // unless the active preview holds a change for this cell. Clip.none
        // so the drop-affordance icon strip floating above the cell isn't
        // clipped at this new boundary.
        child: Stack(
          fit: StackFit.passthrough,
          clipBehavior: Clip.none,
          children: [
            Padding(
              // Horizontal-only padding so the DragTarget hit area covers
              // the full row height (no vertical gap between odd / even
              // cells beyond the slot divider line itself). With vertical
              // padding the dead zone between cells was ~4.5 px, large
              // enough for the pointer to miss the drop target during a
              // careful gesture; horizontal padding alone keeps cells
              // visually separated and the divider line legible without
              // costing hit-test reachability.
              padding: const EdgeInsets.symmetric(
                horizontal: _cellHorizontalPadding,
              ),
              child: ValueListenableBuilder<CellState>(
                valueListenable: model.cellAt(cellKey),
                builder: (context, state, _) {
                  if (state.isEmpty) {
                    return _EmptyCell(model: model, cellKey: cellKey, ui: ui);
                  }
                  return _OccupiedCell(
                    model: model,
                    cellKey: cellKey,
                    state: state,
                    ui: ui,
                  );
                },
              ),
            ),
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: _cellHorizontalPadding,
                ),
                child: _PlanPreviewCellOverlay(
                  model: model,
                  cellKeys: [cellKey],
                  ui: ui,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    final defaultDividerColor = Theme.of(context).dividerColor;
    // Per-cell RepaintBoundary: hover, conflict-pulse, drop-target hover
    // and blink-overlay updates change one cell at a time. Without a
    // boundary the whole wall's layer is invalidated on every such tick;
    // with one, only the affected cell re-rasterizes.
    if (!_canHaveMirrorAbove) {
      return RepaintBoundary(
        // Stable per-cell key so widget tests can locate any cell by its
        // [CellKey] (`find.byKey(ValueKey(CellKey(...)))`). Unique among
        // column siblings (one (day, slot) each) and across columns (the
        // anchor differs). Cheap, unconditional.
        key: ValueKey(cellKey),
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: defaultDividerColor,
                width: dividerWidth,
              ),
            ),
          ),
          child: body,
        ),
      );
    }
    // Even-slot cell (slot > 1): the OverflowBox-mirror stripes from the
    // anchor cell above would otherwise be bisected by this cell's own
    // slot-divider line during a multi-slot drag. Listen to the drag
    // session and paint the divider transparent for the duration of
    // such a drag — width stays the same so column-bottom alignment is
    // preserved. The VLB's `child` parameter keeps the body subtree
    // cached, so drag start/end only repaints the lightweight Container
    // wrapper instead of re-instantiating the cell content.
    return RepaintBoundary(
      key: ValueKey(cellKey),
      child: ValueListenableBuilder<DragSession?>(
        valueListenable: ui.dragSession,
        child: body,
        builder: (context, session, child) {
          final suppress =
              session != null && session.isMultiSlotSource;
          return Container(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: suppress ? Colors.transparent : defaultDividerColor,
                  width: dividerWidth,
                ),
              ),
            ),
            child: child,
          );
        },
      ),
    );
  }
}

/// Brief amber flash painted over a cell when [TimetableDataModel.remoteChanges]
/// fires a [RemoteChange] whose `cell` satisfies [matches]. Local writes never
/// reach this stream â€” only changes from another instance â€” so the user sees
/// a visible cue of "someone else just edited this".
class _BlinkOverlay extends StatefulWidget {
  const _BlinkOverlay({
    required this.model,
    required this.matches,
    required this.child,
  });

  final TimetableDataModel model;
  final bool Function(CellKey) matches;
  final Widget child;

  @override
  State<_BlinkOverlay> createState() => _BlinkOverlayState();
}

class _BlinkOverlayState extends State<_BlinkOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  StreamSubscription<RemoteChange>? _sub;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
      value: 0,
    );
    _sub = widget.model.remoteChanges.listen((event) {
      if (!mounted) return;
      if (!widget.matches(event.cell)) return;
      _ctrl.reverse(from: 1.0);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // clipBehavior: Clip.none so the cell's drop-affordance icon strip (which
    // renders above the cell with a negative-top Positioned) is not clipped
    // away at the cell boundary. The amber flash overlay uses Positioned.fill
    // and so is unaffected.
    return Stack(
      clipBehavior: Clip.none,
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _ctrl,
              builder: (context, _) {
                if (_ctrl.value == 0) return const SizedBox.shrink();
                return Container(
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: 0.45 * _ctrl.value),
                    borderRadius: BorderRadius.circular(6),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

