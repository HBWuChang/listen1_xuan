import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:motor/motor.dart';

import 'progress_indicator_xuan.dart' as xuan;

class MotorCircularProgressIndicator extends xuan.ProgressIndicator {
  const MotorCircularProgressIndicator({
    super.key,
    super.value,
    super.backgroundColor,
    super.color,
    super.valueColor,
    this.strokeWidth,
    this.strokeAlign,
    super.semanticsLabel,
    super.semanticsValue,
    this.strokeCap,
    this.constraints,
    this.trackGap,
    this.padding,
    this.year2023,
    this.motion = const CupertinoMotion.bouncy(
      duration: Duration(milliseconds: 666),
    ),
    this.morphMotion = const CupertinoMotion.smooth(
      duration: Duration(milliseconds: 721),
    ),
  });

  const MotorCircularProgressIndicator.adaptive({
    super.key,
    super.value,
    super.backgroundColor,
    super.valueColor,
    this.strokeWidth,
    super.semanticsLabel,
    super.semanticsValue,
    this.strokeCap,
    this.strokeAlign,
    this.constraints,
    this.trackGap,
    this.padding,
    this.year2023,
    this.motion,
    this.morphMotion,
  });

  final double? strokeWidth;
  final double? strokeAlign;
  final StrokeCap? strokeCap;
  final BoxConstraints? constraints;
  final double? trackGap;
  final bool? year2023;
  final EdgeInsetsGeometry? padding;

  /// The motion property used by the motor package to define the spring effect
  /// Defaults to CupertinoMotion.bouncy().
  final Motion? motion;

  /// The motion used specifically for transitioning between determinate (value)
  /// and indeterminate (null) states.
  /// Defaults to CupertinoMotion.smooth().
  final Motion? morphMotion;

  static const double strokeAlignInside = -1.0;
  static const double strokeAlignCenter = 0.0;
  static const double strokeAlignOutside = 1.0;

  @override
  State<MotorCircularProgressIndicator> createState() =>
      _MotorCircularProgressIndicatorState();
}

typedef _ProgressArc = ({
  double start,
  double sweep,
  double spinnerWeight,
  double opacity,
});

const double _twoPi = math.pi * 2.0;
const double _epsilon = 0.001;
const double _fullSweep = _twoPi - _epsilon;
const double _startAngle = -math.pi / 2.0;

