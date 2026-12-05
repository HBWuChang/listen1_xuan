import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:smooth_sheets/smooth_sheets.dart';

class PlaySheetEdgeDrag extends StatefulWidget {
  const PlaySheetEdgeDrag({
    super.key,
    required this.controller,
    required this.child,
  });

  final SheetController controller;
  final Widget child;

  @override
  State<PlaySheetEdgeDrag> createState() => _PlaySheetEdgeDragState();
}

class _PlaySheetEdgeDragState extends State<PlaySheetEdgeDrag> {
  static const _edgeWidth = 24.0;
  static const _dragScale = 1.7;
  static const _expandedTolerance = 1.0;

  Drag? _drag;

  bool _canStart() {
    final metrics = widget.controller.metrics;
    return _drag == null &&
        metrics != null &&
        metrics.offset >= metrics.maxOffset - _expandedTolerance;
  }

  void _start(DragStartDetails details) {
    if (_canStart()) {
      _drag = widget.controller.startDrag(details, () => _drag = null);
    }
  }

  void _update(DragUpdateDetails details) {
    final dy = details.delta.dx * _dragScale;
    _drag?.update(
      // The horizontal recognizer already applied touch slop. A synthetic
      // update without a timestamp avoids a second scroll-start threshold.
      DragUpdateDetails(
        globalPosition: details.globalPosition,
        localPosition: details.localPosition,
        delta: Offset(0, dy),
        primaryDelta: dy,
        kind: details.kind,
      ),
    );
  }

  void _end(DragEndDetails details) {
    final drag = _drag;
    _drag = null;
    final velocity = details.velocity.pixelsPerSecond.dx * _dragScale;
    drag?.end(
      DragEndDetails(
        globalPosition: details.globalPosition,
        localPosition: details.localPosition,
        velocity: Velocity(pixelsPerSecond: Offset(0, velocity)),
        primaryVelocity: velocity,
      ),
    );
  }

  void _cancel() {
    final drag = _drag;
    _drag = null;
    drag?.cancel();
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: _edgeWidth,
          // A childless translucent hit target enters the arena first while
          // still letting the sheet and its content receive the pointer.
          child: RawGestureDetector(
            behavior: HitTestBehavior.translucent,
            excludeFromSemantics: true,
            gestures: {
              _EdgeDragRecognizer:
                  GestureRecognizerFactoryWithHandlers<_EdgeDragRecognizer>(
                    _EdgeDragRecognizer.new,
                    (recognizer) => recognizer
                      ..canStart = _canStart
                      ..onStart = _start
                      ..onUpdate = _update
                      ..onEnd = _end
                      ..onCancel = _cancel,
                  ),
            },
          ),
        ),
      ],
    );
  }
}

class _EdgeDragRecognizer extends HorizontalDragGestureRecognizer {
  _EdgeDragRecognizer()
    : super(supportedDevices: const {PointerDeviceKind.touch}) {
    onlyAcceptDragOnThreshold = true;
  }

  late bool Function() canStart;

  @override
  bool isPointerAllowed(PointerEvent event) {
    return canStart() && super.isPointerAllowed(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    return globalDistanceMoved > 0 &&
        super.hasSufficientGlobalDistanceToAccept(
          pointerDeviceKind,
          deviceTouchSlop,
        );
  }
}
