import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// 整条轨道都可直接定位和拖动，避免触屏用户必须先抓住滑块。
class TrackScrollbar extends StatefulWidget {
  const TrackScrollbar({
    super.key,
    required this.controller,
    required this.child,
    this.excludedHitTestRect,
  });

  final ScrollController controller;
  final Widget child;
  final ValueGetter<Rect?>? excludedHitTestRect;

  @override
  State<TrackScrollbar> createState() => _TrackScrollbarState();
}

class _TrackScrollbarState extends State<TrackScrollbar>
    with SingleTickerProviderStateMixin {
  static const double _hitWidth = 24;
  static const double _thickness = 12;
  static const double _margin = 2;
  int? _pointer;
  bool _metricsUpdateScheduled = false;
  late final AnimationController _thumbOpacity;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _thumbOpacity = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
    );
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _thumbOpacity.dispose();
    super.dispose();
  }

  void _showThumb() {
    _hideTimer?.cancel();
    if (_thumbOpacity.value != 1 || _thumbOpacity.isAnimating) {
      _thumbOpacity.value = 1;
    }
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (_pointer != null) return;
    _hideTimer = Timer(const Duration(milliseconds: 800), () {
      // ScrollEnd 通知发出时 isScrollingNotifier 可能尚未更新。
      if (mounted &&
          _pointer == null &&
          _position?.isScrollingNotifier.value != true) {
        _thumbOpacity.reverse();
      }
    });
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is ScrollStartNotification ||
        notification is ScrollUpdateNotification ||
        notification is OverscrollNotification) {
      _showThumb();
    } else if (notification is ScrollEndNotification) {
      _scheduleHide();
    }
    return false;
  }

  ScrollPosition? get _position => widget.controller.scrollablePosition;

  bool _onMetricsChanged(ScrollMetricsNotification notification) {
    if (notification.depth == 0) _scheduleMetricsUpdate();
    return false;
  }

  void _scheduleMetricsUpdate() {
    if (_metricsUpdateScheduled) return;
    _metricsUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _metricsUpdateScheduled = false;
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(TrackScrollbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) _scheduleMetricsUpdate();
  }

  void _seek(double y, double trackExtent, double thumbExtent) {
    final position = _position;
    final travel = trackExtent - thumbExtent;
    if (position == null || travel <= 0) return;
    var fraction = ((y - _margin - thumbExtent / 2) / travel).clamp(0.0, 1.0);
    if (position.axisDirection == AxisDirection.up) fraction = 1 - fraction;
    position.jumpTo(
      position.minScrollExtent +
          fraction * (position.maxScrollExtent - position.minScrollExtent),
    );
  }

  void _endPointer(PointerEvent event) {
    if (_pointer == event.pointer) {
      setState(() => _pointer = null);
      _scheduleHide();
    }
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || _position == null) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      final position = _position;
      if (position == null) return;
      final delta =
          (event as PointerScrollEvent).scrollDelta.dy *
          (position.axisDirection == AxisDirection.up ? -1 : 1);
      _showThumb();
      position.pointerScroll(delta);
      _scheduleHide();
    });
  }

  @override
  Widget build(BuildContext context) {
    final list = ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: widget.child,
    );
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: _onMetricsChanged,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final position = _position;
            final trackExtent = constraints.maxHeight - 2 * _margin;
            if (!constraints.hasBoundedHeight || !constraints.hasBoundedWidth) {
              return list;
            }
            return Stack(
              fit: StackFit.expand,
              children: [
                list,
                if (position != null && trackExtent > 0)
                  PositionedDirectional(
                    top: 0,
                    bottom: 0,
                    end: 0,
                    width: _hitWidth,
                    child: _buildRail(context, position, trackExtent),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildRail(
    BuildContext context,
    ScrollPosition position,
    double trackExtent,
  ) {
    final scrollExtent = position.maxScrollExtent - position.minScrollExtent;
    final thumbExtent = math.min(
      trackExtent,
      math.max(
        48.0,
        trackExtent *
            position.viewportDimension /
            (scrollExtent + position.viewportDimension),
      ),
    );
    final colors = Theme.of(context).colorScheme;
    return _TrackSemantics(
      controller: widget.controller,
      child: _TrackHitTestRegion(
        excludedRect: widget.excludedHitTestRect,
        child: MouseRegion(
          cursor: _pointer == null
              ? SystemMouseCursors.grab
              : SystemMouseCursors.grabbing,
          child: RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            gestures: {
              EagerGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                    () => EagerGestureRecognizer(),
                    (_) {},
                  ),
            },
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (event) {
                if (_pointer != null || event.buttons != kPrimaryButton) return;
                setState(() => _pointer = event.pointer);
                _showThumb();
                _seek(event.localPosition.dy, trackExtent, thumbExtent);
              },
              onPointerMove: (event) {
                if (_pointer == event.pointer) {
                  _seek(event.localPosition.dy, trackExtent, thumbExtent);
                }
              },
              onPointerUp: _endPointer,
              onPointerCancel: _endPointer,
              onPointerSignal: _onPointerSignal,
              child: FadeTransition(
                opacity: _thumbOpacity,
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _ThumbPainter(
                      controller: widget.controller,
                      thumbExtent: thumbExtent,
                      textDirection: Directionality.of(context),
                      color: _pointer == null
                          ? colors.onSurface.withValues(alpha: 0.4)
                          : colors.primary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

extension on ScrollController {
  ScrollPosition? get scrollablePosition {
    if (positions.length != 1) return null;
    final position = positions.single;
    if (!position.hasContentDimensions ||
        !position.hasViewportDimension ||
        axisDirectionToAxis(position.axisDirection) != Axis.vertical ||
        !position.maxScrollExtent.isFinite ||
        position.maxScrollExtent <= position.minScrollExtent) {
      return null;
    }
    return position;
  }
}

class _ThumbPainter extends CustomPainter {
  _ThumbPainter({
    required this.controller,
    required this.thumbExtent,
    required this.textDirection,
    required this.color,
  }) : super(repaint: controller);

  final ScrollController controller;
  final double thumbExtent;
  final TextDirection textDirection;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final position = controller.scrollablePosition;
    if (position == null) return;
    final extent = position.maxScrollExtent - position.minScrollExtent;
    var fraction = ((position.pixels - position.minScrollExtent) / extent)
        .clamp(0.0, 1.0);
    if (position.axisDirection == AxisDirection.up) fraction = 1 - fraction;
    const margin = _TrackScrollbarState._margin;
    const width = _TrackScrollbarState._thickness;
    final top = margin + fraction * (size.height - 2 * margin - thumbExtent);
    final left = textDirection == TextDirection.ltr
        ? size.width - margin - width
        : margin;
    final rect = Rect.fromLTWH(left, top, width, thumbExtent);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(8)),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_ThumbPainter oldDelegate) => true; // 尺寸变化也可能改变偏移到百分比的映射。
}

// 滑块逐像素重绘，读屏数值只在显示的整数百分比变化时更新。
class _TrackSemantics extends StatefulWidget {
  const _TrackSemantics({required this.controller, required this.child});
  final ScrollController controller;
  final Widget child;

  @override
  State<_TrackSemantics> createState() => _TrackSemanticsState();
}

class _TrackSemanticsState extends State<_TrackSemantics> {
  late (int, int, int) _values;

  (int, int, int) _percentages() {
    final p = widget.controller.scrollablePosition;
    if (p == null) return (0, 0, 0);
    final extent = p.maxScrollExtent - p.minScrollExtent;
    final fraction = ((p.pixels - p.minScrollExtent) / extent).clamp(0.0, 1.0);
    final step = p.viewportDimension * 0.8 / extent;
    int percent(double fraction) => (fraction.clamp(0.0, 1.0) * 100).round();
    return (
      percent(fraction),
      percent(fraction + step),
      percent(fraction - step),
    );
  }

  void _onScroll() {
    final next = _percentages();
    if (next != _values) setState(() => _values = next);
  }

  void _step(double direction) {
    final p = widget.controller.scrollablePosition;
    if (p == null) return;
    p.jumpTo(
      (p.pixels + direction * p.viewportDimension * 0.8).clamp(
        p.minScrollExtent,
        p.maxScrollExtent,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _values = _percentages();
    widget.controller.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(_TrackSemantics oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onScroll);
      widget.controller.addListener(_onScroll);
    }
    _values = _percentages();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScroll);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: '滚动条',
    value: '${_values.$1}%',
    increasedValue: '${_values.$2}%',
    decreasedValue: '${_values.$3}%',
    onIncrease: () => _step(1),
    onDecrease: () => _step(-1),
    child: widget.child,
  );
}

class _TrackHitTestRegion extends SingleChildRenderObjectWidget {
  const _TrackHitTestRegion({required this.excludedRect, required super.child});
  final ValueGetter<Rect?>? excludedRect;

  @override
  _RenderTrackHitTestRegion createRenderObject(BuildContext context) =>
      _RenderTrackHitTestRegion(excludedRect);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderTrackHitTestRegion renderObject,
  ) {
    renderObject.excludedRect = excludedRect;
  }
}

class _RenderTrackHitTestRegion extends RenderProxyBox {
  _RenderTrackHitTestRegion(this.excludedRect);
  ValueGetter<Rect?>? excludedRect;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (excludedRect?.call()?.contains(localToGlobal(position)) == true) {
      return false;
    }
    return super.hitTest(result, position: position);
  }
}
