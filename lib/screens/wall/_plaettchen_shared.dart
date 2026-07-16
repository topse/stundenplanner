part of 'wall_screen.dart';

/// Shared drag/drop state and pointer-event handling for `_PlaettchenCell`.
///
/// Mouse pointer-down arms the drag-preview session immediately so conflict
/// outlines render before the user moves; touch pointer-down is skipped and
/// the session is published only on the first [onDragUpdateEvent] (post-slop)
/// to avoid blinking drop visuals on a tap. [_pendingSession] is held locally
/// across [onDragStartedEvent] → [onDragEndEvent] so an instant accept-and-
/// release tap that never reached `onDragUpdate` still unlocks its partners.
mixin _PlaettchenDragMixin<W extends StatefulWidget> on State<W> {
  bool _dragHasStarted = false;
  DragSession? _pendingSession;

  TimetableDataModel get dragModel;
  _WallUiState get dragUi;

  /// Short label for diagnostic logs (e.g. "Plaettchen", "CollapsedPairCell").
  String get dragLogLabel;

  /// Build a fresh [DragSession] from current cell state. Returns null when
  /// the source has nothing to drag.
  DragSession? buildDragSession();

  void onPointerDownEvent(PointerDownEvent event) {
    _wallLog.info(
      '$dragLogLabel.onPointerDown: kind=${event.kind.name} '
      'buttons=${event.buttons} dragHasStarted=$_dragHasStarted '
      'sessionActive=${dragUi.dragSession.value != null}',
    );
    if (event.buttons & kPrimaryButton == 0) return;
    _dragHasStarted = false;
    if (event.kind == PointerDeviceKind.touch) return;
    if (dragUi.dragSession.value != null) return;
    final session = buildDragSession();
    if (session == null) return;
    dragUi.dragSession.value = session;
  }

  void onPointerEndedWithoutDragEvent(PointerEvent event) {
    _wallLog.info(
      '$dragLogLabel.onPointerEnded(${event.runtimeType}): '
      'kind=${event.kind.name} dragHasStarted=$_dragHasStarted '
      'sessionActive=${dragUi.dragSession.value != null}',
    );
    if (_dragHasStarted) return;
    if (dragUi.dragSession.value != null) {
      dragUi.dragSession.value = null;
    }
  }

  void onDragStartedEvent() {
    final session = dragUi.dragSession.value ?? buildDragSession();
    if (session == null) return;
    _dragHasStarted = true;
    _pendingSession = session;
    for (final p in session.partners) {
      if (p.id != null) dragModel.lock(p.id!);
    }
    _wallLog.info(
      '$dragLogLabel.onDragStarted: partners=${session.partners.length} '
      'copy=${session.copyMode} '
      'coupling=${session.stunde.couplingGroupId != null}',
    );
  }

  void onDragUpdateEvent(DragUpdateDetails details) {
    final pending = _pendingSession;
    if (pending == null) return;
    if (dragUi.dragSession.value != null) return;
    dragUi.dragSession.value = pending;
  }

  void onDragEndEvent(DraggableDetails details) {
    final session = _pendingSession;
    _wallLog.info(
      '$dragLogLabel.onDragEnd: accepted=${details.wasAccepted} '
      'sessionPresent=${session != null} '
      'partners=${session?.partners.length ?? 0}',
    );
    if (session != null) {
      for (final p in session.partners) {
        if (p.id != null) dragModel.unlock(p.id!);
      }
    }
    _pendingSession = null;
    dragUi.dragSession.value = null;
    _dragHasStarted = false;
  }
}

/// Background tint of a Plättchen body for the given [anchor] (D1):
/// Klassen-Mode → lehrer.color, Lehrer/Raum-Mode → klasse.color. Falls back
/// to the theme's surface tint when the relevant doc hasn't loaded yet.
/// Single source of truth so the settled body, the drag feedback card and
/// the coupling partner-pulse can't drift on what "the Plättchen colour" is.
Color plaettchenBackgroundColor({
  required ColumnAnchor anchor,
  required Lehrer? lehrer,
  required Klasse? klasse,
  required BuildContext context,
}) {
  if (anchor is KlasseAnchor) {
    return lehrer != null
        ? Color(lehrer.color)
        : Theme.of(context).colorScheme.surfaceContainerHighest;
  }
  return klasse != null
      ? Color(klasse.color)
      : Theme.of(context).colorScheme.surfaceContainerHighest;
}

/// Visual body for one teacher's Plättchen. Used by `_PlaettchenCell`
/// for every teacher Expanded child in the row; the [compact] flag flips
/// font weights / sizes for the multi-slot run variant.
///
/// Container is always-on (animated props only) so the Draggable's tree depth
/// stays stable across hover/conflict transitions — see
/// `feedback_draggable_tree_depth.md`.
class _PlaettchenBody extends StatelessWidget {
  const _PlaettchenBody({
    required this.anchor,
    required this.klasse,
    required this.lehrer,
    required this.fach,
    required this.teacherConflict,
    required this.roomConflict,
    this.teacherNameConflict,
    this.raumName,
    this.raumIsInherited = false,
    this.raumHasConflict = false,
    this.isHovered = false,
    this.isHighlighted = false,
    this.compact = false,
  });

  /// Column anchor kind. Drives the primary/secondary line swap and the
  /// background colour (D1): Klassen-Mode uses lehrer.color; Lehrer- and
  /// Raum-Mode use klasse.color.
  final ColumnAnchor anchor;

  /// The Stunde's [Klasse] — required for Lehrer- and Raum-Mode primary
  /// line + background tint. May be null when the doc hasn't loaded yet.
  final Klasse? klasse;

  final Lehrer? lehrer;
  final Fach? fach;

  /// True when this stunde's teacher is also booked at the same day/slot in
  /// another klasse. Drives the red conflict border and — wherever the
  /// teacher is currently shown as text — replaces the teacher name with a
  /// red [_ConflictBadge]. In Lehrer-mode the teacher *is* the column
  /// anchor, so only the border lights up.
  final bool teacherConflict;

  /// Drives the teacher-name [_ConflictBadge] (Klassen primary line / Raum
  /// secondary line) independently of [teacherConflict] (which drives the
  /// border). Defaults to [teacherConflict]. Split so a *drag-time* drop-target
  /// prediction can light the border without red-badging the settled
  /// occupant's name — the occupant isn't the conflicting party, only the
  /// would-be drop is (#20). Pass the **persistent** (real-DB) conflict here.
  final bool? teacherNameConflict;

  /// True when this stunde's effective room is also occupied at the same
  /// day/slot in another klasse. Drives the red conflict border and — when
  /// the room is shown in the secondary line — replaces "R …" with a red
  /// [_ConflictBadge]. In Raum-mode the room *is* the column anchor, so
  /// only the border lights up.
  final bool roomConflict;

  /// Display name of the effective room for this Stunde (own or inherited).
  final String? raumName;

