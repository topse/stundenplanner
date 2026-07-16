import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// A [Draggable] subclass with a much smaller drag-recognition slop than
/// Flutter's default (~18 logical px / ~5 mm on touch).
///
/// Why: with the default slop the user has to move a noticeable distance
/// before the drag is recognised and the floating drag-feedback marker
/// appears. On touch this reads as "I grabbed the Plättchen but the drag
/// marker only shows up once I move around" — there's a dead zone between
/// touch-down and slop-exceeded where nothing visible happens. Lowering
/// the slop to a few pixels makes the marker appear almost as soon as the
/// user starts moving, which is what they expect from a "grab and move"
/// gesture.
///
/// The slop is still > 0 so that small finger jitter on touch-down doesn't
/// hijack a tap (short tap → context menu must still work).
class ResponsiveDraggable<T extends Object> extends Draggable<T> {
  const ResponsiveDraggable({
    super.key,
    required super.child,
    required super.feedback,
    super.data,
    super.axis,
    super.childWhenDragging,
    super.feedbackOffset,
    super.dragAnchorStrategy,
    super.maxSimultaneousDrags,
    super.onDragStarted,
    super.onDragUpdate,
    super.onDraggableCanceled,
    super.onDragEnd,
    super.onDragCompleted,
    super.ignoringFeedbackSemantics,
    super.ignoringFeedbackPointer,
    super.rootOverlay,
    super.hitTestBehavior,
    super.allowedButtonsFilter,
  });

  /// Hit-slop used by the custom recognizer (logical pixels). Default Flutter
  /// uses kTouchSlop = 18, which feels sluggish for our drag-heavy UI.
  static const double slop = 4.0;

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) {
    return _ResponsiveMultiDragRecognizer()..onStart = onStart;
  }
}

class _ResponsiveMultiDragRecognizer extends MultiDragGestureRecognizer {
  _ResponsiveMultiDragRecognizer() : super(debugOwner: null);

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) {
    return _ResponsivePointerState(
      event.position,
      event.kind,
      gestureSettings,
    );
  }

  @override
  String get debugDescription => 'responsive multi-drag';
}

class _ResponsivePointerState extends MultiDragPointerState {
  _ResponsivePointerState(
    super.initialPosition,
    super.kind,
    super.gestureSettings,
  );

  @override
  void checkForResolutionAfterMove() {
    final delta = pendingDelta;
    if (delta == null) return;
    if (delta.distanceSquared >
        ResponsiveDraggable.slop * ResponsiveDraggable.slop) {
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) {
    // Pass the original touch-down position; Flutter's
    // `MultiDragPointerState._startDrag` immediately replays `pendingDelta`
    // via `Drag.update(delta: pendingDelta)`, which advances the avatar to
    // the slop-exceeded position on the same frame. No need to compensate
    // here.
    starter(initialPosition);
  }
}
