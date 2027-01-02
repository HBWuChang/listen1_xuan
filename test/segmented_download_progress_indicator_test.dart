import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:listen1_xuan/widgets/segmented_download_progress_indicator.dart';
import 'package:xuan_downloader/xuan_downloader.dart';

const partial = DownloadProgress(
  50,
  100,
  0,
  ranges: [
    DownloadRange(0, 20, 20),
    DownloadRange(30, 60, 10),
    DownloadRange(70, 90, 20),
  ],
);

Widget example(
  DownloadProgress progress, {
  DownloadRenderMode mode = DownloadRenderMode.shader,
  TextDirection direction = TextDirection.ltr,
}) {
  return MediaQuery(
    data: const MediaQueryData(),
    child: Directionality(
      textDirection: direction,
      child: Center(
        child: ProgressIndicatorTheme(
          data: const ProgressIndicatorThemeData(
            color: Colors.black,
            linearTrackColor: Colors.white,
          ),
          child: SizedBox(
            width: 200,
            child: SegmentedDownloadProgressIndicator(
              progress: progress,
              renderMode: mode,
            ),
          ),
        ),
      ),
    ),
  );
}

final track = find.descendant(
  of: find.byType(SegmentedDownloadProgressIndicator),
  matching: find.byType(CustomPaint),
);

Future<List<int>> samples(WidgetTester tester, List<int> xs) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.ancestor(of: track, matching: find.byType(RepaintBoundary)).first,
  );
  final result = await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final data = (await image.toByteData())!;
      return [for (final x in xs) data.getUint8((3 * image.width + x) * 4)];
    } finally {
      image.dispose();
    }
  });
  return result!;
}

void main() {
  for (final mode in DownloadRenderMode.values) {
    testWidgets('$mode uses real offsets, active prefixes, gaps and RTL', (
      tester,
    ) async {
      await tester.pumpWidget(example(partial, mode: mode));
      await tester.pumpAndSettle();
      if (mode == DownloadRenderMode.shader) {
        expect(
          track,
          paints..something(
            (name, args) =>
                name == #drawRRect &&
                (args.last as Paint).shader is ui.FragmentShader,
          ),
        );
      } else {
        expect(track, paints..rect());
      }
      expect(
        tester
            .getSemantics(find.byType(SegmentedDownloadProgressIndicator))
            .value,
        '50%',
      );
      const xs = [10, 50, 70, 82, 130, 160, 190];
      final values = await samples(tester, xs);
      expect(values, [0, 255, closeTo(115, 1), 255, 255, 0, 255]);
      await tester.pumpWidget(
        example(partial, mode: mode, direction: TextDirection.rtl),
      );
      expect(await samples(tester, [for (final x in xs) 199 - x]), values);
      expect(tester.binding.transientCallbackCount, 0);
    });
  }

  testWidgets('fragmented resume renders every range and clears old uniforms', (
    tester,
  ) async {
    for (final count in [16, 20, 1]) {
      final data = DownloadProgress(
        count * 2,
        100,
        0,
        ranges: [
          for (var i = 0; i < count; i++) DownloadRange(i * 5, i * 5 + 2, 2),
        ],
      );
      await tester.pumpWidget(example(data));
      await tester.pumpAndSettle();
      expect(await samples(tester, [12, 152, 192]), [
        count > 1 ? 0 : 255,
        count >= 16 ? 0 : 255,
        count == 20 ? 0 : 255,
      ]);
    }
  });

  testWidgets(
    'unknown sizes and single-stream fallback keep material behavior',
    (tester) async {
      await tester.pumpWidget(example(partial));
      await tester.pump();
      for (final size in [-1, 100]) {
        await tester.pumpWidget(example(DownloadProgress(25, size, 0)));
        final indicator = tester.widget<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        );
        expect(indicator.value, size < 0 ? null : 0.25);
      }
    },
  );
}
