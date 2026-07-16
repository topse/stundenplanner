part of 'wall_screen.dart';

/// Wraps the wall viewport with a fallback drop target that catches any
/// Stunde drag released outside an actual cell — the whitespace right of
/// the last column, below the last row, on column headers, etc. The
/// deepest-target-wins rule of Flutter's drag system means cell-level
/// `DragTarget<Stunde>`s still claim drops that land on them; this only
/// fires when nothing inner accepted.
///
/// Wall-origin drags → delete every partner Stunde (same as the Lehrer
/// sidebar's delete-drop zone). Sidebar-origin drags → silent discard;
/// the phantom Stunde was never persisted.
///
/// The hint chip ("Hier ablegen um zu löschen") is centered inside the
/// actual empty region of the viewport and only shown while the pointer
/// is *in* that empty region — see [_OutsideDeleteHint].
class _OutsideDropZone extends StatefulWidget {
  const _OutsideDropZone({
    required this.model,
    required this.dragSession,
    required this.contentWidth,
    required this.headerHeight,
    required this.bodyHeight,
    required this.wallScale,
    required this.child,
  });

  final TimetableDataModel model;
  final ValueNotifier<DragSession?> dragSession;
  final Widget child;

  /// Unscaled total width of the wall content (labels column + every anchor
  /// column). Combined with [wallScale] to know where the columns end on
  /// screen — past that is the empty area the hint chip is centered in.
  final double contentWidth;

  /// Unscaled header strip height. Used together with [bodyHeight] to
  /// detect bottom empty space (when the wall content doesn't fill the
  /// viewport vertically).
  final double headerHeight;

  /// Unscaled body height (every day × slot in the grid).
  final double bodyHeight;

  /// Current zoom of the wall viewport — multiplies into the unscaled
  /// content dimensions so the empty-area math reflects what the user
  /// actually sees.
  final ValueListenable<double> wallScale;

  @override
  State<_OutsideDropZone> createState() => _OutsideDropZoneState();
}

class _OutsideDropZoneState extends State<_OutsideDropZone> {
  /// True iff the drag pointer is currently positioned past the
  /// scaled-content extent in either dimension — i.e. genuinely in the
  /// whitespace outside the columns/body. Distinct from "the drag is
  /// hovering my region" (which is true for column headers, source cells,
  /// any settled cell) because those don't all publish
  /// [HoveredDropTarget]; the pointer-position check is authoritative for
  /// "really over empty space".
  final ValueNotifier<bool> _pointerInEmpty = ValueNotifier<bool>(false);

  /// Key on the inner Stack so we can resolve the drag pointer's global
  /// offset to local coordinates inside the wall viewport region.
  final GlobalKey _wallKey = GlobalKey();

  @override
  void dispose() {
    _pointerInEmpty.dispose();
    super.dispose();
  }

  /// Convert the drag pointer's global offset to local viewport coords
  /// and decide whether it sits in the empty area. The viewport's clamp
  /// pins content to the top-left when it fits, so we can compare
  /// directly against `contentWidth × scale` / `(header+body) × scale`
  /// without needing to know the internal scroll offset (when content
  /// overflows, the scroll keeps it filling the viewport and the formula
  /// naturally classifies everything as "occupied" — correct).
  bool _computeInEmpty(Offset globalOffset) {
    final box = _wallKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return false;
    final local = box.globalToLocal(globalOffset);
    final size = box.size;
    if (local.dx < 0 ||
        local.dy < 0 ||
        local.dx > size.width ||
        local.dy > size.height) {
      // Pointer is outside the wall viewport entirely (e.g. over the
      // Lehrer sidebar). The sidebar owns the delete affordance there;
      // ours should stay quiet.
      return false;
    }
    final scale = widget.wallScale.value;
    final scaledContentW = widget.contentWidth * scale;
    final scaledTotalH = (widget.headerHeight + widget.bodyHeight) * scale;
    // Small slop so cells right at the column boundary don't make the
    // hint flicker in/out as the user grazes the edge.
    const slop = 4.0;
    final inOccupied = local.dx < scaledContentW - slop &&
        local.dy < scaledTotalH - slop;
    return !inOccupied;
  }

