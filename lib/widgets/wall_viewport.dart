import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:logging/logging.dart';

import '../utils/wall_background.dart';

final _log = Logger('WallViewport');

/// Custom pan/zoom container for the timetable wall.
///
/// - Pan: middle-mouse drag, with `FrictionSimulation`-driven inertia on release.
/// - Zoom: mouse wheel, anchored at the cursor.
/// - The [header] strip is pinned vertically and only translates horizontally
///   (Excel-style frozen first row); the [body] translates on both axes.
/// - Both share the same horizontal scroll position and zoom scale, so columns
///   stay aligned. Offsets are clamped so content can never leave the viewport.
///
/// `InteractiveViewer` is deliberately not used: its built-in pan consumes
/// left-click events that the wall needs for Plättchen drag/drop (Phase 8+).
/// Exposes programmatic zoom on a [WallViewport]. Attach to a viewport via the
/// `controller` parameter; call [zoomIn] / [zoomOut] from keyboard handlers or
/// other UI to step the zoom around the viewport center.
class WallViewportController {
  _WallViewportState? _state;

  void _attach(_WallViewportState s) => _state = s;
  void _detach(_WallViewportState s) {
    if (identical(_state, s)) _state = null;
  }

  static const double _stepFactor = 1.2;

  void zoomIn() => _state?._zoomByFactor(_stepFactor);
  void zoomOut() => _state?._zoomByFactor(1 / _stepFactor);

  /// Step the pan offset by [delta] screen pixels (clamped to content bounds).
  /// Used by keyboard arrow-key panning for touch-only / no-mouse setups.
  void panBy(Offset delta) => _state?._panByDelta(delta);
}

class WallViewport extends StatefulWidget {
  const WallViewport({
    required this.header,
    required this.body,
    required this.headerHeight,
    required this.contentWidth,
    required this.bodyHeight,
    this.leading,
    this.leadingWidth = 0,
    this.corner,
    this.frozenPaneDecoration,
    this.fitMinScaleToViewport = true,
    this.minScale = 0.05,
    this.maxScale = 3.0,
    this.onScaleChanged,
    this.controller,
    super.key,
  });

  final Widget header;
  final Widget body;

  /// Unscaled height of [header].
  final double headerHeight;

  /// Unscaled width shared by [header] and [body] (use the wider of the two).
  final double contentWidth;

  /// Unscaled height of [body] (excluding the header strip).
  final double bodyHeight;

  /// Optional widget to pin horizontally on the left side of the body.
  /// Only scrolls vertically. Overlays the leftmost [leadingWidth] of the body.
  final Widget? leading;

  /// Unscaled width of the [leading] column overlay.
  final double leadingWidth;

  /// Optional widget for the fixed top-left corner where the pinned [header]
  /// and [leading] column meet. Rendered at [headerHeight] × [leadingWidth] and
  /// scaled with the body. When null the corner is a plain background spacer.
  final Widget? corner;

  /// Background painted behind the pinned [leading] column and [corner]. When
  /// null the wall's steel-blue [wallBackgroundGradient] is used (so the row
  /// labels merge into the wall canvas). Non-wall hosts (e.g. the Pre-Plan
  /// matrix) pass a solid surface decoration instead.
  final Decoration? frozenPaneDecoration;

  /// When true (wall default) the effective minimum zoom fits the whole
  /// header + body into the viewport height — zooming out past "everything
  /// visible" is pointless on a wall that is always taller than the viewport.
  /// Hosts with small content (where fit-to-viewport would force the view to
  /// max zoom) set this false to keep [minScale] as a plain floor.
  final bool fitMinScaleToViewport;

  final double minScale;
  final double maxScale;

  /// Called whenever the zoom scale changes, with the new scale value.
  final void Function(double scale)? onScaleChanged;

  /// Optional controller for programmatic zoom (e.g. keyboard shortcuts).
  final WallViewportController? controller;

  @override
  State<WallViewport> createState() => _WallViewportState();
}

