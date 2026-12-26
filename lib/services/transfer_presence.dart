import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Owns only the transfer channel. Supabase manages the shared WebSocket.
class TransferPresence {
  TransferPresence({
    required this.create,
    required this.payload,
    required this.clearPeers,
  });

  final RealtimeChannel Function(String uid) create;
  final Map<String, dynamic> Function() payload;
  final VoidCallback clearPeers;
  final online = false.obs;
  final failure = RxnString();
  RealtimeChannel? _channel;
  RealtimeChannel? get channel => _channel;
  String? _uid;
  Timer? _retry, _deadline;
  int _attempt = 0, _generation = 0;
  bool _paused = false;
  bool _tracking = false;
  bool _dirty = false;

  void setAccount(String? uid) {
    if (uid == _uid) {
      if (!online.value || _channel?.canPush != true) ensureConnected();
      return;
    }
    _uid = uid;
    _attempt = 0;
    _detach();
    ensureConnected();
  }

  void pause() {
    _paused = true;
    _retry?.cancel();
    _deadline?.cancel();
    _generation++;
    _tracking = false;
    online.value = false;
    clearPeers();
  }

  void resume() {
    _paused = false;
    ensureConnected();
  }

  void ensureConnected() {
    final uid = _uid;
    if (uid == null || _paused || (_deadline?.isActive ?? false)) return;
    final current = _channel;
    if (current != null && current.canPush && failure.value == null) {
      // Re-advertise on picker open, even if the socket still appears healthy.
      unawaited(_track(current));
      return;
    }
    _detach();
    _deadline = Timer(const Duration(seconds: 12), () => _failed('订阅超时'));
    try {
      final next = create(uid);
      _channel = next;
      next.subscribe((status, error) {
        if (next != _channel) return;
        if (status == RealtimeSubscribeStatus.closed) _channel = null;
        if (_paused) return;
        switch (status) {
          case RealtimeSubscribeStatus.subscribed:
            unawaited(_track(next));
          case RealtimeSubscribeStatus.channelError:
            _failed('频道连接失败');
          case RealtimeSubscribeStatus.timedOut:
            _failed('订阅超时');
          case RealtimeSubscribeStatus.closed:
            _failed('频道已关闭');
        }
      });
    } catch (_) {
      _failed('无法创建频道');
    }
  }

  void updatePresence() {
    final current = _channel;
    if (_tracking) {
      _dirty = true;
    } else if (!_paused && current != null && current.canPush) {
      unawaited(_track(current));
    } else {
      ensureConnected();
    }
  }

  Future<void> _track(RealtimeChannel current) async {
    if (_tracking) return;
    _tracking = true;
    final generation = ++_generation;
    _retry?.cancel();
    _deadline?.cancel();
    failure.value = null;
    _deadline = Timer(const Duration(seconds: 10), () => _failed('设备上线超时'));
    try {
      final result = await current.track(payload());
      if (generation != _generation) return;
      if (result != ChannelResponse.ok || !current.canPush) {
        _failed(result == ChannelResponse.timedOut ? '设备上线超时' : '设备上线失败');
        return;
      }
      _tracking = false;
      _deadline?.cancel();
      if (_dirty) {
        _dirty = false;
        return _track(current);
      }
      _attempt = 0;
      online.value = true;
    } catch (_) {
      if (generation == _generation) _failed('设备上线失败');
    }
  }

  void _failed(String reason) {
    if (_paused || _uid == null || (_retry?.isActive ?? false)) return;
    _deadline?.cancel();
    _generation++;
    _tracking = false;
    online.value = false;
    clearPeers();
    const delays = [2, 5, 10, 30];
    final seconds = delays[_attempt];
    if (_attempt < delays.length - 1) _attempt++;
    failure.value = reason;
    debugPrint('[TransferPresence] $reason，$seconds 秒后重试');
    // Leave the SDK a chance to rejoin. A subscribed event cancels this timer.
    _retry = Timer(Duration(seconds: seconds), ensureConnected);
  }

  void _detach() {
    _generation++;
    _retry?.cancel();
    _deadline?.cancel();
    _tracking = _dirty = false;
    final old = _channel;
    _channel = null;
    online.value = false;
    failure.value = null;
    clearPeers();
    if (old != null) unawaited(_leave(old));
  }

  Future<void> _leave(RealtimeChannel old) async {
    try {
      await old.unsubscribe();
    } catch (_) {
      debugPrint('[TransferPresence] 旧频道取消订阅失败');
    }
  }
}