  @override
  Widget build(BuildContext context) {
    return DragTarget<Stunde>(
      // Same filter the cell-level DragTarget<Stunde>s use — only the
      // anchor stunde of the active session. Guarantees the candidate
      // list only fills for our own wall drag (incl. sidebar phantom),
      // not for an unrelated Draggable<Stunde> elsewhere in the app.
      onWillAcceptWithDetails: (d) {
        final session = widget.dragSession.value;
        if (session == null) return false;
        // Match the source Draggable's `data`, not the hit-tested anchor —
        // see [DragSession.dragDataId].
        return d.data.id == session.dragDataId;
      },
      onMove: (d) {
        final inEmpty = _computeInEmpty(d.offset);
        if (_pointerInEmpty.value != inEmpty) {
          _pointerInEmpty.value = inEmpty;
        }
      },
      onLeave: (_) {
        if (_pointerInEmpty.value) _pointerInEmpty.value = false;
      },
      onAcceptWithDetails: (_) async {
        final session = widget.dragSession.value;
        if (session == null) return;
        // Only delete when the pointer is actually in the empty area.
        // We can't gate this via onWillAccept — Flutter evaluates that
        // once on region-entry and not per pointer-move, so by drop time
        // we'd be locked into the entry-time value. The inner cell-level
        // DragTargets reject the drop on source / invalid-target cells
        // (their onWillAccept gates by [stundeTarget] != null), so the
        // outer is the only candidate left — without this guard, dropping
        // on a source cell would silently delete the Plättchen instead
        // of letting it snap back.
        if (!_pointerInEmpty.value) {
          _wallLog.info(
            'OutsideDrop: drop landed on occupied area — no-op '
            '(source cell or column header, not empty whitespace)',
          );
          return;
        }
        if (session.isFromSidebar) {
          _wallLog.info('OutsideDrop: sidebar drag discarded');
          return;
        }
        _wallLog.info(
          'OutsideDrop: delete ${session.partners.length} partner(s) '
          '(kind=${session.splitCoupled ? "splitCoupled" : session.isCoupled ? "coupled" : session.isGroup ? "group" : session.isMultiSlotSource ? "collapsedPair" : "solo"})',
        );
        if (session.splitCoupled) {
          // Split drag = one member isolated; trash only that one (and
          // uncouple a lone survivor), not the whole couple.
          await widget.model.deleteSplitCoupledMember(session.stunde);
        } else {
          // Coupling-aware + sanity-suppressed across the batch so deleting a
          // coupled pair doesn't transiently leave (and trip on) a 1-member
          // group between the per-partner deletes.
          await widget.model.deleteStundenWithCouplingGroups(session.partners);
        }
      },
      builder: (context, candidate, _) {
        return Stack(
          key: _wallKey,
          fit: StackFit.passthrough,
          children: [
            widget.child,
            // Hint is always mounted (opacity-toggled) so the widget tree
            // stays stable — same family as the other always-on overlays
            // in the wall. Visibility / placement are driven by the two
            // notifiers it watches plus the LayoutBuilder inside.
            Positioned.fill(
              child: IgnorePointer(
                child: _OutsideDeleteHint(
                  pointerInEmpty: _pointerInEmpty,
                  contentWidth: widget.contentWidth,
                  headerHeight: widget.headerHeight,
                  bodyHeight: widget.bodyHeight,
                  wallScale: widget.wallScale,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// "Drop to delete" affordance shown when the drag pointer is in the
/// actual empty region of the wall (not just somewhere over the viewport,
/// and explicitly **not** over the source cell where the dragged
/// Plättchen lives). Centering: when there's right empty space, between
/// the rightmost column edge and the viewport's right edge; otherwise
/// when there's bottom empty space, between the body's bottom edge and
/// the viewport bottom. Visibility is gated by [pointerInEmpty] — the
/// outside drop zone updates that from the drag pointer's local
/// position, so source cells (no publish path) no longer falsely show
/// the hint.
///
/// **Tree stability:** the widget hierarchy below is constant across
/// every rebuild — only the [Positioned]'s offsets and the
/// [AnimatedOpacity]'s target value change.
class _OutsideDeleteHint extends StatelessWidget {
  const _OutsideDeleteHint({
    required this.pointerInEmpty,
    required this.contentWidth,
    required this.headerHeight,
    required this.bodyHeight,
    required this.wallScale,
  });

  final ValueListenable<bool> pointerInEmpty;
  final double contentWidth;
  final double headerHeight;
  final double bodyHeight;
  final ValueListenable<double> wallScale;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    // The chip itself never changes shape — extracted so the rebuilds
    // below don't reconstruct it.
    final chip = Material(
      color: scheme.errorContainer.withValues(alpha: 0.94),
      borderRadius: BorderRadius.circular(14),
      elevation: 8,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: scheme.error, width: 2),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.delete_outline,
              size: 32,
              color: scheme.onErrorContainer,
            ),
            const SizedBox(width: 12),
            Text(
              'Hier ablegen\num zu löschen',
              textAlign: TextAlign.center,
              style: textTheme.titleSmall?.copyWith(
                color: scheme.onErrorContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final vw = constraints.maxWidth;
        final vh = constraints.maxHeight;
        return ValueListenableBuilder<double>(
          valueListenable: wallScale,
          builder: (context, scale, _) {
            return ValueListenableBuilder<bool>(
              valueListenable: pointerInEmpty,
              builder: (context, inEmpty, _) {
                final scaledContentW = contentWidth * scale;
                final scaledTotalH = (headerHeight + bodyHeight) * scale;
                // Same slop the pointer-in-empty check uses — keeps the
                // chip placement consistent with what triggered it.
                const minEmptyPx = 60.0;
                final hasRightEmpty = scaledContentW + minEmptyPx < vw;
                final hasBottomEmpty = scaledTotalH + minEmptyPx < vh;

                double centerX;
                double centerY;
                if (hasRightEmpty) {
                  centerX = (scaledContentW + vw) / 2;
                  centerY = vh / 2;
                } else if (hasBottomEmpty) {
                  centerX = vw / 2;
                  centerY = (scaledTotalH + vh) / 2;
                } else {
                  // No sensible empty area — keep the chip mounted but
                  // hidden so the widget tree stays stable.
                  centerX = vw / 2;
                  centerY = vh / 2;
                }

                final visible = inEmpty &&
                    (hasRightEmpty || hasBottomEmpty);

                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned(
                      left: centerX,
                      top: centerY,
                      child: FractionalTranslation(
                        translation: const Offset(-0.5, -0.5),
                        child: AnimatedOpacity(
                          opacity: visible ? 1.0 : 0.0,
                          duration: const Duration(milliseconds: 140),
                          child: chip,
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }
}