class _MotorCircularProgressIndicatorState
    extends State<MotorCircularProgressIndicator>
    with TickerProviderStateMixin {
  /// One loop of the indeterminate arc: the stroke turns three times while it
  /// stretches and shrinks twice. Both counts are whole numbers, so the arc
  /// comes back to where it started without a seam at the wrap.
  static const Duration _loopPeriod = Duration(milliseconds: 3200);

  // A screen full of indicators only reads as one motion if each picks up the
  // same moment instead of starting from zero.
  static final Stopwatch _clock = Stopwatch()..start();

  late final AnimationController _loop;

  static const double _minSweep = 0.1;
  static const double _maxSweep = 0.62;
  static const int _turns = 3;
  static const int _stretches = 2;
  static const double _headLead = 0.14;

  _ProgressArc? _lastPaintedArc;
  _ProgressArc? _morphFrom;
  double _morphAngleOffset = 0.0;

  late final SingleMotionController _valueMotionController;
  late final SingleMotionController _morphMotionController;

  @override
  void initState() {
    super.initState();
    _valueMotionController = SingleMotionController(
      initialValue: widget.value ?? 0.0,
      motion: widget.motion ?? const CupertinoMotion.bouncy(),
      vsync: this,
    );

    _morphMotionController = SingleMotionController(
      initialValue: 1.0,
      motion: widget.morphMotion ?? const CupertinoMotion.smooth(),
      vsync: this,
    );

    _loop = AnimationController(
      vsync: this,
      duration: _loopPeriod,
      value:
          _clock.elapsedMicroseconds %
          _loopPeriod.inMicroseconds /
          _loopPeriod.inMicroseconds,
    );

    if (widget.value == null) {
      _loop.repeat();
    }
  }

  @override
  void didUpdateWidget(MotorCircularProgressIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);

    // Update motion config if deeply modified
    if (widget.motion != oldWidget.motion) {
      _valueMotionController.motion =
          widget.motion ?? const CupertinoMotion.bouncy();
    }
    if (widget.morphMotion != oldWidget.morphMotion) {
      _morphMotionController.motion =
          widget.morphMotion ?? const CupertinoMotion.smooth();
    }

    final value = widget.value;
    if ((value == null) != (oldWidget.value == null)) {
      final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      // Capture what was actually drawn, including a partially completed morph.
      final from = _lastPaintedArc ?? _currentArc(still);
      _morphFrom = from;
      if (value == null) {
        _loop.repeat();
      } else {
        _loop.stop();
      }

      final target = _targetArc(still);
      // Anchor the offset once so the spinner can cross its loop boundary
      // during the morph without changing which way the arc turns.
      _morphAngleOffset =
          (from.start - target.start + math.pi) % _twoPi - math.pi;
      _morphMotionController.animateTo(1.0, from: 0.0, withVelocity: 0.0);
    }

    if (value != null && value != oldWidget.value) {
      _valueMotionController.animateTo(value);
    }
  }

  _ProgressArc _targetArc(bool still) {
    final value = widget.value;
    if (value != null) {
      final progress = _valueMotionController.isAnimating
          ? _valueMotionController.value
          : value;
      return (
        start: _startAngle,
        sweep: clampDouble(progress, 0.0, 1.0) * _fullSweep,
        spinnerWeight: 0.0,
        opacity: 1.0,
      );
    }

    final phase = _loop.value;
    final stretch = 0.5 - 0.5 * math.cos(phase * _stretches * _twoPi);
    return (
      start: still
          ? _startAngle
          : (phase * _turns + _headLead * stretch) * _twoPi,
      sweep: still
          ? _fullSweep
          : (_minSweep + (_maxSweep - _minSweep) * stretch) * _twoPi,
      spinnerWeight: 1.0,
      opacity: still ? 0.3 + 0.5 * stretch : 1.0,
    );
  }

  _ProgressArc _currentArc(bool still) {
    final target = _targetArc(still);
    final from = _morphFrom;
    final progress = clampDouble(_morphMotionController.value, 0.0, 1.0);
    if (from == null ||
        !_morphMotionController.isAnimating ||
        progress == 1.0) {
      return target;
    }

    return (
      start: target.start + _morphAngleOffset * (1.0 - progress),
      sweep: lerpDouble(from.sweep, target.sweep, progress)!,
      spinnerWeight: lerpDouble(
        from.spinnerWeight,
        target.spinnerWeight,
        progress,
      )!,
      opacity: lerpDouble(from.opacity, target.opacity, progress)!,
    );
  }

  @override
  void dispose() {
    _loop.dispose();
    _valueMotionController.dispose();
    _morphMotionController.dispose();
    super.dispose();
  }

  Widget _buildMaterialIndicator(BuildContext context) {
    final ProgressIndicatorThemeData indicatorTheme = ProgressIndicatorTheme.of(
      context,
    );

    final Color? trackColor =
        widget.backgroundColor ?? indicatorTheme.circularTrackColor;
    final double strokeWidth =
        widget.strokeWidth ?? indicatorTheme.strokeWidth ?? 4.0;
    final double strokeAlign =
        widget.strokeAlign ??
        indicatorTheme.strokeAlign ??
        MotorCircularProgressIndicator.strokeAlignCenter;
    final StrokeCap? strokeCap = widget.strokeCap ?? indicatorTheme.strokeCap;
    final BoxConstraints constraints =
        widget.constraints ??
        indicatorTheme.constraints ??
        const BoxConstraints(minWidth: 36.0, minHeight: 36.0);
    final double trackGap = widget.trackGap ?? indicatorTheme.trackGap ?? 4.0;
    final EdgeInsetsGeometry effectivePadding =
        widget.padding ??
        indicatorTheme.circularTrackPadding ??
        EdgeInsets.zero;

    final Color valueColor =
        widget.valueColor?.value ??
        widget.color ??
        indicatorTheme.color ??
        Theme.of(context).colorScheme.primary;

    // The painter repaints itself off the animations, so the tree here only
    // rebuilds when the configuration changes, not once per frame.
    Widget result = ConstrainedBox(
      constraints: constraints,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _MotorCircularProgressIndicatorPainter(
            repaint: Listenable.merge([
              _loop,
              _valueMotionController,
              _morphMotionController,
            ]),
            readArc: _currentArc,
            onPaint: (arc) => _lastPaintedArc = arc,
            trackColor: trackColor,
            valueColor: valueColor,
            strokeWidth: strokeWidth,
            strokeAlign: strokeAlign,
            strokeCap: strokeCap,
            trackGap: trackGap,
            still: MediaQuery.maybeDisableAnimationsOf(context) ?? false,
          ),
        ),
      ),
    );

    if (effectivePadding != EdgeInsets.zero) {
      result = Padding(padding: effectivePadding, child: result);
    }

    return result;
  }

  @override
  Widget build(BuildContext context) {
    return _buildMaterialIndicator(context);
  }
}

