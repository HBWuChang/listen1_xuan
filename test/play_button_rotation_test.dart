import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:listen1_xuan/controllers/desktop_effects.dart';
import 'package:listen1_xuan/pages/play/play_button_rotation.dart';

Widget ring({bool visible = true, bool running = true}) => PlayButtonRotation(
  visible: visible,
  running: running,
  duration: const Duration(seconds: 1),
  curve: Curves.linear,
  child: const SizedBox.square(dimension: 32),
);

void main() {
  test('only inactive windows respect the optional effects setting', () {
    for (final setting in [true, false]) {
      for (final state in AppLifecycleState.values) {
        expect(
          disableDesktopEffects(state, setting),
          state == AppLifecycleState.inactive ? setting : state != AppLifecycleState.resumed,
        );
      }
    }
  });

  testWidgets('paused, resumed and unmounted ring schedules frames only while running', (tester) async {
    await tester.pumpWidget(ring(running: false));
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(ring());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    double angleCos() => tester.widget<Transform>(find.byType(Transform)).transform.entry(0, 0);
    expect(angleCos(), closeTo(0, 0.001));
    await tester.pumpWidget(ring(running: false));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(ring());
    await tester.pump();
    expect(angleCos(), closeTo(0, 0.001));
    await tester.pump(const Duration(milliseconds: 250));
    expect(angleCos(), closeTo(-1, 0.001));
    await tester.pumpWidget(const SizedBox());
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('fade can reverse and a fully hidden ring releases its ticker', (tester) async {
    await tester.pumpWidget(ring(visible: false));
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(ring());
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpWidget(ring(visible: false));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(Transform), findsOneWidget);
    await tester.pumpWidget(ring());
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.binding.transientCallbackCount, 1);
    await tester.pumpWidget(ring(visible: false));
    await tester.pumpAndSettle();
    expect(find.byType(Transform), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(ring());
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.binding.transientCallbackCount, 1);
    await tester.pumpWidget(const SizedBox());
  });
}
