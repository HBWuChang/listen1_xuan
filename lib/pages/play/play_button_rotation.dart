import 'dart:math' show pi;

import 'package:flutter/widgets.dart';

/// Only mounted for the portrait player's progress ring.
class PlayButtonRotation extends StatefulWidget {
  const PlayButtonRotation({
    super.key,
    required this.visible,
    required this.running,
    required this.duration,
    required this.curve,
    required this.child,
  });

  final bool visible;
  final bool running;
  final Duration duration;
  final Curve curve;
  final Widget child;

  @override
  State<PlayButtonRotation> createState() => _PlayButtonRotationState();
}

class _PlayButtonRotationState extends State<PlayButtonRotation>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rotation;
  late bool _showRing;

  @override
  void initState() {
    super.initState();
    _showRing = widget.visible;
    _rotation = AnimationController(vsync: this, duration: widget.duration);
    _sync();
  }

  @override
  void didUpdateWidget(PlayButtonRotation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible) _showRing = true;
    if (widget.duration != oldWidget.duration) {
      _rotation.stop();
      _rotation.duration = widget.duration;
    }
    _sync();
  }

  void _sync() {
    final rotate = _showRing && widget.running;
    if (rotate == _rotation.isAnimating) return;
    if (rotate) {
      _rotation.repeat();
    } else {
      _rotation.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: widget.visible ? 1 : 0,
      duration: const Duration(milliseconds: 200),
      onEnd: () {
        // Keep rotating through the fade, then unmount the loading animation too.
        if (widget.visible) return;
        setState(() => _showRing = false);
        _sync();
      },
      child: _showRing
          ? AnimatedBuilder(
              animation: _rotation,
              child: widget.child,
              builder: (_, child) => Transform.rotate(
                angle: widget.curve.transform(_rotation.value) * 2 * pi,
                child: child,
              ),
            )
          : null,
    );
  }

  @override
  void dispose() {
    _rotation.dispose();
    super.dispose();
  }
}