class _MotorCircularProgressIndicatorPainter extends CustomPainter {
  _MotorCircularProgressIndicatorPainter({
    required Listenable repaint,
    required this.readArc,
    required this.onPaint,
    required this.valueColor,
    this.trackColor,
    required this.strokeWidth,
    required this.strokeAlign,
    this.strokeCap,
    this.trackGap,
    this.still = false,
  }) : super(repaint: repaint);

  final _ProgressArc Function(bool still) readArc;
  final ValueChanged<_ProgressArc> onPaint;
  final Color? trackColor;
  final Color valueColor;
  final double strokeWidth;
  final double strokeAlign;
  final StrokeCap? strokeCap;
  final double? trackGap;

  /// The platform asked for reduced motion: breathe in place instead of turning.
  final bool still;

  @override
  void paint(Canvas canvas, Size size) {
    final double strokeOffset = strokeWidth / 2 * -strokeAlign;
    final Offset arcBaseOffset = Offset(strokeOffset, strokeOffset);
    final Size arcActualSize = Size(
      size.width - strokeOffset * 2,
      size.height - strokeOffset * 2,
    );
    final Rect arcRect = arcBaseOffset & arcActualSize;

    final arc = readArc(still);
    onPaint(arc);

    if (trackColor != null) {
      final backgroundPaint = Paint()
        ..color = trackColor!
        ..strokeWidth = strokeWidth
        ..strokeCap = strokeCap ?? StrokeCap.round
        ..style = PaintingStyle.stroke;

      final radius = arcActualSize.shortestSide / 2;
      final trackSweep = arc.sweep * (1.0 - arc.spinnerWeight);
      final gap = trackGap ?? 0.0;
      if (gap > 0 && radius > 0 && trackSweep > _epsilon) {
        final gapAngle =
            (strokeWidth + gap) / radius * (1.0 - arc.spinnerWeight);
        final remainingSweep = math.max(
          0.0,
          _twoPi - trackSweep - gapAngle * 2,
        );
        canvas.drawArc(
          arcRect,
          arc.start + trackSweep + gapAngle,
          remainingSweep,
          false,
          backgroundPaint,
        );
      } else {
        canvas.drawArc(arcRect, 0, _fullSweep, false, backgroundPaint);
      }
    }

    final paint = Paint()
      ..color = valueColor.withValues(alpha: valueColor.a * arc.opacity)
      ..strokeWidth = strokeWidth
      ..strokeCap =
          strokeCap ??
          (arc.spinnerWeight == 1.0 ? StrokeCap.round : StrokeCap.butt)
      ..style = PaintingStyle.stroke;

    canvas.drawArc(arcRect, arc.start, arc.sweep, false, paint);

    // Let the default round caps shrink with the spinner during a morph.
    if (strokeCap == null &&
        arc.spinnerWeight > 0.0 &&
        arc.spinnerWeight < 1.0) {
      final capRadius = strokeWidth * arc.spinnerWeight / 2;
      paint.style = PaintingStyle.fill;
      for (final angle in [arc.start, arc.start + arc.sweep]) {
        final center =
            arcRect.center +
            Offset(
              math.cos(angle) * arcRect.width / 2,
              math.sin(angle) * arcRect.height / 2,
            );
        canvas.drawCircle(center, capRadius, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_MotorCircularProgressIndicatorPainter oldPainter) {
    return oldPainter.readArc != readArc ||
        oldPainter.still != still ||
        oldPainter.trackColor != trackColor ||
        oldPainter.valueColor != valueColor ||
        oldPainter.strokeWidth != strokeWidth ||
        oldPainter.strokeAlign != strokeAlign ||
        oldPainter.strokeCap != strokeCap ||
        oldPainter.trackGap != trackGap;
  }
}
