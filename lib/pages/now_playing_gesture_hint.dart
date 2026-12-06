import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../controllers/settings_controller.dart';

// 队列在内层 Navigator，歌曲弹窗等可能覆盖最外层路由。
final queueHintRootObserver = RouteObserver<ModalRoute<dynamic>>();

class QueueGestureHint extends StatefulWidget {
  const QueueGestureHint({super.key, required this.eligible});

  final bool Function() eligible;

  @override
  State<QueueGestureHint> createState() => _QueueGestureHintState();
}

class _QueueGestureHintState extends State<QueueGestureHint> {
  final settings = Get.find<SettingsController>();
  @override
  void initState() {
    super.initState();
    unawaited(settings.loadQueueGesturesHint());
  }

  @override
  Widget build(BuildContext context) {
    // 展示过后移除内层 Obx，队列和排序状态的变化无需再检查提示。
    return Obx(() {
      if (settings.queueGesturesHintShown.value != false)
        return const SizedBox.shrink();
      return Obx(
        () => widget.eligible()
            ? _PresentWhenVisible(
                eligible: () =>
                    settings.queueGesturesHintShown.value == false &&
                    widget.eligible(),
                onShown: settings.markQueueGesturesHintSeen,
              )
            : const SizedBox.shrink(),
      );
    });
  }
}

class _PresentWhenVisible extends StatefulWidget {
  const _PresentWhenVisible({required this.onShown, required this.eligible});
  final VoidCallback onShown;
  final bool Function() eligible;

  @override
  State<_PresentWhenVisible> createState() => _PresentWhenVisibleState();
}

