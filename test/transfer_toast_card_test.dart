import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:listen1_xuan/services/device_transfer_worker.dart';
import 'package:listen1_xuan/widgets/draggable_toast/draggable_toast.dart';
import 'package:listen1_xuan/widgets/segmented_download_progress_indicator.dart';
import 'package:listen1_xuan/widgets/transfer_toast_card.dart';
import 'package:listen1_xuan/widgets/motor_progress_indicator_xuan.dart';

void main() {
  testWidgets(
    'transfer bar preserves gaps and falls back for waiting and text',
    (tester) async {
      Future<void> show(DeviceTransferProgress? progress) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TransferProgressBar(progress: progress)),
        ),
      );

      final linear = find.byType(LinearProgressIndicator);
      await show(null);
      expect(tester.widget<LinearProgressIndicator>(linear).value, isNull);
      final height = tester.getSize(linear).height;
      await show(
        const DeviceTransferProgress(
          bytes: 30,
          total: 100,
          index: 1,
          elapsedMs: 100,
          ranges: [
            (start: 0, endExclusive: 10),
            (start: 80, endExclusive: 100),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final bar = find.byType(SegmentedDownloadProgressIndicator);
      final widget = tester.widget<SegmentedDownloadProgressIndicator>(bar);
      expect(tester.getSize(bar).height, height);
      expect(widget.renderMode, DownloadRenderMode.shader);
      expect(widget.progress.fraction, 0.3);
      expect(
        widget.progress.ranges!.map(
          (r) => (r.start, r.endExclusive, r.received),
        ),
        [(0, 10, 10), (80, 100, 20)],
      );
      await show(
        const DeviceTransferProgress(
          bytes: 30,
          total: 100,
          index: 0,
          elapsedMs: 100,
        ),
      );
      expect(tester.widget<LinearProgressIndicator>(linear).value, 0.3);
    },
  );

  testWidgets('collapsed transfer ring tracks progress around the same icon', (
    tester,
  ) async {
    final progress = ValueNotifier<double?>(null);
    addTearDown(progress.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DraggableMotorToast(
            initialDisplayDuration: Duration.zero,
            icon: ValueListenableBuilder<double?>(
              valueListenable: progress,
              builder: (_, value, _) => TransferProgressIcon(value: value),
            ),
            builder: (_, _) => const Text('传输中'),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final ring = find.byType(MotorCircularProgressIndicator);
    final icon = find.byIcon(Icons.swap_vert_rounded);
    for (final value in <double?>[null, 0.25, 0.8, 1]) {
      progress.value = value;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.widget<MotorCircularProgressIndicator>(ring).value, value);
      expect(tester.getCenter(ring), tester.getCenter(icon));
      expect(
        tester.getSize(ring).width,
        greaterThan(tester.getSize(icon).width),
      );
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Android receive toast measures before showing the confirmation',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: Scaffold(
            body: DraggableMotorToast(
              builder: (_, _) => TransferToastCard('来自 Android', [
                const Text('2 个文件 · 32 MiB'),
                const Text('很长的文件名称.jpg、另一个文件名称.png', maxLines: 2),
                const Text('30 秒内未确认将自动拒绝'),
                FilledButton(onPressed: () {}, child: const Text('接收')),
              ]),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      expect(find.text('接收').hitTestable(), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('receive progress can wrap after the initial measurement', (
    tester,
  ) async {
    final message = ValueNotifier('正在确认接收…');
    addTearDown(message.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: Scaffold(
          body: DraggableMotorToast(
            builder: (_, _) => TransferToastCard('接收自 Android', [
              const TransferProgressBar(
                progress: DeviceTransferProgress(
                  bytes: 50,
                  total: 100,
                  index: 0,
                  elapsedMs: 100,
                  ranges: [(start: 50, endExclusive: 100)],
                ),
              ),
              const SizedBox(height: 6),
              ValueListenableBuilder<String>(
                valueListenable: message,
                builder: (_, value, _) => TransferStatusText(value),
              ),
              TextButton(onPressed: () {}, child: const Text('取消')),
            ]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final initial = tester.getRect(find.text('取消'));
    message.value = '正在连接中转服务…';
    await tester.pump();
    expect(tester.takeException(), isNull);
    message.value = '10/100 · 123.4 MiB / 256.0 MiB · 8.3 MiB/s';
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.text('取消')), initial);
    expect(find.text('取消').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
