import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:listen1_xuan/services/transfer_presence.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Channel extends Fake implements RealtimeChannel {
  late void Function(RealtimeSubscribeStatus, Object?) callback;
  @override
  bool canPush = false;
  int tracks = 0;
  int leaves = 0;
  Completer<ChannelResponse>? pending;

  @override
  RealtimeChannel subscribe([
    void Function(RealtimeSubscribeStatus, Object?)? cb,
    Duration? timeout,
  ]) {
    callback = cb!;
    return this;
  }

  void emit(RealtimeSubscribeStatus status) {
    canPush = status == RealtimeSubscribeStatus.subscribed;
    callback(status, null);
  }

  @override
  Future<ChannelResponse> track(
    Map<String, dynamic> payload, [
    Map<String, dynamic> opts = const {},
  ]) {
    tracks++;
    return pending?.future ?? Future.value(ChannelResponse.ok);
  }

  @override
  Future<String> unsubscribe([Duration? timeout]) async {
    leaves++;
    emit(RealtimeSubscribeStatus.closed);
    return 'ok';
  }
}

void main() {
  late TransferPresence presence;
  late List<_Channel> channels;
  setUp(() {
    channels = [];
    presence = TransferPresence(
      create: (_) {
        final channel = _Channel();
        channels.add(channel);
        return channel;
      },
      payload: () => {'name': 'test'},
      clearPeers: () {},
    );
  });

  testWidgets(
    'closed channel is recreated with capped backoff; logout stops retries',
    (t) async {
      presence.setAccount('A');
      for (final seconds in [2, 5, 10, 30, 30]) {
        final count = channels.length;
        channels.last.emit(RealtimeSubscribeStatus.closed);
        await t.pump(Duration(milliseconds: seconds * 1000 - 1));
        expect(channels.length, count);
        await t.pump(const Duration(milliseconds: 1));
        expect(channels.length, count + 1);
      }
      channels.last.emit(RealtimeSubscribeStatus.channelError);
      presence.setAccount(null);
      await t.pump(const Duration(minutes: 1));
      expect(channels.length, 6);
      expect(presence.online.value, isFalse);
    },
  );

  testWidgets(
    'SDK rejoin cancels application retry and waits for presence ack',
    (t) async {
      presence.setAccount('A');
      final c = channels.single;
      c.emit(RealtimeSubscribeStatus.timedOut);
      c.pending = Completer();
      c.emit(RealtimeSubscribeStatus.subscribed);
      await t.pump(const Duration(seconds: 3));
      expect(presence.online.value, isFalse);
      c.pending!.complete(ChannelResponse.ok);
      await t.pump();
      expect(presence.online.value, isTrue);
      expect(channels.length, 1);
      presence.setAccount(null);
    },
  );

  testWidgets(
    'picker refresh verifies a live connection; retries replace a failed channel once',
    (t) async {
      presence.setAccount('A');
      final first = channels.single;
      first.emit(RealtimeSubscribeStatus.subscribed);
      await t.pump();
      first.pending = Completer();
      presence.ensureConnected();
      presence.ensureConnected();
      expect(first.tracks, 2);
      first.pending!.complete(ChannelResponse.error);
      await t.pump();
      expect(presence.failure.value, '设备上线失败');
      expect(presence.online.value, isFalse);
      presence.ensureConnected();
      presence.ensureConnected();
      expect(first.leaves, 1);
      expect(channels.length, 2);
      channels.last.emit(RealtimeSubscribeStatus.subscribed);
      await t.pump(const Duration(seconds: 4));
      expect(channels.length, 2);
      expect(presence.online.value, isTrue);
      presence.setAccount(null);
    },
  );

  testWidgets(
    'silent joins and missing track responses time out; pause suspends retries',
    (t) async {
      presence.setAccount('A');
      await t.pump(const Duration(seconds: 12));
      expect(presence.failure.value, '订阅超时');
      presence.pause();
      await t.pump(const Duration(minutes: 1));
      expect(channels.length, 1);
      presence.resume();
      expect(channels.length, 2);
      final c = channels.last;
      c.pending = Completer();
      c.emit(RealtimeSubscribeStatus.subscribed);
      await t.pump(const Duration(seconds: 10));
      expect(presence.failure.value, '设备上线超时');
      presence.setAccount('B');
      c.pending!.complete(ChannelResponse.ok);
      c.emit(RealtimeSubscribeStatus.closed);
      await t.pump();
      expect(presence.online.value, isFalse);
      expect(presence.channel, channels.last);
      presence.setAccount(null);
    },
  );

  testWidgets('same account can recover a disconnected channel immediately', (
    t,
  ) async {
    presence.setAccount('A');
    final old = channels.single;
    old.emit(RealtimeSubscribeStatus.subscribed);
    await t.pump();
    old.canPush = false;
    presence.setAccount('A');
    expect(channels.length, 2);
    expect(old.leaves, 1);
    expect(presence.online.value, isFalse);
    presence.setAccount(null);
  });
}
