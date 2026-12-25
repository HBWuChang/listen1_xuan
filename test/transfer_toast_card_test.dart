import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:listen1_xuan/widgets/draggable_toast/draggable_toast.dart';
import 'package:listen1_xuan/widgets/transfer_toast_card.dart';
import 'package:listen1_xuan/widgets/motor_progress_indicator_xuan.dart';

void main() {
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
              const LinearProgressIndicator(value: 0.5),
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