class _PresentWhenVisibleState extends State<_PresentWhenVisible>
    with RouteAware {
  ModalRoute<dynamic>? _page;
  ModalRoute<dynamic>? _host;
  bool _scheduled = false;
  bool _presenting = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final page = ModalRoute.of(context);
    if (page != _page) {
      _page?.animation?.removeStatusListener(_onAnimationStatus);
      _page = page;
      page?.animation?.addStatusListener(_onAnimationStatus);
    }
    final host = ModalRoute.of(Navigator.of(context).context);
    if (host != _host) {
      queueHintRootObserver.unsubscribe(this);
      _host = host;
      if (host != null) queueHintRootObserver.subscribe(this, host);
    }
    _schedule();
  }

  @override
  void didPopNext() => _schedule();

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _schedule();
  }

  void _schedule() {
    if (_scheduled || _presenting) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted ||
          _presenting ||
          !widget.eligible() ||
          _page?.isCurrent != true ||
          _host?.isCurrent == false ||
          _page?.animation?.isCompleted == false) {
        return;
      }
      _presenting = true;
      final onShown = widget.onShown;
      showGeneralDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierLabel: MaterialLocalizations.of(
          context,
        ).modalBarrierDismissLabel,
        transitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => _GestureHintDialog(onShown: onShown),
      ).whenComplete(() {
        if (mounted) {
          _presenting = false;
          _schedule();
        }
      });
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _page?.animation?.removeStatusListener(_onAnimationStatus);
    queueHintRootObserver.unsubscribe(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _GestureHintDialog extends StatefulWidget {
  const _GestureHintDialog({required this.onShown});
  final VoidCallback onShown;

  @override
  State<_GestureHintDialog> createState() => _GestureHintDialogState();
}

class _GestureHintDialogState extends State<_GestureHintDialog> {
  static const _sampleTitles = ['示例歌曲 1', '示例歌曲 2', '示例歌曲 3'];

  late final List<String> _samples = [..._sampleTitles];
  Timer? _closeTimer;
  bool _reported = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reported || ModalRoute.isCurrentOf(context) != true) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_reported && ModalRoute.of(context)?.isCurrent == true) {
        _reported = true;
        widget.onShown();
      }
    });
  }

  @override
  void dispose() {
    _closeTimer?.cancel();
    super.dispose();
  }

  void _removeSample(String title) {
    if (!_samples.contains(title)) return;
    setState(() => _samples.remove(title));
    if (_samples.isNotEmpty) return;
    // 留一帧展示空列表，再自动关闭提示。
    _closeTimer?.cancel();
    _closeTimer = Timer(const Duration(milliseconds: 180), () {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      title: const Text('播放队列手势'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('长按歌曲，查看歌曲信息和更多操作。'),
          const SizedBox(height: 8),
          const Text('向左滑动，移出播放队列。正在播放的歌曲会保留。'),
          const SizedBox(height: 8),
          Text(
            '试试长按或向左滑动下面的示例歌曲。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          for (final title in _samples)
            _QueueGestureSample(
              key: ValueKey(title),
              title: title,
              onDismissed: () => _removeSample(title),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('知道了'),
        ),
      ],
    );
  }
}

/// 与真实队列行一致的手势示例：长按弹出示例弹窗，向左滑动删除。
class _QueueGestureSample extends StatefulWidget {
  const _QueueGestureSample({
    super.key,
    required this.title,
    required this.onDismissed,
  });

  final String title;
  final VoidCallback onDismissed;

  @override
  State<_QueueGestureSample> createState() => _QueueGestureSampleState();
}

class _QueueGestureSampleState extends State<_QueueGestureSample> {
  static const _rowHeight = 48.0;

  bool _pressed = false;
  double _swipeDistance = 0;
  bool _returning = false;

  void _setPressed(bool value) {
    if (!mounted || _pressed == value) return;
    setState(() => _pressed = value);
  }

  void _clearSwipe() {
    _swipeDistance = 0;
    _returning = false;
  }

  void _updateSwipe(DragUpdateDetails details) {
    final width = context.size!.width;
    final next = (_swipeDistance - details.delta.dx).clamp(0.0, width);
    if (next != _swipeDistance) setState(() => _swipeDistance = next);
  }

  void _cancelSwipe() {
    if (_swipeDistance > 0 && !_returning) setState(() => _returning = true);
  }

  void _endSwipe(DragEndDetails _) {
    if (_swipeDistance > 0 &&
        _swipeDistance >= math.min(72.0, context.size!.width * 0.35)) {
      setState(_clearSwipe);
      widget.onDismissed();
    } else {
      _cancelSwipe();
    }
  }

  Future<void> _showExampleDialog() {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.music_note_outlined, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16),
              ),
            ),
          ],
        ),
        content: const Text('这里是歌曲信息和更多操作。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget content = DecoratedBox(
      decoration: BoxDecoration(
        color: _pressed
            ? colors.primary.withValues(alpha: 0.16)
            : colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            const Icon(Icons.music_note_outlined, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );

    if (_swipeDistance > 0) {
      content = _returning
          ? TweenAnimationBuilder<double>(
              tween: Tween(begin: _swipeDistance, end: 0),
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOut,
              onEnd: () => setState(_clearSwipe),
              builder: (context, distance, child) =>
                  _swipeFeedback(context, distance, child!),
              child: content,
            )
          : _swipeFeedback(context, _swipeDistance, content);
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SizedBox(
        height: _rowHeight,
        child: Semantics(
          onDismiss: widget.onDismissed,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => _setPressed(true),
            onTapUp: (_) => _setPressed(false),
            onTapCancel: () => _setPressed(false),
            onLongPressStart: (_) => _showExampleDialog(),
            onHorizontalDragStart: (_) {
              if (_returning) setState(_clearSwipe);
            },
            dragStartBehavior: DragStartBehavior.down,
            onHorizontalDragUpdate: _updateSwipe,
            onHorizontalDragEnd: _endSwipe,
            onHorizontalDragCancel: _cancelSwipe,
            child: content,
          ),
        ),
      ),
    );
  }

  Widget _swipeFeedback(BuildContext context, double distance, Widget child) {
    final colors = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            width: distance,
            child: ColoredBox(
              color: colors.errorContainer,
              child: Icon(
                Icons.delete_outline,
                color: colors.onErrorContainer,
                size: 20,
              ),
            ),
          ),
          Transform.translate(offset: Offset(-distance, 0), child: child),
        ],
      ),
    );
  }
}
