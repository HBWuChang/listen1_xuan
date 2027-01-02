import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:listen1_xuan/controllers/hyper_download_controller.dart';
import 'package:listen1_xuan/widgets/segmented_download_progress_indicator.dart';

// Flutter tests replace HttpClient. Only connect to the in-process HTTP fixture.
class _Loopback extends HttpOverrides {}

void main() {
  testWidgets(
    'update dialog shows downloaded suffix while first range is held',
    (tester) async {
      await tester.pumpWidget(const GetMaterialApp(home: Scaffold()));
      final controller = HyperDownloadController();
      const chunk = 1024 * 1024;
      late Completer<void> release;
      late Future<void> pending;
      late Directory directory;
      late HttpServer server;
      var completed = false;
      String? failure;
      await tester.runAsync(() async {
        final ready = Completer<void>();
        release = Completer<void>();
        directory = await Directory.systemTemp.createTemp();
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((request) async {
          final range = request.headers.value('range')!.substring(6).split('-');
          final start = int.parse(range.first), end = int.parse(range.last);
          final response = request.response
            ..statusCode = 206
            ..contentLength = end - start + 1;
          response.headers.set('etag', '"v1"');
          response.headers.set(
            'content-range',
            'bytes $start-$end/${chunk * 2}',
          );
          if (end == chunk - 1) await release.future;
          if (start == chunk) {
            await Future<void>.delayed(const Duration(milliseconds: 300));
          }
          response.add(Uint8List(end - start + 1));
          await response.close();
        });
        pending = HttpOverrides.runWithHttpOverrides(
          () => controller.downloadFile(
            url: 'http://127.0.0.1:${server.port}/fixture',
            savePath: '${directory.path}/file',
            onProgress: (p) {
              if ((p.ranges?.isNotEmpty ?? false) && !ready.isCompleted) {
                ready.complete();
              }
            },
            onComplete: () async {
              completed = true;
            },
            onFailed: (reason) {
              failure = reason;
              if (!ready.isCompleted) ready.completeError(reason);
            },
          ),
          _Loopback(),
        );
        await ready.future.timeout(const Duration(seconds: 5));
      });
      try {
        await tester.pumpAndSettle();
        final widget = tester.widget<SegmentedDownloadProgressIndicator>(
          find.byType(SegmentedDownloadProgressIndicator),
        );
        expect(widget.progress.ranges!.single.start, chunk);
        expect(widget.progress.received, greaterThan(0));
        expect(
          find.text(
            '进度: ${(widget.progress.fraction * 100).toStringAsFixed(2)}%',
          ),
          findsOneWidget,
        );
        expect(find.text('取消'), findsOneWidget);
      } finally {
        await tester.runAsync(() async {
          release.complete();
          await pending;
          await server.close(force: true);
          await directory.delete(recursive: true);
        });
        await tester.pumpAndSettle();
      }
      expect(failure, isNull);
      expect(completed, isTrue);
      expect(controller.progress.value.ranges!.single.received, 2 * chunk);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );
}