  /// True when [raumName] comes from the Klasse's Klassenraum rather than
  /// the Stunde's own [raumId]. Shown italic.
  final bool raumIsInherited;

  /// True when another Klasse occupies the same room in the same day/slot.
  /// Drives the inline room [_ConflictBadge] in place of plain "R …".
  /// Distinct from [roomConflict] only at the call site (collapsed pairs OR
  /// in the even-slot partner's flag); the visual is identical.
  final bool raumHasConflict;

  /// True while the cursor sits over the parent and no drag is active —
  /// drives a subtle elevation bump.
  final bool isHovered;

  /// True when this Plättchen is "hervorgehoben" — renders the card rotated
  /// 20° so highlighted items stand out visually.
  final bool isHighlighted;

  /// Collapsed-pair styling (lighter font weight, smaller fach text, slightly
  /// different conflict shadow). Default false = single-cell styling.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    // D1: Klassen-Mode → lehrer.color (the most identifying non-anchor info
    // when the column is the klasse); Lehrer/Raum modes → klasse.color.
    final bg = plaettchenBackgroundColor(
      anchor: anchor,
      lehrer: lehrer,
      klasse: klasse,
      context: context,
    );
    final fg = ThemeData.estimateBrightnessForColor(bg) == Brightness.dark
        ? Colors.white
        : Colors.black87;
    final hasAnyConflict = teacherConflict || roomConflict;
    // The conflict glow is owned by [_CollisionVisual]; this AnimatedContainer
    // keeps only the hover/highlight elevation shadow.
    final shadows = <BoxShadow>[
      if (!hasAnyConflict && (isHovered || isHighlighted))
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.22),
          blurRadius: 6,
          offset: const Offset(0, 2),
        ),
    ];
    final primaryWeight = compact ? FontWeight.w600 : FontWeight.w700;
    final fachFontSize = compact ? 11.0 : 12.0;
    final primaryFontSize = compact ? 12.5 : 13.5;

    // Primary line = the entity most useful to identify the Stunde given the
    // column anchor:
    //   Klassen-Mode → lehrer (the column already shows klasse).
    //   Lehrer-Mode  → klasse (the column already shows lehrer).
    //   Raum-Mode    → klasse (the column already shows raum).
    final primaryText = switch (anchor) {
      KlasseAnchor() => lehrer?.shortName ?? '—',
      LehrerAnchor() => klasse?.name ?? '—',
      RaumAnchor() => klasse?.name ?? '—',
    };
    // The teacher is rendered as primary text only in Klassen-mode. In
    // Lehrer-mode the teacher is the column anchor (no body badge), and in
    // Raum-mode the teacher is shown inline in the secondary line — that
    // badge is emitted below.
    // Name badge uses the persistent (real-DB) conflict, NOT the drag-time
    // border prediction (see [teacherNameConflict]).
    final nameTeacherConflict = teacherNameConflict ?? teacherConflict;
    final teacherBadgeOnPrimary =
        nameTeacherConflict && anchor is KlasseAnchor && lehrer != null;

    // Secondary line content depends on anchor:
    //   Klassen + Lehrer: "R room / Fach" (room may collide → badge).
    //   Raum: "lehrer.shortName / Fach" (teacher may collide → badge;
    //                                    room is implicit from column).
    final secondarySpans = <InlineSpan>[];
    if (anchor is RaumAnchor) {
      if (lehrer != null) {
        if (nameTeacherConflict) {
          secondarySpans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: _ConflictBadge(
                label: lehrer!.shortName,
                fontSize: fachFontSize,
              ),
            ),
          );
        } else {
          secondarySpans.add(TextSpan(text: lehrer!.shortName));
        }
      }
      if (lehrer != null && fach != null) {
        secondarySpans.add(const TextSpan(text: ' / '));
      }
      if (fach != null) {
        secondarySpans.add(TextSpan(text: fach!.shortName));
      }
    } else {
      if (raumName != null) {
        if (raumHasConflict) {
          secondarySpans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: _ConflictBadge(
                label: 'R $raumName',
                italic: raumIsInherited,
                fontSize: fachFontSize,
              ),
            ),
          );
        } else {
          secondarySpans.add(
            TextSpan(
              text: 'R $raumName',
              style: TextStyle(
                fontStyle: raumIsInherited
                    ? FontStyle.italic
                    : FontStyle.normal,
              ),
            ),
          );
        }
      }
      if (raumName != null && fach != null) {
        secondarySpans.add(const TextSpan(text: ' / '));
      }
      if (fach != null) {
        secondarySpans.add(TextSpan(text: fach!.shortName));
      }
    }

    final inner = AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      // Vertical margin gives the body breathing room without affecting
      // the cell's DragTarget hit area (which now spans the full
      // `_cellHeight` thanks to the cell having horizontal-only padding
      // in `_CellView`). Without this the body would touch the slot
      // divider lines above and below; with it, the visual gap between
      // adjacent Plättchen matches the pre-dead-zone-fix layout while
      // the drop zone still reaches across the gap.
      margin: const EdgeInsets.symmetric(horizontal: 1, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        boxShadow: shadows,
      ),
      alignment: Alignment.center,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (teacherBadgeOnPrimary)
            _ConflictBadge(
              label: primaryText,
              fontSize: primaryFontSize,
              fontWeight: primaryWeight,
            )
          else
            Text(
              primaryText,
              style: TextStyle(color: fg, fontWeight: primaryWeight),
            ),
          if (secondarySpans.isNotEmpty)
            Text.rich(
              TextSpan(children: secondarySpans),
              style: TextStyle(color: fg, fontSize: fachFontSize),
            ),
        ],
      ),
    );
    final card = _CollisionVisual(
      borderRadius: BorderRadius.circular(6),
      teacherConflict: teacherConflict,
      roomConflict: roomConflict,
      child: inner,
    );
    if (isHighlighted) {
      return Transform.rotate(angle: 20 * pi / 180, child: card);
    }
    return card;
  }
}

/// Filter highlight ring rendered over a Plättchen that matches the
/// active wall filter. Per-teacher colours when multiple teachers are in
/// the teacher filter (so the user can tell them apart); a single accent
/// for the room filter. Thicker than the selection outline so it reads
/// over the teacher background.
class _FilterHighlightOutline extends StatelessWidget {
  const _FilterHighlightOutline({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color, width: 3),
        boxShadow: [
          BoxShadow(color: color.withValues(alpha: 0.45), blurRadius: 6),
        ],
      ),
    );
  }
}

/// Selection marker — 2 px primary-color outline over a Plättchen.
class _SelectionOutline extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: Theme.of(context).colorScheme.primary,
          width: 2.5,
        ),
      ),
    );
  }
}

