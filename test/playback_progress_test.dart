import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:listen1_xuan/services/playback_progress.dart';

const minute = Duration(minutes: 1);
const target = Duration(minutes: 2);

class _Player {
  _Player({this.android = true});

  final bool android;
  Duration actual = minute;
  final displayed = <Duration>[];
  final reported = <Duration>[];
  late final PlaybackProgress progress = PlaybackProgress(
    isAndroid: android,
    readPosition: () => actual,
    onPosition: displayed.add,
    publish: () => reported.add(progress.position),
  );

  void tick(Duration position) {
    actual = position;
    progress.handlePosition(position);
  }

  Future<void> seek(Duration position) => progress.seek(position, (_) async {});
}

void main() {
  for (final offset in [-300, 300]) {
    testWidgets('seek accepts exactly ${offset}ms and rejects stale positions', (tester) async {
      final player = _Player();
      await player.seek(target);
      expect(player.displayed, [target]);
      expect(player.reported, [target]);
      player.tick(minute);
      player.tick(target + Duration(milliseconds: offset.sign * 301));
      player.progress.scheduleSync(); // Buffer update.
      expect(player.displayed, [target]);
      expect(player.reported, [target]);
      expect(player.progress.seeking, isTrue);
      player.progress.syncNow(); // Pause during a seek.
      expect(player.reported, [target, target]);

      final accepted = target + Duration(milliseconds: offset);
      player.tick(accepted);
      expect(player.progress.seeking, isFalse);
      expect(player.displayed, [target, accepted]);
      expect(player.reported, [target, target, accepted]);
      await tester.pump(const Duration(seconds: 3));
      expect(player.reported.length, 3);
    });
  }

  testWidgets('Android publishes the first seek immediately and coalesces a release burst', (tester) async {
    final player = _Player();
    await player.seek(target);
    expect(player.reported, [target]);
    await player.seek(const Duration(milliseconds: 117818));
    await player.seek(target);
    await tester.pump(const Duration(milliseconds: 20));
    expect(player.reported, [target]);
    await player.seek(minute);
    expect(player.displayed.last, minute);
    await tester.pump(const Duration(milliseconds: 16));
    expect(player.reported, [target, minute]);
    player.tick(minute);
    expect(player.reported, [target, minute, minute]);
  });

  testWidgets('a newer backward seek supersedes the old error, timeout and position', (tester) async {
    final player = _Player();
    final first = Completer<void>();
    final pending = player.progress.seek(target, (_) => first.future);
    await tester.pump(const Duration(seconds: 1));
    const latest = Duration(seconds: 20);
    await player.seek(latest);
    final check = expectLater(pending, throwsStateError);
    first.completeError(StateError('old seek'));
    await check;
    player.tick(target);
    await tester.pump(const Duration(milliseconds: 1100));
    expect(player.displayed, [target, latest]);
    expect(player.reported, [target, latest]);
    player.tick(latest);
    expect(player.progress.seeking, isFalse);
    expect(player.reported.last, latest);
  });

  testWidgets('timeout restores the latest raw position even when paused', (tester) async {
    final player = _Player();
    await player.seek(target);
    const last = Duration(seconds: 61);
    player.tick(last);
    await tester.pump(const Duration(milliseconds: 1999));
    expect(player.progress.position, target);
    await tester.pump(const Duration(milliseconds: 1));
    expect(player.progress.seeking, isFalse);
    expect(player.displayed, [target, last]);
    expect(player.reported, [target, last]);
  });

  testWidgets('a failed command rolls back immediately and only once', (tester) async {
    final player = _Player();
    await expectLater(
      player.progress.seek(target, (_) async => throw StateError('seek failed')),
      throwsStateError,
    );
    await tester.pump(const Duration(seconds: 3));
    expect(player.displayed, [target, minute]);
    expect(player.reported, [target, minute]);
  });

  testWidgets('Android coalesces position and buffer updates without slowing the UI', (tester) async {
    final player = _Player();
    for (var i = 0; i < 100; i++) {
      player.tick(Duration(milliseconds: 50 * i));
      player.progress.scheduleSync();
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(player.displayed.length, 100);
    final lastTick = player.actual;
    expect(player.reported, [lastTick]);
    player.progress.scheduleSync();
    await tester.pump(const Duration(seconds: 4));
    await player.seek(target);
    expect(player.reported.last, target);
    player.tick(target);
    await tester.pump(const Duration(seconds: 6));
    expect(player.reported, [lastTick, target, target]);
  });

  testWidgets('track switch clears seek and cancels delayed notifications', (tester) async {
    final player = _Player();
    await player.seek(target);
    player.progress.reset();
    player.tick(Duration.zero);
    expect(player.displayed.last, Duration.zero);
    player.progress.syncNow();
    player.progress.scheduleSync();
    player.progress.reset();
    await tester.pump(const Duration(seconds: 6));
    expect(player.reported, [target, Duration.zero]);
  });

  testWidgets('other platforms keep receiving normal progress after seeking', (tester) async {
    final player = _Player(android: false);
    await player.seek(target);
    player.tick(minute);
    player.tick(target);
    player.tick(target + const Duration(seconds: 1));
    expect(player.reported, [target, target, player.actual]);
  });
}
