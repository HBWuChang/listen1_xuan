import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:listen1_xuan/widgets/device_transfer_quota.dart';
import 'package:listen1_xuan/widgets/motor_progress_indicator_xuan.dart';

void main() {
  testWidgets(
    'quota ring shows the tighter limit and explains both estimates',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeviceTransferQuota(
              loadUsage: () async => {
                'requestLimit': 100000,
                'requests': 5000,
                'durationLimit': 13000,
                'duration': 9750,
              },
            ),
          ),
        ),
      );
      await tester.pump();
      final ring = find.byType(MotorCircularProgressIndicator);
      expect(tester.widget<MotorCircularProgressIndicator>(ring).value, 0.25);
      await tester.tap(ring);
      await tester.pumpAndSettle();
      expect(find.textContaining('25.0%'), findsOneWidget);
      expect(find.textContaining('95000 / 100000'), findsOneWidget);
      expect(find.textContaining('3250.0 / 13000'), findsOneWidget);
    },
  );
  testWidgets(
    'quota failure offers retry instead of showing false remaining usage',
    (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeviceTransferQuota(
              loadUsage: () async {
                if (calls++ == 0) throw StateError('offline');
                return {
                  'requestLimit': 100000,
                  'requests': 100001,
                  'durationLimit': 13000,
                  'duration': 0,
                };
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(MotorCircularProgressIndicator), findsNothing);
      await tester.tap(find.byIcon(Icons.help_outline));
      await tester.pump();
      await tester.pump();
      expect(
        tester
            .widget<MotorCircularProgressIndicator>(
              find.byType(MotorCircularProgressIndicator),
            )
            .value,
        0,
      );
    },
  );
}