/// Stack of small white attribute "chips" rendered in the Plättchen's
/// bottom-left corner.
///
/// Each chip shows the attribute's [name] (truncated to ≤4 characters) and
/// carries a soft drop shadow so it stays legible against arbitrary teacher
/// colours. With one or two chips the layout is plain side-by-side; with
/// three or more, the back chips peek out behind the front one with a slight
/// stagger to hint "there's more here" without consuming much horizontal
/// space.
///
/// The widget is reactive: it subscribes to the model's
/// [TimetableDataModel.attributeFor] notifier per id so a rename or factor
/// edit in the admin dialog re-renders the chip without anyone touching the
/// Stunde document. Unknown ids (transient race during deletion) are skipped.
class _AttributeBadgeStack extends StatelessWidget {
  const _AttributeBadgeStack({
    required this.attributeIds,
    required this.model,
    this.compact = false,
  });

  final List<String> attributeIds;
  final TimetableDataModel model;

  /// Smaller chip styling for the collapsed-pair variant.
  final bool compact;

  static const _maxNameChars = 4;

  static String _displayName(String name) {
    if (name.length <= _maxNameChars) return name;
    return name.substring(0, _maxNameChars);
  }

  @override
  Widget build(BuildContext context) {
    if (attributeIds.isEmpty) return const SizedBox.shrink();
    // We render at most three chips visually — additional attributes still
    // contribute to the value calc, but stacking more than three peeks would
    // clutter the corner without adding information. The user sees the full
    // list via the context menu's "Attribute…" entry.
    final visibleIds = attributeIds.length > 3
        ? attributeIds.sublist(0, 3)
        : attributeIds;
    final fontSize = compact ? 8.5 : 9.5;
    final padH = compact ? 3.0 : 4.0;
    final padV = compact ? 1.0 : 1.5;
    // Each subsequent chip slides 4 px right and sits 2 px lower so the back
    // ones peek out from under the front. Reverse the iteration order so the
    // first attribute renders frontmost.
    final children = <Widget>[];
    for (var i = visibleIds.length - 1; i >= 0; i--) {
      final id = visibleIds[i];
      children.add(
        Positioned(
          left: i * 4.0,
          bottom: i * 2.0,
          child: ValueListenableBuilder<Attribute?>(
            valueListenable: model.attributeFor(id),
            builder: (context, attr, _) {
              if (attr == null) return const SizedBox.shrink();
              return Container(
                padding: EdgeInsets.symmetric(
                  horizontal: padH,
                  vertical: padV,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(3),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 2,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
                child: Text(
                  _displayName(attr.name),
                  style: TextStyle(
                    color: Colors.black87,
                    fontSize: fontSize,
                    fontWeight: FontWeight.w600,
                    height: 1.0,
                  ),
                ),
              );
            },
          ),
        ),
      );
    }
    // The Stack needs a fixed slot wide enough for the deepest chip plus
    // its peeking offset. Tight sizing keeps the badge from overlapping the
    // teacher abbreviation.
    return SizedBox(
      width: 56,
      height: compact ? 18 : 22,
      child: Stack(clipBehavior: Clip.none, children: children),
    );
  }
}

/// Small "chain + K`<number>`" badge on coupled Plättchen. The number comes
/// from `model.couplingGroupNumbers`.
///
/// P6-3: the visual stays consistent across anchor kinds, but the
/// **tooltip** changes — in Klassen-Mode the partners live in *other*
/// klasse columns, in Lehrer/Raum-Mode they sit in the *same* cell. The
/// icon shifts to `swap_horizontal_circle_outlined` for the in-cell case
/// to hint at "these partners are bundled here", while the cross-column
/// case keeps the directional `link` icon.
class _CouplingBadge extends StatelessWidget {
  const _CouplingBadge({
    required this.groupId,
    required this.model,
    required this.columnAnchor,
    this.showPartnerKlasse = false,
  });

  final String groupId;
  final TimetableDataModel model;
  final ColumnAnchor columnAnchor;

