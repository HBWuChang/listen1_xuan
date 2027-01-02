import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:listen1_xuan/services/playback_progress.dart';
import 'package:material_wave_slider/material_wave_slider.dart';

Widget _slider({
  WaveRenderMode mode = WaveRenderMode.shader,
  bool paused = false,
  bool flattenOnDrag = false,
  bool landscape = false,
  double pixelRatio = 2,
  double progress = 0.75,
  ValueChanged<double>? onChanged,
}) {
  return MediaQuery(
    data: MediaQueryData(devicePixelRatio: pixelRatio),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: SizedBox(
          width: 240,
          child: SliderTheme(
            data: SliderThemeData(
              activeTrackColor: const Color(0xC0FF0000),
              trackHeight: landscape ? 2.5 : 2,
            ),
            child: MaterialWaveSlider(
              height: landscape ? 20 : 30,
              amplitude: landscape ? null : 4,
              velocity: landscape ? 2600 : 1800,
              value: progress,
              paused: paused,
              transitionOnChange: flattenOnDrag,
              renderMode: mode,
              onChanged: onChanged ?? (_) {},
            ),
          ),
        ),
      ),
    ),
  );
}

final _track = find.descendant(
  of: find.byType(MaterialWaveSlider),
  matching: find.byType(CustomPaint),
);

Future<Uint8List> _pixels(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.ancestor(of: _track, matching: find.byType(RepaintBoundary)).first,
  );
  final data = await tester.runAsync(() async {
    final image = await boundary.toImage(
      pixelRatio: MediaQuery.devicePixelRatioOf(tester.element(_track)),
    );
    try {
      return (await image.toByteData())!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  });
  return data!;
}

PaintPattern get _paintsWaveShader => paints
  ..something(
    (method, args) =>
        method == #drawRect && (args.last as Paint).shader is ui.FragmentShader,
  );

void main() {
  testWidgets('shader paints the played band and advances left like the path', (
    tester,
  ) async {
    await tester.pumpWidget(_slider());
    await tester.pump();
    expect(_track, _paintsWaveShader);
    final start = await _pixels(tester);
    int alpha(Uint8List data, int x, int y) => data[(y * 480 + x) * 4 + 3];

    // First crest, zero crossing, and the unplayed region, in physical pixels.
    expect(alpha(start, 15, 38), closeTo(192, 1));
    expect(alpha(start, 30, 30), closeTo(192, 1));
    expect(alpha(start, 375, 38), 0);

    await tester.pump(const Duration(milliseconds: 450));
    final shifted = await _pixels(tester);
    expect(alpha(shifted, 15, 38), 0);
    expect(alpha(shifted, 15, 30), closeTo(192, 1));

    await tester.pumpWidget(_slider(mode: WaveRenderMode.path));
    expect(_track, paints..path());
    final reference = await _pixels(tester);
    var difference = 0;
    var total = 0;
    for (var i = 3; i < reference.length; i += 4) {
      difference += (reference[i] - shifted[i]).abs();
      total += reference[i];
    }
    expect(difference / total, lessThan(0.12));

    await tester.pumpWidget(_slider());
    await tester.pump();
    expect(_track, _paintsWaveShader);
  });

  testWidgets('landscape stroke keeps its width at 1x and 3x', (tester) async {
    for (final scale in [1, 3]) {
      await tester.pumpWidget(
        _slider(landscape: true, pixelRatio: scale.toDouble(), progress: 1),
      );
      await tester.pump();
      expect(_track, _paintsWaveShader);
      final pixels = await _pixels(tester);
      // Fractional coverage of the translucent stroke near a peak and on a
      // slope. A diagonal stroke covers a taller column than a level one.
      double columnHeight(int x) {
        var alpha = 0;
        for (var y = 0; y < 20 * scale; y++) {
          alpha += pixels[(y * 240 * scale + x * scale) * 4 + 3];
        }
        return alpha / (192 * scale);
      }

      expect(columnHeight(5), closeTo(2.5, 0.1));
      expect(columnHeight(10), closeTo(2.82, 0.12));
      expect(columnHeight(235), closeTo(2.5, 0.1));
    }
  });

  testWidgets('pause flattens and stops frames, resume restores the shader', (
    tester,
  ) async {
    await tester.pumpWidget(_slider());
    await tester.pump();
    await tester.pumpWidget(_slider(paused: true));
    await tester.pumpAndSettle();
    expect(
      _track,
      paints..line(p1: const Offset(0, 15), p2: const Offset(180, 15)),
    );
    expect(tester.binding.transientCallbackCount, 0);

    await tester.pumpWidget(_slider());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(_track, _paintsWaveShader);

    await tester.pumpWidget(_slider(progress: 0));
    expect(_track, paintsNothing);
  });

  testWidgets('release holds the new position until the delayed player confirms it', (tester) async {
    const start = Duration(minutes: 1);
    const target = Duration(minutes: 2);
    final shown = start.obs;
    final progress = PlaybackProgress(
      isAndroid: true,
      readPosition: () => start,
      onPosition: (position) => shown.value = position,
      publish: () {},
    );
    await tester.pumpWidget(StreamBuilder<Duration>(
      stream: shown.stream,
      initialData: shown.value,
      builder: (_, snapshot) => _slider(
        paused: true,
        progress: snapshot.data!.inMilliseconds / 240000,
        onChanged: (value) {
          progress.seek(Duration(milliseconds: (value * 240000).round()), (_) async {});
        },
      ),
    ));
    await tester.pumpAndSettle();
    expect(_track, paints..line(p2: const Offset(60, 15)));
    final gesture = await tester.startGesture(tester.getTopLeft(_track) + const Offset(60, 15));
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(_track, paints..line(p2: const Offset(120, 15)));
    progress.handlePosition(start);
    await tester.pump(const Duration(milliseconds: 80));
    expect(_track, paints..line(p2: const Offset(120, 15)));
    progress.handlePosition(target);
    await tester.pump();
    expect(_track, paints..line(p2: const Offset(120, 15)));
  });

  for (final flatten in [true, false]) {
    testWidgets('drag seeks on release, flattenOnDrag=$flatten', (
      tester,
    ) async {
      final changes = <double>[];
      await tester.pumpWidget(
        _slider(flattenOnDrag: flatten, onChanged: changes.add),
      );
      await tester.pump();
      final gesture = await tester.startGesture(tester.getCenter(_track));
      await gesture.moveBy(const Offset(-60, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(changes, isEmpty);
      if (flatten) {
        expect(_track, paints..line(p2: const Offset(60, 15)));
      } else {
        expect(_track, _paintsWaveShader);
      }
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(changes, [0.25]);
      expect(_track, _paintsWaveShader);
    });
  }
}