class _WallViewportState extends State<WallViewport>
    with TickerProviderStateMixin {
  static const double _zoomSensitivity = 0.0015;

  // Lower = more friction; closer to 1.0 = more glide. 0.135 matches Flutter's
  // default scroll feel.
  static const double _flingDrag = 0.135;
  static const double _minFlingVelocity = 50.0; // px/s

  double _scale = 1.0;
  Offset _offset = Offset.zero;
  bool _panning = false;
  Size _viewport = Size.zero;

  VelocityTracker? _tracker;
  Ticker? _flingTicker;
  FrictionSimulation? _flingX;
  FrictionSimulation? _flingY;

  // Two-finger touch pan/zoom state
  final Map<int, Offset> _touchPointers = {};
  Offset? _lastTouchMidpoint;
  double? _lastTouchDistance;
  VelocityTracker? _touchTracker;

  /// Pinch distance when the two fingers first touched down. Used with
  /// [_zoomEngaged] to give pan a dead-zone before zoom takes over (#10):
  /// without it, finger-tracking noise jitters the scale on every frame, so a
  /// two-finger *pan* flickers as it fights the zoom. Pan stays smooth until
  /// the pinch distance deviates past [_zoomEngageThreshold]; only then does
  /// zoom engage and track the fingers for the rest of the gesture.
  double? _twoFingerStartDistance;
  bool _zoomEngaged = false;

  /// Fractional change in pinch distance (relative to [_twoFingerStartDistance])
  /// required before a two-finger gesture switches from pan-only to zoom.
  static const double _zoomEngageThreshold = 0.08;

  @override
  void initState() {
    super.initState();
    widget.controller?._attach(this);
  }

  @override
  void didUpdateWidget(WallViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.contentWidth != widget.contentWidth ||
        oldWidget.bodyHeight != widget.bodyHeight ||
        oldWidget.headerHeight != widget.headerHeight) {
      _offset = _clampOffset(_offset, _scale);
    }
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller?._detach(this);
      widget.controller?._attach(this);
    }
  }

  @override
  void dispose() {
    widget.controller?._detach(this);
    _flingTicker?.dispose();
    super.dispose();
  }

  /// Step zoom around the viewport center. Used by keyboard shortcuts via
  /// [WallViewportController]. No-op until the first layout pass populates
  /// [_viewport].
  void _zoomByFactor(double factor) {
    if (_viewport == Size.zero) return;
    _stopFling();
    final center = Offset(_viewport.width / 2, _viewport.height / 2);
    _applyZoom(center, factor - 1);
  }

  /// Step the pan offset by [delta] screen pixels, clamped to content bounds.
  /// Backs [WallViewportController.panBy] (keyboard arrow-key panning).
  void _panByDelta(Offset delta) {
    if (_viewport == Size.zero) return;
    _stopFling();
    final next = _clampOffset(_offset + delta, _scale);
    if (next == _offset) return;
    setState(() => _offset = next);
  }

  /// Effective minimum zoom. The widget's `minScale` is a safety floor;
  /// the wall body height drives the practical lower bound — at min zoom
  /// the entire header + body fits vertically (no point zooming out beyond
  /// "everything visible"). Recomputed on every clamp because `_viewport`
  /// can change with window size.
  double _effectiveMinScale() {
    if (!widget.fitMinScaleToViewport) return widget.minScale;
    if (_viewport == Size.zero) return widget.minScale;
    final total = widget.headerHeight + widget.bodyHeight;
    if (total <= 0) return widget.minScale;
    final fitScale = _viewport.height / total;
    // Never let the fit-to-viewport floor exceed maxScale: for content shorter
    // than the viewport that product is > maxScale, and clamp(lower > upper)
    // throws. Capping keeps a valid clamp range (and pins such content at max).
    return math.min(widget.maxScale, math.max(widget.minScale, fitScale));
  }

  // ---------------------------------------------------------------- clamping

  double _clampAxis(double offset, double content, double viewport) {
    if (content <= viewport) return 0; // pin to start when content fits
    return offset.clamp(viewport - content, 0.0);
  }

  Offset _clampOffset(Offset o, double scale) {
    if (_viewport == Size.zero) return o;
    final scaledW = widget.contentWidth * scale;
    final scaledBodyH = widget.bodyHeight * scale;
    final headerScreenH = widget.headerHeight * scale;
    final bodyRegionH = math.max(0.0, _viewport.height - headerScreenH);
    return Offset(
      _clampAxis(o.dx, scaledW, _viewport.width),
      _clampAxis(o.dy, scaledBodyH, bodyRegionH),
    );
  }

  // ---------------------------------------------------------------- fling

  void _stopFling() {
    _flingTicker?.dispose();
    _flingTicker = null;
    _flingX = null;
    _flingY = null;
  }

  void _maybeStartFling() {
    final tracker = _tracker;
    _tracker = null;
    if (tracker == null) return;
    final v = tracker.getVelocity().pixelsPerSecond;
    if (v.distance < _minFlingVelocity) return;
    _flingX = FrictionSimulation(_flingDrag, _offset.dx, v.dx);
    _flingY = FrictionSimulation(_flingDrag, _offset.dy, v.dy);
    _flingTicker = createTicker(_onFlingTick)..start();
  }

  void _onFlingTick(Duration elapsed) {
    final fx = _flingX, fy = _flingY;
    if (fx == null || fy == null) return;
    final t = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final raw = Offset(fx.x(t), fy.x(t));
    final clamped = _clampOffset(raw, _scale);
    setState(() => _offset = clamped);
    final atXBound = clamped.dx != raw.dx;
    final atYBound = clamped.dy != raw.dy;
    if ((fx.isDone(t) || atXBound) && (fy.isDone(t) || atYBound)) {
      _stopFling();
    }
  }

  // ---------------------------------------------------------------- input

  bool _isTouchPointer(PointerEvent e) =>
      e.kind == PointerDeviceKind.touch ||
      e.kind == PointerDeviceKind.stylus ||
      e.kind == PointerDeviceKind.invertedStylus;

  void _onPointerDown(PointerDownEvent e) {
    _stopFling();
    if (e.buttons & kMiddleMouseButton != 0) {
      _tracker = VelocityTracker.withKind(e.kind)
        ..addPosition(e.timeStamp, e.position);
      setState(() => _panning = true);
      return;
    }
    if (_isTouchPointer(e)) {
      _touchPointers[e.pointer] = e.localPosition;
      if (_touchPointers.length == 2) {
        final ps = _touchPointers.values.toList();
        _lastTouchMidpoint = (ps[0] + ps[1]) / 2;
        _lastTouchDistance = (ps[0] - ps[1]).distance;
        _twoFingerStartDistance = _lastTouchDistance;
        _zoomEngaged = false;
        _touchTracker = VelocityTracker.withKind(PointerDeviceKind.touch)
          ..addPosition(e.timeStamp, _lastTouchMidpoint!);
      }
    }
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (_panning) {
      _tracker?.addPosition(e.timeStamp, e.position);
      setState(() => _offset = _clampOffset(_offset + e.delta, _scale));
      return;
    }
    if (_isTouchPointer(e) && _touchPointers.containsKey(e.pointer)) {
      _touchPointers[e.pointer] = e.localPosition;
      if (_touchPointers.length == 2) {
        _applyTwoFingerGesture(e.timeStamp);
      }
    }
  }

  void _applyTwoFingerGesture(Duration timeStamp) {
    final ps = _touchPointers.values.toList();
    final currMid = (ps[0] + ps[1]) / 2;
    final currDist = (ps[0] - ps[1]).distance;

    final prevMid = _lastTouchMidpoint;
    final prevDist = _lastTouchDistance;
    _lastTouchMidpoint = currMid;
    _lastTouchDistance = currDist;
    _touchTracker?.addPosition(timeStamp, currMid);

    if (prevMid == null || prevDist == null || prevDist < 1) return;

    // Zoom dead-zone: stay pan-only until the pinch distance has changed by
    // more than [_zoomEngageThreshold] relative to the gesture's start. This
    // stops finger-tracking noise from jittering the scale during an intended
    // two-finger pan (#10). Once engaged, zoom tracks the fingers normally.
    if (!_zoomEngaged && _twoFingerStartDistance != null) {
      final totalDev = (currDist / _twoFingerStartDistance!) - 1.0;
      if (totalDev.abs() >= _zoomEngageThreshold) _zoomEngaged = true;
    }

    final ratio = currDist / prevDist;
    final newScale = _zoomEngaged
        ? (_scale * ratio).clamp(_effectiveMinScale(), widget.maxScale)
        : _scale;
    // When zoom hasn't engaged, newScale == _scale so effectiveRatio == 1 and
    // the offset math below reduces to a pure midpoint pan.
    final effectiveRatio = newScale / _scale;

    final headerScreenH = widget.headerHeight * _scale;
    final newHeaderScreenH = widget.headerHeight * newScale;

    // Pan + zoom combined: the world point under prevMid should appear at currMid.
    final newOffsetX = currMid.dx - (prevMid.dx - _offset.dx) * effectiveRatio;
    double newOffsetY;
    if (prevMid.dy < headerScreenH) {
      newOffsetY = _offset.dy - (newHeaderScreenH - headerScreenH);
    } else {
      final bodyY = prevMid.dy - headerScreenH;
      final worldY = (bodyY - _offset.dy) / _scale;
      newOffsetY = currMid.dy - newHeaderScreenH - worldY * newScale;
    }

    setState(() {
      _scale = newScale;
      _offset = _clampOffset(Offset(newOffsetX, newOffsetY), newScale);
    });
    widget.onScaleChanged?.call(newScale);
  }

  void _onPointerUp(PointerUpEvent e) {
    if (_panning) {
      setState(() => _panning = false);
      _maybeStartFling();
      return;
    }
    if (_isTouchPointer(e)) {
      final wasTwo = _touchPointers.length == 2;
      _touchPointers.remove(e.pointer);
      if (_touchPointers.length < 2) {
        if (wasTwo) _maybeStartTouchFling();
        _lastTouchMidpoint = null;
        _lastTouchDistance = null;
        _twoFingerStartDistance = null;
        _zoomEngaged = false;
      }
    }
  }

  void _onPointerCancel(PointerCancelEvent e) {
    if (_panning) {
      _tracker = null;
      setState(() => _panning = false);
      return;
    }
    if (_isTouchPointer(e)) {
      _touchPointers.remove(e.pointer);
      if (_touchPointers.length < 2) {
        _touchTracker = null;
        _lastTouchMidpoint = null;
        _lastTouchDistance = null;
        _twoFingerStartDistance = null;
        _zoomEngaged = false;
      }
    }
  }

  void _maybeStartTouchFling() {
    final tracker = _touchTracker;
    _touchTracker = null;
    if (tracker == null) return;
    final v = tracker.getVelocity().pixelsPerSecond;
    if (v.distance < _minFlingVelocity) return;
    _flingX = FrictionSimulation(_flingDrag, _offset.dx, v.dx);
    _flingY = FrictionSimulation(_flingDrag, _offset.dy, v.dy);
    _flingTicker = createTicker(_onFlingTick)..start();
  }

  void _onPointerSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(e, (_) {
      _stopFling();
      _applyZoom(e.localPosition, -e.scrollDelta.dy * _zoomSensitivity);
    });
  }

  void _applyZoom(Offset cursor, double delta) {
    final sw = Stopwatch()..start();
    final newScale = (_scale * (1 + delta)).clamp(
      _effectiveMinScale(),
      widget.maxScale,
    );
    if (newScale == _scale) return;
    final ratio = newScale / _scale;
    final headerScreenH = widget.headerHeight * _scale;
    final newHeaderScreenH = widget.headerHeight * newScale;

    // X: anchor world point under cursor (header and body share dx).
    final newOffsetX = cursor.dx - (cursor.dx - _offset.dx) * ratio;

    // Y: depends on which strip the cursor is over.
    double newOffsetY;
    if (cursor.dy < headerScreenH) {
      // Cursor over header — keep body's screen position stable as the
      // header height changes underneath it.
      newOffsetY = _offset.dy - (newHeaderScreenH - headerScreenH);
    } else {
      // Cursor over body — anchor world point in body coords.
      final focalBodyY = cursor.dy - headerScreenH;
      final worldY = (focalBodyY - _offset.dy) / _scale;
      newOffsetY = cursor.dy - newHeaderScreenH - worldY * newScale;
    }

    final fromScale = _scale;
    setState(() {
      _scale = newScale;
      _offset = _clampOffset(Offset(newOffsetX, newOffsetY), newScale);
    });
    widget.onScaleChanged?.call(newScale);
    final syncMs = sw.elapsedMilliseconds;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _log.info(
        'zoom ${fromScale.toStringAsFixed(3)} → ${newScale.toStringAsFixed(3)} '
        'sync=${syncMs}ms frame=${sw.elapsedMilliseconds}ms',
      );
    });
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (ctx, constraints) {
        final newSize = Size(constraints.maxWidth, constraints.maxHeight);
        if (newSize != _viewport) {
          _viewport = newSize;
          // Re-clamp after layout (cannot setState during build). Both scale
          // and offset depend on viewport size — the effective minScale is
          // derived from `_viewport.height`, so a smaller window can push
          // the current scale below the new lower bound.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            final oldScale = _scale;
            final newScale =
                oldScale.clamp(_effectiveMinScale(), widget.maxScale);
            final clamped = _clampOffset(_offset, newScale);
            if (newScale != oldScale || clamped != _offset) {
              setState(() {
                _scale = newScale;
                _offset = clamped;
              });
              if (newScale != oldScale) widget.onScaleChanged?.call(newScale);
            }
          });
        }
        final headerScreenH = widget.headerHeight * _scale;
        return ClipRect(
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: _onPointerUp,
            onPointerCancel: _onPointerCancel,
            onPointerSignal: _onPointerSignal,
            child: MouseRegion(
              cursor: _panning
                  ? SystemMouseCursors.grabbing
                  : MouseCursor.defer,
              child: Stack(
                children: [
                  // Body — full pan + zoom, sits below the header strip.
                  Positioned(
                    left: 0,
                    right: 0,
                    top: headerScreenH,
                    bottom: 0,
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topLeft,
                        minWidth: 0,
                        minHeight: 0,
                        maxWidth: double.infinity,
                        maxHeight: double.infinity,
                        child: Transform(
                          transform: Matrix4.identity()
                            ..translateByDouble(_offset.dx, _offset.dy, 0, 1)
                            ..scaleByDouble(_scale, _scale, 1, 1),
                          child: SizedBox(
                            width: widget.contentWidth,
                            height: widget.bodyHeight,
                            child: widget.body,
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Header — pinned vertically, follows horizontal scroll + zoom.
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: headerScreenH,
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topLeft,
                        minWidth: 0,
                        minHeight: 0,
                        maxWidth: double.infinity,
                        maxHeight: double.infinity,
                        child: Transform(
                          transform: Matrix4.identity()
                            ..translateByDouble(_offset.dx, 0, 0, 1)
                            ..scaleByDouble(_scale, _scale, 1, 1),
                          child: SizedBox(
                            width: widget.contentWidth,
                            height: widget.headerHeight,
                            child: widget.header,
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Leading column — pinned horizontally, follows vertical scroll only.
                  if (widget.leading != null && widget.leadingWidth > 0) ...[
                    Positioned(
                      left: 0,
                      width: widget.leadingWidth * _scale,
                      top: headerScreenH,
                      bottom: 0,
                      // The decoration WRAPS the OverflowBox so the opaque
                      // background fills the full pinned strip (the Positioned's
                      // tight size). Nesting it *inside* the OverflowBox would
                      // size it to the unscaled content, leaving the scrolling
                      // body visible past it when zoomed in (scale > 1).
                      child: ClipRect(
                        child: DecoratedBox(
                          decoration: widget.frozenPaneDecoration ??
                              BoxDecoration(
                                gradient: wallBackgroundGradient(context),
                              ),
                          child: OverflowBox(
                            alignment: Alignment.topLeft,
                            minWidth: 0,
                            minHeight: 0,
                            maxWidth: double.infinity,
                            maxHeight: double.infinity,
                            child: Transform(
                              transform: Matrix4.identity()
                                ..translateByDouble(0, _offset.dy, 0, 1)
                                ..scaleByDouble(_scale, _scale, 1, 1),
                              child: SizedBox(
                                width: widget.leadingWidth,
                                height: widget.bodyHeight,
                                child: widget.leading,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Corner spacer — covers the top-left cell where the pinned
                    // header and leading column meet. Scales with the body so an
                    // optional [corner] label tracks the zoom like everything else.
                    Positioned(
                      left: 0,
                      width: widget.leadingWidth * _scale,
                      top: 0,
                      height: headerScreenH,
                      child: ClipRect(
                        child: DecoratedBox(
                          decoration: widget.frozenPaneDecoration ??
                              BoxDecoration(
                                gradient: wallBackgroundGradient(context),
                              ),
                          child: widget.corner == null
                              ? null
                              : OverflowBox(
                                  alignment: Alignment.topLeft,
                                  minWidth: 0,
                                  minHeight: 0,
                                  maxWidth: double.infinity,
                                  maxHeight: double.infinity,
                                  child: Transform(
                                    transform: Matrix4.identity()
                                      ..scaleByDouble(_scale, _scale, 1, 1),
                                    child: SizedBox(
                                      width: widget.leadingWidth,
                                      height: widget.headerHeight,
                                      child: widget.corner,
                                    ),
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