  /// When true (and the column is a [KlasseAnchor]), the badge also names the
  /// coupled **partner class(es)** ("mit FI22b") instead of relying on the
  /// opaque coupling number alone. Used on the merged double-height coupled run
  /// so the pairing is readable without hovering.
  final bool showPartnerKlasse;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<String, int>>(
      valueListenable: model.couplingGroupNumbers,
      builder: (context, numbers, _) {
        final n = numbers[groupId];
        final anchor = columnAnchor;
        final inCell = anchor is! KlasseAnchor;
        final icon = inCell ? Icons.swap_horiz : Icons.link;
        final partnerNames = (showPartnerKlasse && anchor is KlasseAnchor)
            ? model.coupledPartnerKlasseNames(groupId, excludeKlasseId: anchor.id)
            : const <String>[];
        final partnerLabel =
            partnerNames.isEmpty ? null : 'mit ${partnerNames.join(', ')}';
        final tooltip = inCell
            ? 'Kopplung K${n ?? "?"} · Partner in dieser Zelle'
            : partnerLabel != null
                ? 'Kopplung K${n ?? "?"} · $partnerLabel'
                : 'Kopplung K${n ?? "?"} · Partner in anderen Klassenspalten';
        return Tooltip(
          message: tooltip,
          waitDuration: const Duration(milliseconds: 400),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 10, color: Colors.white),
                if (n != null) ...[
                  const SizedBox(width: 2),
                  Text(
                    'K$n',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                if (partnerLabel != null) ...[
                  const SizedBox(width: 3),
                  Flexible(
                    child: Text(
                      partnerLabel,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 9,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Floating action bar at bottom-right of the wall. When ≥2 Stunden are
/// selected it offers a "Koppeln" button; clicking it couples them via
/// `model.couple` and clears the selection.
class _CouplingActionBar extends StatelessWidget {
  const _CouplingActionBar({required this.model, required this.selection});

  final TimetableDataModel model;
  final ValueNotifier<Set<String>> selection;

  /// Expand [seed] to include the collapsed-run partner row of any selected
  /// stunde that belongs to a 2-slot run, so coupling a double-height
  /// selection pairs **both** rows (#16) — not just the odd one the user
  /// tapped (selecting a run only selects its odd-slot stunde).
  List<Stunde> _expandRunPartners(List<Stunde> seed) {
    final byId = <String, Stunde>{
      for (final s in seed)
        if (s.id != null) s.id!: s,
    };
    for (final s in seed) {
      final oddSlot = s.slot.isOdd ? s.slot : s.slot - 1;
      final run = model.runAt(s.klasseId, s.day, oddSlot);
      if (run == null) continue;
      for (final k in run.keys) {
        for (final partner in model.cellAt(k).value.stunden) {
          if (partner.id != null) byId[partner.id!] = partner;
        }
      }
    }
    return byId.values.toList();
  }

  Future<void> _couple(BuildContext context) async {
    final ids = selection.value.toList();
    var stunden = <Stunde>[
      for (final id in ids)
        if (model.stundeById(id) != null) model.stundeById(id)!,
    ];
    if (stunden.length < 2) return;
    // Pull in collapsed-run partner rows so a double-height selection couples
    // both slots, then group by (day, slot): each slot becomes its own
    // coupling group (a coupling group is a single-slot cross-class pair).
    stunden = _expandRunPartners(stunden);
    final bySlot = <(int, int), List<Stunde>>{};
    for (final s in stunden) {
      bySlot.putIfAbsent((s.day, s.slot), () => []).add(s);
    }
    final groups = [
      for (final g in bySlot.values)
        if (g.length >= 2) g,
    ];
    _wallLog.info(
      'CouplingActionBar.couple: ${stunden.length} stunden in '
      '${groups.length} slot-group(s)',
    );
    // Coupling means "same lesson in the same slot across different classes",
    // so every slot-group must sit in distinct klassen, use distinct teachers
    // (the same teacher can't be in two classes at once), and none may share
    // its slot with another teacher (coupling ⟂ multi-teacher). Reject the
    // whole gesture if any group is invalid so we never half-couple.
    if (groups.isEmpty || !groups.every(model.canCouple)) {
      _wallLog.info('CouplingActionBar.couple: rejected (inconsistent selection)');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Koppeln nur für einzelne Stunden im selben Slot (gleicher Tag '
            'und Stunde) aus verschiedenen Klassen mit verschiedenen '
            'Lehrkräften — nicht für Slots mit mehreren Lehrkräften.',
          ),
          duration: Duration(seconds: 4),
        ),
      );
      return;
    }
    // One undo entry for the whole gesture (both rows of a double-height pair).
    await model.withSuppressedSanityChecks(() async {
      for (final g in groups) {
        await model.couple(g);
      }
    });
    selection.value = const {};
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Set<String>>(
      valueListenable: selection,
      builder: (context, ids, _) {
        if (ids.length < 2) return const SizedBox.shrink();
        return Material(
          elevation: 6,
          borderRadius: BorderRadius.circular(28),
          color: Theme.of(context).colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${ids.length} ausgewählt',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton.icon(
                  onPressed: () => _couple(context),
                  icon: const Icon(Icons.link),
                  label: const Text('Koppeln'),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Auswahl aufheben',
                  onPressed: () => selection.value = const {},
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Drag feedback: a miniature Plättchen that sits under the cursor. Slightly
/// elevated so it reads as "in flight" and translucent so the drop target
/// underneath stays readable. `tall` doubles the height for collapsed-pair
/// drags so the feedback matches the source cell's footprint.
///
/// The body mirrors [_PlaettchenBody]'s anchor-driven layout so the picked-up
/// card looks the same as the settled cell it represents — primary line, bg
/// colour and secondary line all follow [anchor]:
///   - [KlasseAnchor] → lehrer-coloured bg, lehrer.shortName + (R room / fach)
///   - [LehrerAnchor] → klasse-coloured bg, klasse.name  + (R room / fach)
///   - [RaumAnchor]   → klasse-coloured bg, klasse.name  + (lehrer / fach)
/// The active [anchor] is normally the cell under the cursor, falling back to
/// the source column when no drop target is hovered — see
/// [_PlaettchenDragFeedback].
class _DragFeedback extends StatelessWidget {
  const _DragFeedback({
    required this.anchor,
    required this.klasse,
    required this.lehrer,
    required this.fach,
    this.raumName,
    this.raumIsInherited = false,
    this.width = _cellWidth - 8,
    this.slotCount = 1,
    this.isHighlighted = false,
  });

  final ColumnAnchor anchor;
  final Klasse? klasse;
  final Lehrer? lehrer;
  final Fach? fach;
  final String? raumName;
  final bool raumIsInherited;
  final double width;

  /// Number of slots the source cell spans. Drives the feedback card
  /// height so a collapsed-pair (or future longer run) drag's feedback
  /// matches the source footprint.
  final int slotCount;

  /// When true the feedback card is rendered rotated 20° to match the
  /// highlighted Plättchen it represents.
  final bool isHighlighted;

  @override
  Widget build(BuildContext context) {
    final bg = plaettchenBackgroundColor(
      anchor: anchor,
      lehrer: lehrer,
      klasse: klasse,
      context: context,
    );
    final fg = ThemeData.estimateBrightnessForColor(bg) == Brightness.dark
        ? Colors.white
        : Colors.black87;
    final height = slotCount * _cellHeight - 8;

    final primaryText = switch (anchor) {
      KlasseAnchor() => lehrer?.shortName ?? '—',
      LehrerAnchor() => klasse?.name ?? '—',
      RaumAnchor() => klasse?.name ?? '—',
    };
    final secondarySpans = <InlineSpan>[];
    if (anchor is RaumAnchor) {
      if (lehrer != null) {
        secondarySpans.add(TextSpan(text: lehrer!.shortName));
      }
      if (lehrer != null && fach != null) {
        secondarySpans.add(const TextSpan(text: ' / '));
      }
      if (fach != null) {
        secondarySpans.add(TextSpan(text: fach!.shortName));
      }
    } else {
      if (raumName != null) {
        secondarySpans.add(
          TextSpan(
            text: 'R $raumName',
            style: TextStyle(
              fontStyle:
                  raumIsInherited ? FontStyle.italic : FontStyle.normal,
            ),
          ),
        );
      }
      if (raumName != null && fach != null) {
        secondarySpans.add(const TextSpan(text: ' / '));
      }
      if (fach != null) {
        secondarySpans.add(TextSpan(text: fach!.shortName));
      }
    }

    // AnimatedContainer + AnimatedDefaultTextStyle smooth the bg/fg colour
    // hand-off when the user drags between column kinds in a Custom layout
    // — without it the card snaps from e.g. lehrer-colour to klasse-colour
    // the instant the pointer crosses a column boundary, which reads as a
    // glitch rather than the intended "this is what it will look like there".
    final card = Opacity(
      opacity: 0.75,
      child: Material(
        color: Colors.transparent,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Colors.white, width: 2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          alignment: Alignment.center,
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            style: TextStyle(color: fg),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  primaryText,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                if (secondarySpans.isNotEmpty)
                  Text.rich(
                    TextSpan(children: secondarySpans),
                    style: const TextStyle(fontSize: 12),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (isHighlighted) {
      return Transform.rotate(angle: 20 * pi / 180, child: card);
    }
    return card;
  }
}

/// One item in the drag-feedback row — the snapshot needed to render an
/// anchor-aware [_DragFeedback] body for a partner Stunde.
///
/// [colOffset] is 0 for the anchor and the signed column-index delta for
/// coupling partners, so [_PlaettchenDragFeedback] can position each card at
/// its class column relative to the grabbed card.
typedef _FeedbackItem = ({
  Lehrer? lehrer,
  Fach? fach,
  Klasse? klasse,
  String? raumName,
  bool raumIsInherited,
  int colOffset,
});

_FeedbackItem _itemFor(Stunde s, TimetableDataModel model, {int colOffset = 0}) {
  final klasse = model.klasseFor(s.klasseId).value;
  final effectiveRoomId = s.raumId ?? klasse?.klassenRaumId;
  final raumName = effectiveRoomId != null
      ? model.raumFor(effectiveRoomId).value?.name
      : null;
  final raumIsInherited = s.raumId == null && effectiveRoomId != null;
  return (
    lehrer: model.lehrerFor(s.teacherId).value,
    fach: s.fachId != null ? model.fachFor(s.fachId!).value : null,
    klasse: klasse,
    raumName: raumName,
    raumIsInherited: raumIsInherited,
    colOffset: colOffset,
  );
}

/// Drag feedback for a single Plättchen or a multi-teacher group.
///
/// [items] is the pre-computed list of (lehrer, fach, klasse, raum) snapshots
/// — one entry per partner — built synchronously in [_PlaettchenState.build]
/// from the current cell state. Passing a snapshot avoids all timing races
/// between the overlay creation and async notifier updates (especially on
/// Flutter Web / touch).
///
/// The card body's primary line, secondary line and background colour follow
/// the **target** column's anchor kind ([HoveredDropTarget.anchor]) so the
/// picked-up plättchen reads the same as it will once settled at the drop
/// site. When no drop target is hovered we fall back to [sourceAnchor] so
/// the freshly-grabbed card matches the cell underneath the user's pointer.
class _PlaettchenDragFeedback extends StatelessWidget {
  const _PlaettchenDragFeedback({
    required this.items,
    required this.ui,
    required this.sourceAnchor,
    required this.isHighlighted,
  });

  final List<_FeedbackItem> items;
  final _WallUiState ui;
  final ColumnAnchor sourceAnchor;
  final bool isHighlighted;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<HoveredDropTarget?>(
      valueListenable: ui.hoveredDropTarget,
      builder: (_, hovered, _) {
        final effAnchor = hovered?.anchor ?? sourceAnchor;
        return ValueListenableBuilder<double>(
          valueListenable: ui.wallScale,
          builder: (_, scale, _) {
            final isCoupled = items.any((item) => item.colOffset != 0);
            if (isCoupled) {
              // Each card lives at its own class column. Compute span.
              final minOffset = items.map((e) => e.colOffset).reduce(min);
              final maxOffset = items.map((e) => e.colOffset).reduce(max);
              final totalCols = maxOffset - minOffset + 1;
              final totalWidth = totalCols * _cellWidth - 8;
              // Translate so the pointer is centred on the anchor card
              // (colOffset==0).
              final anchorLeft = (-minOffset) * _cellWidth.toDouble();
              return Transform.translate(
                offset: Offset(
                  -(anchorLeft + (_cellWidth - 8) / 2) * scale,
                  -(_cellHeight - 8) * scale / 2,
                ),
                child: Transform.scale(
                  scale: scale,
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: totalWidth,
                    height: _cellHeight - 8,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: items
                          .map(
                            (item) => Positioned(
                              left: (item.colOffset - minOffset) *
                                  _cellWidth.toDouble(),
                              child: _DragFeedback(
                                anchor: effAnchor,
                                klasse: item.klasse,
                                lehrer: item.lehrer,
                                fach: item.fach,
                                raumName: item.raumName,
                                raumIsInherited: item.raumIsInherited,
                                isHighlighted: isHighlighted,
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                ),
              );
            }
            // Non-coupled: cards sit side-by-side within the single-column
            // width.
            final cardWidth = (_cellWidth - 8) / items.length;
            return Transform.translate(
              offset: Offset(
                -(_cellWidth - 8) * scale / 2,
                -(_cellHeight - 8) * scale / 2,
              ),
              child: Transform.scale(
                scale: scale,
                alignment: Alignment.topLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: items
                      .map(
                        (item) => _DragFeedback(
                          anchor: effAnchor,
                          klasse: item.klasse,
                          lehrer: item.lehrer,
                          fach: item.fach,
                          raumName: item.raumName,
                          raumIsInherited: item.raumIsInherited,
                          width: cardWidth,
                          isHighlighted: isHighlighted,
                        ),
                      )
                      .toList(),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// Small round translucent button shown on Plättchen hover (left × for delete,
/// right + for "add second teacher").
class _HoverIconButton extends StatelessWidget {
  const _HoverIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.9),
      shape: const CircleBorder(),
      elevation: 1,
      child: Tooltip(
        message: tooltip,
        waitDuration: const Duration(milliseconds: 400),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Icon(icon, size: 12, color: Colors.black87),
          ),
        ),
      ),
    );
  }
}

/// Slot-number badge. Single Plättchen render `[slot]` (e.g. "3"); collapsed
/// pairs render `[from, to]` (e.g. "3+4"). Replaces the previous
/// `_CollapsedBadge`.
class _SlotBadge extends StatelessWidget {
  const _SlotBadge({required this.slots});

  final List<int> slots;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        slots.join('+'),
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Planner-lock badge (top-left corner, styled like [_SlotBadge]): this cell
/// is "fixiert" — the automatic planner plans around it and never moves it.
/// Rendered only while the Planer sidebar is open or the toolbar's Fixieren
/// tool is active (`_WallUiState.lockIconsVisible`).
class _FixedBadge extends StatelessWidget {
  const _FixedBadge();

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Fixiert — der Planer verändert diese Stunde nicht',
      waitDuration: const Duration(milliseconds: 400),
      child: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(8),
        ),
        child: const Icon(Icons.lock, size: 10, color: Colors.white),
      ),
    );
  }
}

/// Unified context menu for `_PlaettchenCell` — drives right-click and
/// touch-tap paths for single, group and multi-slot cells.
///
/// All [partners] are locked while the menu is open so a remote update can't
/// race the user's pick. Pass `onDelete: null` to omit the delete entry
/// (right-click on solo cells doesn't show one); `onAddTeacher` /
/// `onUncouple` are similarly opt-in.
///
/// The change-Raum and Fach-pick branches act atomically over every partner.
const _planRuleWeekdays = [
  'Montag',
  'Dienstag',
  'Mittwoch',
  'Donnerstag',
  'Freitag',
  'Samstag',
  'Sonntag',
];

/// Template picker behind the context menu's "Planungsregel…" (plan.md
/// Item 3): ready-made German rule sentences resolved from the pointed-at
/// cell (teacher shortName / klasse name / 1-based day + slot — the same
/// names the LLM catalog carries, so translation resolves them). Returns the
/// sentence to prefill into the Planer chat, or null when dismissed.
Future<String?> _pickPlanRuleTemplate(
  BuildContext context, {
  required Stunde stunde,
  required Lehrer? lehrer,
  required String klasseName,
}) {
  final day = stunde.day;
  final tag = (day >= 1 && day <= _planRuleWeekdays.length)
      ? _planRuleWeekdays[day - 1]
      : 'Tag $day';
  final slot = stunde.slot;
  final options = <String>[
    if (lehrer != null) '${lehrer.shortName} nicht $tag in der $slot. Stunde',
    if (lehrer != null) '${lehrer.shortName} hat $tag frei',
    'Klasse $klasseName nicht $tag in der $slot. Stunde',
  ];
  return showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('Planungsregel vorschlagen'),
      children: [
        for (final o in options)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, o),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(o),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
          child: Text(
            'Der Satz wird in den Planer-Chat übernommen und kann dort vor '
            'dem Speichern angepasst werden.',
            style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                  color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                ),
          ),
        ),
      ],
    ),
  );
}

Future<void> _showPlaettchenContextMenu({
  required BuildContext context,
  required TimetableDataModel model,
  required _WallUiState ui,
  required ColumnAnchor columnAnchor,
  required Offset position,
  required List<Stunde> partners,
  required Lehrer? lehrer,
  String? deleteLabel,
  Future<void> Function()? onDelete,
  Future<void> Function()? onAddTeacher,
  String addTeacherLabel = 'Zweite Lehrkraft',
  Future<void> Function()? onUncouple,
  String uncoupleLabel = 'Entkoppeln',
  Future<void> Function()? onAddCoupledPartner,
  bool showHighlight = true,
  required List<Stunde> plaettchenStunden,
}) async {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
  if (overlay == null) return;
  final partnerIds = partners
      .map((p) => p.id)
      .whereType<String>()
      .toList(growable: false);
  if (partnerIds.isEmpty) return;
  final isHighlighted = partners.any((p) => p.highlighted);
  final isFixed = partners.any((p) => p.fixed);
  final faecher = lehrer == null
      ? const <Fach>[]
      : (lehrer.fachIds.map(model.fachById).whereType<Fach>().toList()
          ..sort((a, b) => a.shortName.compareTo(b.shortName)));
  // Search-filter integration: derive the current state for the two
  // filter checkbox entries. Teacher row uses the displayed lehrer
  // (the anchor for group menus); room row uses the effective room of the
  // first partner.
  final filterState = ui.filter.value;
  final teacherInFilter =
      lehrer != null && filterState.teacherIds.contains(lehrer.id);
  final effectiveRoomId = model.effectiveRoomId(partners.first);
  final roomInFilter = effectiveRoomId != null &&
      filterState.roomIds.contains(effectiveRoomId);
  // Custom-preset column visibility (#18): in the Eigene/Custom view the menu
  // offers a checkbox per anchor of this Plättchen (Klasse / Lehrer / Raum)
  // showing whether it currently exists as a column, toggling it in/out of the
  // curated `hybridLayout`. Hidden in the kind-presets, where columns are
  // auto-derived and can't be individually curated.
  final isCustom = ui.activePreset.value == WallPreset.custom;
  final klasseColumn = KlasseAnchor(partners.first.klasseId);
  final lehrerColumn = lehrer?.id == null ? null : LehrerAnchor(lehrer!.id!);
  final raumColumn =
      effectiveRoomId == null ? null : RaumAnchor(effectiveRoomId);
  final currentColumns = ui.layout.value;
  final klasseColumnVisible = currentColumns.contains(klasseColumn);
  final lehrerColumnVisible =
      lehrerColumn != null && currentColumns.contains(lehrerColumn);
  final raumColumnVisible =
      raumColumn != null && currentColumns.contains(raumColumn);
  // Concrete entity names for the dynamic Custom-view labels ("Raumplan 102
  // anzeigen" rather than "Raum als Spalte").
  final klasseColumnName =
      model.klasseFor(klasseColumn.id).value?.name ?? 'Klasse';
  final lehrerColumnName = lehrer?.shortName ?? 'Lehrkraft';
  final raumColumnName = effectiveRoomId == null
      ? 'Raum'
      : (model.raumFor(effectiveRoomId).value?.name ?? 'Raum');

  for (final id in partnerIds) {
    model.lock(id);
  }
  try {
    final result = await showMenu<Object>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        overlay.size.width - position.dx,
        overlay.size.height - position.dy,
      ),
      items: [
        if (onDelete != null && deleteLabel != null)
          PopupMenuItem<String>(
            value: 'delete',
            child: ListTile(
              leading: const Icon(Icons.delete_outline),
              title: Text(deleteLabel),
              dense: true,
            ),
          ),
        if (onAddTeacher != null)
          PopupMenuItem<String>(
            value: 'addTeacher',
            child: ListTile(
              leading: const Icon(Icons.person_add_outlined),
              title: Text(addTeacherLabel),
              dense: true,
            ),
          ),
        if (onUncouple != null)
          PopupMenuItem<String>(
            value: 'uncouple',
            child: ListTile(
              leading: const Icon(Icons.link_off),
              title: Text(uncoupleLabel),
              dense: true,
            ),
          ),
        if (onAddCoupledPartner != null)
          PopupMenuItem<String>(
            value: 'addCoupledPartner',
            child: ListTile(
              leading: const Icon(Icons.link),
              title: const Text('Gekoppelten Partner…'),
              dense: true,
            ),
          ),
        if (showHighlight)
          PopupMenuItem<String>(
            value: 'highlight',
            child: ListTile(
              leading: Icon(
                isHighlighted
                    ? Icons.check_box
                    : Icons.check_box_outline_blank,
              ),
              title: const Text('Hervorheben'),
              dense: true,
            ),
          ),
        // Planner lock — always offered (also without the toolbar tool /
        // sidebar): the flag applies at the next solver run either way.
        // Cell-atomic like delete; the model fans out coupling partners.
        PopupMenuItem<String>(
          value: 'fixed',
          child: ListTile(
            leading: Icon(
              isFixed ? Icons.check_box : Icons.check_box_outline_blank,
            ),
            title: const Text('Für Planer fixieren'),
            dense: true,
          ),
        ),
        if (lehrer != null)
          PopupMenuItem<String>(
            value: 'filterTeacher',
            child: ListTile(
              leading: Icon(
                teacherInFilter
                    ? Icons.check_box
                    : Icons.check_box_outline_blank,
              ),
              title: const Text('In Lehrer-Filter'),
              dense: true,
            ),
          ),
        if (effectiveRoomId != null)
          PopupMenuItem<String>(
            value: 'filterRoom',
            child: ListTile(
              leading: Icon(
                roomInFilter
                    ? Icons.check_box
                    : Icons.check_box_outline_blank,
              ),
              title: const Text('In Raum-Filter'),
              dense: true,
            ),
          ),
        // Rule-from-gesture (plan.md Item 3): prefill a Planer rule from the
        // pointed-at cell. Offered identically on every anchor kind (§⚑1).
        const PopupMenuItem<String>(
          value: 'planRule',
          child: ListTile(
            leading: Icon(Icons.auto_awesome),
            title: Text('Planungsregel…'),
            dense: true,
          ),
        ),
        if (isCustom) ...[
          const PopupMenuDivider(),
          PopupMenuItem<String>(
            value: 'colKlasse',
            child: ListTile(
              leading: Icon(klasseColumnVisible
                  ? Icons.check_box
                  : Icons.check_box_outline_blank),
              title: Text('Klasse $klasseColumnName anzeigen'),
              dense: true,
            ),
          ),
          if (lehrerColumn != null)
            PopupMenuItem<String>(
              value: 'colLehrer',
              child: ListTile(
                leading: Icon(lehrerColumnVisible
                    ? Icons.check_box
                    : Icons.check_box_outline_blank),
                title: Text('Lehrkraft $lehrerColumnName anzeigen'),
                dense: true,
              ),
            ),
          if (raumColumn != null)
            PopupMenuItem<String>(
              value: 'colRaum',
              child: ListTile(
                leading: Icon(raumColumnVisible
                    ? Icons.check_box
                    : Icons.check_box_outline_blank),
                title: Text('Raumplan $raumColumnName anzeigen'),
                dense: true,
              ),
            ),
        ],
        // P6-103: surface "change X" entries for every non-anchor kind
        // so the user can edit any stunde field from the context menu.
        // The current column's own kind is the *anchor* — moving to a
        // different anchor is what drag does, not what this menu is for.
        if (columnAnchor is! KlasseAnchor)
          const PopupMenuItem<String>(
            value: 'changeKlasse',
            child: ListTile(
              leading: Icon(Icons.school_outlined),
              title: Text('Klasse ändern'),
              dense: true,
            ),
          ),
        if (columnAnchor is! LehrerAnchor)
          const PopupMenuItem<String>(
            value: 'changeLehrer',
            child: ListTile(
              leading: Icon(Icons.person_outline),
              title: Text('Lehrkraft ändern'),
              dense: true,
            ),
          ),
        const PopupMenuItem<String>(
          value: 'changeRaum',
          child: ListTile(
            leading: Icon(Icons.meeting_room_outlined),
            title: Text('Raum ändern'),
            dense: true,
          ),
        ),
        if (plaettchenStunden.isNotEmpty)
          const PopupMenuItem<String>(
            value: 'attribute',
            child: ListTile(
              leading: Icon(Icons.label_outline),
              title: Text('Attribute…'),
              dense: true,
            ),
          ),
        if (kDebugMode)
          const PopupMenuItem<String>(
            value: 'debugRaw',
            child: ListTile(
              leading: Icon(Icons.bug_report_outlined),
              title: Text('Debug-Daten kopieren'),
              dense: true,
            ),
          ),
        const PopupMenuDivider(),
        for (final f in faecher)
          PopupMenuItem<_FachPick>(
            value: _FachPick(f.id),
            child: Text('${f.shortName} — ${f.name}'),
          ),
        if (faecher.isNotEmpty) const PopupMenuDivider(),
        const PopupMenuItem<_FachPick>(
          value: _FachPick(null),
          child: Text('kein Fach'),
        ),
      ],
    );
    if (result == null || !context.mounted) return;
    if (result is String) {
      switch (result) {
        case 'delete':
          if (onDelete != null) await onDelete();
        case 'addTeacher':
          if (onAddTeacher != null) await onAddTeacher();
        case 'uncouple':
          if (onUncouple != null) await onUncouple();
        case 'addCoupledPartner':
          if (onAddCoupledPartner != null) await onAddCoupledPartner();
        case 'highlight':
          await model.setStundenHighlighted(partners, !isHighlighted);
        case 'fixed':
          await model.setStundenFixed(partners, !isFixed);
        case 'filterTeacher':
          if (lehrer?.id == null) return;
          ui.filter.value = ui.filter.value
              .withTeacher(lehrer!.id!, include: !teacherInFilter);
        case 'filterRoom':
          if (effectiveRoomId == null) return;
          ui.filter.value = ui.filter.value
              .withRoom(effectiveRoomId, include: !roomInFilter);
        case 'planRule':
          if (!context.mounted) return;
          final sentence = await _pickPlanRuleTemplate(
            context,
            stunde: plaettchenStunden.first,
            lehrer: lehrer,
            klasseName: klasseColumnName,
          );
          if (sentence == null) return;
          // Hand-off to the Planer sidebar: prefill the chat (Regel intent),
          // then open the sidebar via the existing portal. The rule still
          // goes through translate + confirm — this is text only.
          di<AppEvents>().plannerRulePrefill.value = sentence;
          di<AppEvents>().openPlanGenerator.value?.call();
        case 'colKlasse':
          _toggleCustomColumn(ui, model, klasseColumn);
        case 'colLehrer':
          if (lehrerColumn != null) {
            _toggleCustomColumn(ui, model, lehrerColumn);
          }
        case 'colRaum':
          if (raumColumn != null) {
            _toggleCustomColumn(ui, model, raumColumn);
          }
        case 'changeRaum':
          if (!context.mounted) return;
          // Per-Plättchen scope: a room change affects only the clicked
          // Plättchen's stunden, never the other teacher sharing the slot
          // (they may split the class into groups in different rooms).
          final anchor = plaettchenStunden.first;
          final raumTargetIds = plaettchenStunden
              .map((s) => s.id)
              .whereType<String>()
              .toList(growable: false);
          final raumId = await _pickKlassenRaum(
            context,
            currentRaumId: anchor.raumId,
            // Show "bereits N Stunden in diesem Slot" tints — same affordance
            // as the teacher picker. The whole cell is excluded so a same-cell
            // teacher (same klasse → shared inherited room, not a conflict)
            // doesn't flag itself.
            model: model,
            day: anchor.day,
            slot: anchor.slot,
            skipStundeIds: {...partnerIds},
          );
          if (raumId == null || !context.mounted) return;
          for (final id in raumTargetIds) {
            final current = model.stundeById(id);
            if (current == null) continue;
            await model.changeRaum(current, raumId.isEmpty ? null : raumId);
          }
        case 'changeKlasse':
          if (!context.mounted) return;
          final klasseId = await _pickKlasseDialog(context, model);
          if (klasseId == null || !context.mounted) return;
          // Per uniform rule: re-anchor every partner's klasseId. Day +
          // slot + teacherId unchanged. Multi-partner sessions move as
          // one — the per-stunde write fans out via the model.
          for (final id in partnerIds) {
            final current = model.stundeById(id);
            if (current == null) continue;
            await model.move(
              current,
              toKlasseId: klasseId,
              toDay: current.day,
              toSlot: current.slot,
            );
          }
        case 'changeLehrer':
          if (!context.mounted) return;
          // Per-Plättchen scope (like Fach / Raum): reassign only the clicked
          // Plättchen's teacher, never the other teacher sharing the slot.
          // Uses the rich teacher picker so the planner sees per-slot
          // availability tints + each teacher's weekly-hour Δ, and picks the
          // new Fach in the same flow (the new teacher may not carry the old
          // one). The unique-teacher-per-klasse-cell invariant is enforced by
          // the sanity checker; conflicts surface as the usual red border.
          final anchor = plaettchenStunden.first;
          final pick = await showTeacherPicker(
            context: context,
            model: model,
            day: anchor.day,
            slot: anchor.slot,
          );
          if (pick == null || !context.mounted) return;
          await model.recordUndoable('Lehrkraft ändern', () async {
            for (final s in plaettchenStunden) {
              final id = s.id;
              if (id == null) continue;
              final current = model.stundeById(id);
              if (current == null) continue;
              final reTeached = await model.changeTeacher(current, pick.lehrerId);
              if (reTeached.fachId != pick.fachId) {
                await model.changeFach(reTeached, pick.fachId);
              }
            }
          });
        case 'debugRaw':
          final dump = _buildPlaettchenDebugDump(
            model: model,
            partners: partners,
            columnAnchor: columnAnchor,
          );
          await Clipboard.setData(ClipboardData(text: dump));
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Debug-Daten in Zwischenablage kopiert'),
              duration: Duration(seconds: 2),
            ),
          );
        case 'attribute':
          if (!context.mounted) return;
          if (plaettchenStunden.isEmpty) return;
          // Read live state of each target before opening — drag/drop racing
          // with the menu could have moved or deleted them.
          final liveTargets = <Stunde>[];
          for (final t in plaettchenStunden) {
            final id = t.id;
            if (id == null) continue;
            final current = model.stundeById(id);
            if (current != null) liveTargets.add(current);
          }
          if (liveTargets.isEmpty) return;
          final initialIds = liveTargets.first.attributeIds;
          final picked = await showAttributePicker(
            context: context,
            model: model,
            initialIds: initialIds,
          );
          if (picked == null || !context.mounted) return;
          await model.setStundenAttributes(liveTargets, picked);
      }
    } else if (result is _FachPick) {
      // Per-Plättchen scope: a Fach change affects only the clicked
      // Plättchen's stunden, never the other teacher sharing the slot.
      for (final s in plaettchenStunden) {
        final id = s.id;
        if (id == null) continue;
        final current = model.stundeById(id);
        if (current == null) continue;
        if (current.fachId == result.fachId) continue;
        await model.changeFach(current, result.fachId);
      }
    }
  } finally {
    for (final id in partnerIds) {
      model.unlock(id);
    }
  }
}

/// Toggle [anchor] in/out of the Custom-preset column layout and persist.
/// Used by the Plättchen menu's "… als Spalte" entries (#18). Removing an
/// anchor while it's the only column is allowed — `_EmptyWall.noAnchorsInLayout`
/// renders the "+ Spalte" placeholder.
void _toggleCustomColumn(
  _WallUiState ui,
  TimetableDataModel model,
  ColumnAnchor anchor,
) {
  final current = ui.layout.value;
  final next = current.contains(anchor)
      ? ([...current]..removeWhere((a) => a == anchor))
      : ([...current, anchor]);
  ui.layout.value = List<ColumnAnchor>.unmodifiable(next);
  model.persistHybridLayout(ui.layout.value);
}

/// Debug-only dump for the right-click "Debug-Daten kopieren" entry. Captures
/// the clicked Plättchen's partners *and* every stunde sharing their
/// `(day, slot)` across the whole wall — the universe the conflict-detection
/// and partner-flash algorithms operate on. Paste back into a bug report to
/// reproduce a misfiring flash offline.
String _buildPlaettchenDebugDump({
  required TimetableDataModel model,
  required List<Stunde> partners,
  required ColumnAnchor columnAnchor,
}) {
  final buf = StringBuffer();
  String describeStunde(Stunde s) {
    final lehrer = model.lehrerById(s.teacherId);
    final klasse = model.klasseFor(s.klasseId).value;
    final fach = s.fachId == null ? null : model.fachById(s.fachId!);
    final explicitRaum =
        s.raumId == null ? null : model.raumById(s.raumId!);
    final inheritedRaumId = klasse?.klassenRaumId;
    final inheritedRaum =
        inheritedRaumId == null ? null : model.raumById(inheritedRaumId);
    final effectiveRaumId = s.raumId ?? inheritedRaumId;
    final teacherConflictListenable = s.id == null
        ? null
        : model.stundeHasTeacherConflict(s.id!);
    final roomConflictListenable = s.id == null
        ? null
        : model.stundeHasRoomConflict(s.id!);
    return '  id=${s.id} rev=${s.rev}\n'
        '    klasse=${klasse?.name ?? "?"} (${s.klasseId})\n'
        '    day=${s.day} slot=${s.slot}\n'
        '    teacher=${lehrer?.shortName ?? "?"} (${s.teacherId})\n'
        '    fach=${fach?.shortName ?? "—"} (${s.fachId})\n'
        '    raum.explicit=${explicitRaum?.name ?? "—"} (${s.raumId})\n'
        '    raum.inherited=${inheritedRaum?.name ?? "—"} ($inheritedRaumId)\n'
        '    raum.effectiveId=$effectiveRaumId\n'
        '    couplingGroupId=${s.couplingGroupId}\n'
        '    attributeIds=${s.attributeIds}\n'
        '    flags.teacherConflict=${teacherConflictListenable?.value}\n'
        '    flags.roomConflict=${roomConflictListenable?.value}\n';
  }

  buf.writeln('=== Plättchen debug dump ===');
  buf.writeln('columnAnchor=$columnAnchor');
  buf.writeln('partners (${partners.length}):');
  for (final p in partners) {
    buf.write(describeStunde(p));
  }

  // Collect every distinct (day, slot) the partners touch — almost always one,
  // but collapsed pairs span two.
  final slots = <(int, int)>{
    for (final p in partners) (p.day, p.slot),
  };
  for (final (day, slot) in slots) {
    buf.writeln('--- same-slot wall view (day=$day, slot=$slot) ---');
    final partnerIds = {
      for (final p in partners)
        if (p.id != null) p.id!,
    };
    final found = <Stunde>[];
    for (final k in model.allKlassen) {
      final kId = k.id;
      if (kId == null) continue;
      found.addAll(model.cellAt(CellKey(kId, day, slot)).value.stunden);
    }
    found.sort((a, b) {
      final c = a.klasseId.compareTo(b.klasseId);
      return c != 0 ? c : a.teacherId.compareTo(b.teacherId);
    });
    buf.writeln('count=${found.length}');
    for (final s in found) {
      final tag = partnerIds.contains(s.id) ? '[CLICKED] ' : '';
      buf.writeln('$tag${describeStunde(s).trimRight()}');
    }
  }

  return buf.toString();
}

