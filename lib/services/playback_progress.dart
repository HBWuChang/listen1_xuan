import 'dart:async';

/// 页面和媒体会话共用同一位置。mpv 的 seek 命令返回时，time-pos 可能仍是旧值。
class PlaybackProgress {
  PlaybackProgress({
    required this.isAndroid,
    required this.readPosition,
    required this.onPosition,
    required this.publish,
  });

  static const seekTolerance = Duration(milliseconds: 300);
  static const seekTimeout = Duration(seconds: 2);
  static const androidSyncInterval = Duration(seconds: 5);

  final bool isAndroid;
  final Duration Function() readPosition;
  final void Function(Duration) onPosition;
  final void Function() publish;

  Duration? _target;
  Timer? _timeout;
  Timer? _syncTimer;
  int _sequence = 0;

  bool get seeking => _target != null;
  Duration get position => _target ?? readPosition();

  Future<void> seek(Duration target, Future<void> Function(Duration) send) async {
    final previous = _target;
    final request = ++_sequence;
    _timeout?.cancel();
    _target = target;
    _timeout = Timer(seekTimeout, () => _rollback(request));
    onPosition(target);
    // Android 通知栏一次松手可能连续下发 A、B、A。首个位置立即发布，
    // 同一帧内的后续请求只补发最终变化，播放器命令和页面更新不等待。
    if (isAndroid && previous != null) {
      _syncTimer ??= Timer(const Duration(milliseconds: 16), () {
        _syncTimer = null;
        if (_target != previous) publish();
      });
    } else {
      syncNow();
    }
    try {
      await send(target);
    } catch (_) {
      _rollback(request);
      rethrow;
    }
  }

  void _rollback(int request) {
    if (request != _sequence || !seeking) return;
    _finish(readPosition());
  }

  void _finish(Duration actual) {
    _timeout?.cancel();
    _timeout = null;
    _target = null;
    onPosition(actual);
    syncNow();
  }

  void handlePosition(Duration actual) {
    final target = _target;
    if (target != null) {
      if ((actual - target).abs() <= seekTolerance) _finish(actual);
      return;
    }
    onPosition(actual);
    scheduleSync();
  }

  /// Android 由系统根据时间和速度推进，位置和缓冲进度共用一次尾部校准。
  void scheduleSync() {
    if (seeking) return;
    if (!isAndroid) {
      // 保持其他平台原有的首次 seek 后随进度更新的行为。
      if (_sequence > 0) publish();
      return;
    }
    _syncTimer ??= Timer(androidSyncInterval, syncNow);
  }

  void syncNow() {
    _syncTimer?.cancel();
    _syncTimer = null;
    publish();
  }

  void reset() {
    _timeout?.cancel();
    _timeout = null;
    _target = null;
    _syncTimer?.cancel();
    _syncTimer = null;
  }
}
