import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:listen1_xuan/widgets/motor_progress_indicator_xuan.dart';

class _ArcCanvas extends Fake implements Canvas {
  final caps = <StrokeCap>[];

  @override
  void drawArc(
    Rect rect,
    double startAngle,
    double sweepAngle,
    bool useCenter,
    Paint paint,
  ) {
    caps.add(paint.strokeCap);
  }
}

void main() {
  testWidgets(
    'track and value arcs share round defaults and respect overrides',
    (tester) async {
      Future<void> check(
        double? value,
        StrokeCap expected, {
        StrokeCap? themeCap,
        StrokeCap? cap,
        bool adaptive = false,
      }) async {
        await tester.pumpWidget(
          ProgressIndicatorTheme(
            data: ProgressIndicatorThemeData(strokeCap: themeCap),
            child: adaptive
                ? MotorCircularProgressIndicator.adaptive(
                    value: value,
                    strokeCap: cap,
                    backgroundColor: Colors.grey,
                  )
                : MotorCircularProgressIndicator(
                    value: value,
                    strokeCap: cap,
                    backgroundColor: Colors.grey,
                  ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        final painter = tester
            .widget<CustomPaint>(find.byType(CustomPaint))
            .painter!;
        final canvas = _ArcCanvas();
        painter.paint(canvas, const Size.square(36));
        expect(canvas.caps, [expected, expected]);
      }

      await check(0.4, StrokeCap.round);
      await check(null, StrokeCap.round);
      await check(0.8, StrokeCap.round, adaptive: true);
      await check(0.5, StrokeCap.square, themeCap: StrokeCap.square);
      await check(
        0.5,
        StrokeCap.butt,
        themeCap: StrokeCap.square,
        cap: StrokeCap.butt,
        adaptive: true,
      );
    },
  );
}
