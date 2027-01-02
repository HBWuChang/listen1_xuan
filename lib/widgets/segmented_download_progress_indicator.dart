import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:xuan_downloader/xuan_downloader.dart';

enum DownloadRenderMode { shader, canvas }

/// Maps the file's byte offsets onto one track. No per-chunk widgets or ticker.
class SegmentedDownloadProgressIndicator extends StatefulWidget {
  const SegmentedDownloadProgressIndicator({
    super.key,
    required this.progress,
    this.renderMode = DownloadRenderMode.shader,
    this.minHeight = 6,
  });

  final DownloadProgress progress;
  final DownloadRenderMode renderMode;
  final double minHeight;

  @override
  State<SegmentedDownloadProgressIndicator> createState() =>
      _SegmentedDownloadProgressIndicatorState();
}

class _SegmentedDownloadProgressIndicatorState
    extends State<SegmentedDownloadProgressIndicator> {
  static ui.FragmentProgram? _program;
  ui.FragmentShader? _shader;
  bool _attempted = false;

  @override
  void initState() {
    super.initState();
    _loadShader();
  }

  @override
  void didUpdateWidget(SegmentedDownloadProgressIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_attempted) _loadShader();
  }

  Future<void> _loadShader() async {
    if (_attempted ||
        widget.renderMode == DownloadRenderMode.canvas ||
        widget.progress.ranges == null) {
      return;
    }
    _attempted = true;
    try {
      final ready = _program;
      if (ready != null) {
        _shader = ready.fragmentShader();
        return;
      }
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/download_ranges.frag',
      );
      _program = program;
      if (!mounted) return;
      _shader = program.fragmentShader();
    } catch (error) {
      debugPrint('Download progress: using Canvas ($error)');
      return;
    }
    setState(() {});
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final progress = widget.progress;
    final ranges = progress.ranges;
    if (ranges == null || progress.total <= 0) {
      return LinearProgressIndicator(
        minHeight: widget.minHeight,
        value: progress.total > 0 ? progress.fraction : null,
      );
    }

    final colors = Theme.of(context).colorScheme;
    final theme = ProgressIndicatorTheme.of(context);
    final done = theme.color ?? colors.primary;
    final track = theme.linearTrackColor ?? colors.surfaceContainerHighest;
    // A restored file can have many more holes than there are workers.
    // Never truncate the snapshot to fit the shader's uniform array.
    final useShader =
        widget.renderMode == DownloadRenderMode.shader &&
        ranges.length <= _RangePainter.maxRanges;
    return Semantics(
      value: '${(progress.fraction * 100).round()}%',
      child: RepaintBoundary(
        child: SizedBox(
          width: double.infinity,
          height: widget.minHeight,
          child: CustomPaint(
            painter: _RangePainter(
              ranges: ranges,
              total: progress.total,
              shader: useShader ? _shader : null,
              track: track,
              complete: done,
              active: Color.lerp(track, done, 0.55)!,
              pixel: 1 / MediaQuery.devicePixelRatioOf(context),
              direction: Directionality.of(context),
            ),
          ),
        ),
      ),
    );
  }
}

class _RangePainter extends CustomPainter {
  const _RangePainter({
    required this.ranges,
    required this.total,
    required this.shader,
    required this.track,
    required this.complete,
    required this.active,
    required this.pixel,
    required this.direction,
  });

  static const maxRanges = 16;
  final List<DownloadRange> ranges;
  final int total;
  final ui.FragmentShader? shader;
  final Color track, complete, active;
  final double pixel;
  final TextDirection direction;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final scale = size.width / total;
    final paint = Paint();
    final rect = Offset.zero & size;
    final bounds = RRect.fromRectAndRadius(
      rect,
      Radius.circular(size.height / 2),
    );
    final effect = shader;
    if (effect != null) {
      _setColor(effect, 0, track);
      _setColor(effect, 4, complete);
      _setColor(effect, 8, active);
      effect
        ..setFloat(12, pixel)
        ..setFloat(13, ranges.length.toDouble());
    } else {
      canvas.save();
      canvas.clipRRect(bounds);
      canvas.drawRect(rect, paint..color = track);
    }
    final rtl = direction == TextDirection.rtl;
    for (var i = 0; i < ranges.length; i++) {
      final range = ranges[i];
      final start = range.start * scale;
      final end = (range.start + range.received) * scale;
      final left = rtl ? size.width - end : start;
      final right = rtl ? size.width - start : end;
      if (effect != null) {
        final base = 14 + 4 * i;
        effect
          ..setFloat(base, left)
          ..setFloat(base + 1, right)
          ..setFloat(base + 2, range.complete ? 1 : 0)
          ..setFloat(base + 3, range.complete ? 0 : 1);
      } else {
        canvas.drawRect(
          Rect.fromLTRB(left, 0, right, size.height),
          paint..color = range.complete ? complete : active,
        );
      }
    }
    if (effect != null) {
      canvas.drawRRect(bounds, paint..shader = effect);
    } else {
      canvas.restore();
    }
  }

  static void _setColor(ui.FragmentShader effect, int index, Color c) {
    effect
      ..setFloat(index, c.r * c.a)
      ..setFloat(index + 1, c.g * c.a)
      ..setFloat(index + 2, c.b * c.a)
      ..setFloat(index + 3, c.a);
  }

  @override
  bool shouldRepaint(_RangePainter old) =>
      ranges != old.ranges ||
      total != old.total ||
      shader != old.shader ||
      track != old.track ||
      complete != old.complete ||
      active != old.active ||
      pixel != old.pixel ||
      direction != old.direction;
}
