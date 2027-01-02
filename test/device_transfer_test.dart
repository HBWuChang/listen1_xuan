import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:listen1_xuan/services/device_transfer.dart';
import 'package:listen1_xuan/services/device_transfer_worker.dart';
import 'package:listen1_xuan/services/paste_file_transfer.dart';

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('l1ft-test');
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });

  Future<List<String>> transfer(
    TransferSource source, {
    Future<void> Function(String)? copy,
    int lanes = 1,
    bool Function(int lane, int seq, WebSocket peer, Uint8List data)? intercept,
    void Function(int bytes)? onSaved,
    void Function(DeviceTransferProgress)? onSent,
    void Function(DeviceTransferProgress)? onReceived,
    bool tamper = false,
    bool cancel = false,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final peers = <WebSocket>[];
    final rooms = <int, List<WebSocket>>{};
    server.listen((request) async {
      final lane = int.parse(request.headers.value('X-Lane')!);
      final socket = await WebSocketTransformer.upgrade(request);
      final room = rooms.putIfAbsent(lane, () => []);
      room.add(socket);
      peers.add(socket);
      socket.listen(
        (data) {
          final other = room.firstWhere((p) => p != socket);
          if (data.length > 20 &&
              intercept?.call(
                    lane,
                    ByteData.sublistView(data).getUint32(0),
                    other,
                    data,
                  ) ==
                  true) {
            return;
          }
          if (tamper && data.length > 17) data[0] ^= 1;
          other.add(data);
        },
        onDone: () {
          for (final p in room) {
            p.close();
          }
        },
      );
      if (room.length == 2) {
        for (final peer in room) {
          peer.add('ready');
        }
      }
    });
    final url = 'ws://127.0.0.1:${server.port}/';
    final a = await X25519().newKeyPair(), b = await X25519().newKeyPair();
    final m = source.manifest;
    final parsed = TransferManifest.decode(m.encode());
    final x = await TransferKeys.derive(
      a,
      base64Encode((await b.extractPublicKey()).bytes),
      'id',
      m,
    );
    final y = await TransferKeys.derive(
      b,
      base64Encode((await a.extractPublicKey()).bytes),
      'id',
      parsed,
    );
    expect(x.room, y.room);
    final sender = DeviceTransferWorker();
    final receiver = DeviceTransferWorker();
    Future<String> save() async => dir.path;
    // Keep a direct receiver for the per-block deduplication assertion.
    // All other cases exercise worker-to-worker transfers.
    Future<List<String>> directReceiver() async {
      final batch = await PasteFileBatch.create(dir.path, [
        for (final entry in parsed.entries) entry.name,
      ]);
      late List<String> paths;
      try {
        await DeviceTransfer(y, parsed, (count, _) => onSaved!(count)).run(
          lanes: lanes,
          connect: (lane) =>
              WebSocket.connect(url, headers: {'X-Lane': '$lane'}),
          stagingPaths: batch.paths,
          commit: (_) async {
            paths = batch.publish();
          },
        );
        return paths;
      } finally {
        await batch.dispose();
      }
    }

    try {
      final results = await Future.wait([
        sender.run(
          keys: x,
          manifest: m,
          lanes: lanes,
          url: url,
          headers: const {},
          source: source,
          directory: save,
          copyText: (_) async => fail('unexpected'),
          progress: onSent ?? (_) {},
          tailDelay: const Duration(milliseconds: 100),
        ),
        if (onSaved != null)
          directReceiver()
        else
          receiver.run(
            keys: y,
            manifest: parsed,
            lanes: lanes,
            url: url,
            headers: const {},
            directory: save,
            copyText: copy ?? (_) async => fail('unexpected'),
            progress: (update) {
              onReceived?.call(update);
              if (cancel) receiver.cancel();
            },
          ),
      ]).timeout(const Duration(seconds: 15));
      expect(results.first, isEmpty);
      if (m.isText) expect(results.last, isEmpty);
      return results.last;
    } finally {
      sender.cancel();
      receiver.cancel();
      for (final peer in peers) {
        peer.close();
      }
      await server.close(force: true);
    }
  }

  test('lane count is bounded by settings and available work', () {
    final m = TransferManifest('files', [
      (name: 'a', size: DeviceTransfer.chunk * 80),
    ]);
    expect(DeviceTransfer.lanesFor(m, DeviceTransfer.defaultLanes), 16);
    expect(DeviceTransfer.lanesFor(m, 100), 64);
    expect(
      DeviceTransfer.lanesFor(
        TransferManifest('files', [(name: 'a', size: 1)]),
        64,
      ),
      1,
    );
  });

  test(
    'sliding window continues past a gap, retries twice on other lanes and ignores duplicates',
    () async {
      final bytes = Uint8List.fromList(
        List.generate(DeviceTransfer.chunk * 12 + 7, (i) => i % 253),
      );
      final attempts = <int>[];
      final saved = <int>[];
      var passedGap = false;
      await transfer(
        TransferSource.memory('image', 'parallel.png', bytes),
        lanes: 3,
        onSaved: saved.add,
        intercept: (lane, seq, peer, data) {
          if (seq == 0) {
            attempts.add(lane);
            return attempts.length <= 2;
          }
          if (seq == 1) peer.add(data);
          if (seq == 12 && attempts.length == 1) passedGap = true;
          return false;
        },
      );
      expect(passedGap, isTrue);
      expect(attempts.length, 3);
      expect(attempts[1], isNot(attempts.first));
      expect(saved.length, 13);
      expect(saved.last, bytes.length);
      expect(await File('${dir.path}/parallel.png').readAsBytes(), bytes);
    },
  );

  test(
    'a disconnected lane hands its outstanding blocks to remaining sockets',
    () async {
      final bytes = Uint8List(DeviceTransfer.chunk * 9 + 1);
      int? broken;
      await transfer(
        TransferSource.memory('image', 'recover.png', bytes),
        lanes: 3,
        intercept: (lane, seq, peer, data) {
          if (broken == null) {
            broken = lane;
            peer.close();
          }
          return lane == broken;
        },
      );
      expect(await File('${dir.path}/recover.png').length(), bytes.length);
    },
  );

  test(
    'multibyte clipboard text crossing chunk boundaries waits for copy',
    () async {
      final text = '中🙂文' * 220000;
      var copied = false;
      final updates = <DeviceTransferProgress>[];
      await transfer(
        TransferSource.memory('text', 'text', utf8.encode(text)),
        onReceived: updates.add,
        copy: (s) async {
          expect(s, text);
          await Future<void>.delayed(const Duration(milliseconds: 10));
          copied = true;
        },
      );
      expect(copied, isTrue);
      expect(updates.last.fraction, 1);
      expect(updates.every((u) => u.ranges == null), isTrue);
    },
  );

  test('clipboard failure cannot produce a final acknowledgement', () async {
    await expectLater(
      transfer(
        TransferSource.memory('text', 'text', [97]),
        copy: (_) async => throw StateError('denied'),
      ),
      throwsA(isNot(isA<TimeoutException>())),
    );
  });

  test(
    'multiple files, empty file, name collision and window boundaries',
    () async {
      final file = File('${dir.path}/测试.bin');
      final bytes = Uint8List.fromList(
        List.generate(DeviceTransfer.chunk * 4 + 13, (i) => i % 251),
      );
      await file.writeAsBytes(bytes);
      final empty = await File('${dir.path}/empty').create();
      final saved = await transfer(
        await TransferSource.files([file.path, empty.path]),
      );
      expect(saved, ['${dir.path}/测试(1).bin', '${dir.path}/empty(1)']);
      expect(await File('${dir.path}/测试(1).bin').readAsBytes(), bytes);
      expect(await File('${dir.path}/empty(1)').length(), 0);
    },
  );
  test('both workers show a later file before a missing first block', () async {
    final first = await File('${dir.path}/a').writeAsBytes(Uint8List(13));
    final second = await File('${dir.path}/b').writeAsBytes([1, 2, 3]);
    final sent = <DeviceTransferProgress>[];
    final received = <DeviceTransferProgress>[];
    var dropped = false;
    final saved = await transfer(
      await TransferSource.files([first.path, second.path]),
      lanes: 2,
      onSent: sent.add,
      onReceived: received.add,
      intercept: (lane, seq, peer, data) {
        if (seq == 0 && !dropped) {
          dropped = true;
          return true;
        }
        if (seq == 1) peer.add(data);
        return false;
      },
    );
    expect(await File(saved.last).readAsBytes(), [1, 2, 3]);
    for (final updates in [sent, received]) {
      expect(updates.first.bytes, 3);
      expect(updates.first.ranges, [(start: 13, endExclusive: 16)]);
      expect(updates.last.bytes, 16);
      expect(updates.last.ranges, [(start: 0, endExclusive: 16)]);
    }
  });

  test('empty transfers finish without a zero-length range', () async {
    final file = await File('${dir.path}/empty').create();
    final sent = <DeviceTransferProgress>[];
    final received = <DeviceTransferProgress>[];
    await transfer(
      await TransferSource.files([file.path]),
      onSent: sent.add,
      onReceived: received.add,
    );
    for (final updates in [sent, received]) {
      expect(updates.single.fraction, 1);
      expect(updates.single.ranges, isNull);
    }
  });

  test('workers throttle progress and deliver the final byte count', () async {
    final data = Uint8List(DeviceTransfer.chunk * 20 + 31);
    final sent = <DeviceTransferProgress>[];
    final received = <DeviceTransferProgress>[];
    await transfer(
      TransferSource.memory('image', 'progress.png', data),
      lanes: 4,
      onSent: sent.add,
      onReceived: received.add,
    );
    for (final updates in [sent, received]) {
      expect(updates.first.bytes, DeviceTransfer.chunk);
      expect(updates.last.bytes, data.length);
      for (final update in updates) {
        var covered = 0, previousEnd = -1;
        for (final range in update.ranges!) {
          expect(range.start, greaterThan(previousEnd));
          covered += range.endExclusive - range.start;
          previousEnd = range.endExclusive;
        }
        expect(covered, update.bytes);
      }
      for (var i = 1; i < updates.length; i++) {
        expect(updates[i].bytes, greaterThan(updates[i - 1].bytes));
        if (i < updates.length - 1) {
          expect(
            updates[i].elapsedMs - updates[i - 1].elapsedMs,
            greaterThanOrEqualTo(100),
          );
        }
      }
    }
  });

  test('a competing download cannot be overwritten during commit', () async {
    final existing = File('${dir.path}/shared.png');
    final saved = await transfer(
      TransferSource.memory('image', 'shared.png', [1, 2]),
      onReceived: (_) => existing.writeAsBytesSync([3, 4]),
    );
    expect(await existing.readAsBytes(), [3, 4]);
    expect(saved, ['${dir.path}/shared(1).png']);
    expect(await File(saved.single).readAsBytes(), [1, 2]);
  });

  test(
    'cancellation at the final block prevents publication and ACK',
    () async {
      final sent = <int>[];
      await expectLater(
        transfer(
          TransferSource.memory('image', 'cancelled.png', [1]),
          cancel: true,
          onSent: (update) => sent.add(update.bytes),
        ),
        throwsA(isA<HttpException>()),
      );
      expect(sent, isEmpty);
      expect(File('${dir.path}/cancelled.png').existsSync(), isFalse);
      expect(
        Directory(
          '${dir.path}/${PasteFileTransfer.stagingDirectoryName}',
        ).listSync(),
        isEmpty,
      );
    },
  );

  test('image uses a byte snapshot', () async {
    final bytes = Uint8List.fromList([1, 2, 3]);
    final source = TransferSource.memory('image', 'clip.png', bytes);
    bytes[0] = 5;
    expect(await transfer(source), ['${dir.path}/clip.png']);
    expect(await File('${dir.path}/clip.png').readAsBytes(), [1, 2, 3]);
  });
  for (final tamper in [true, false]) {
    test(
      tamper ? 'corruption is rejected' : 'cancellation rolls back',
      () async {
        await expectLater(
          transfer(
            TransferSource.memory(
              'image',
              'bad.png',
              Uint8List(DeviceTransfer.chunk + 1),
            ),
            tamper: tamper,
            cancel: !tamper,
          ),
          throwsA(isNot(isA<TimeoutException>())),
        );
        expect(File('${dir.path}/bad.png').existsSync(), isFalse);
        expect(
          Directory(
            '${dir.path}/${PasteFileTransfer.stagingDirectoryName}',
          ).listSync(),
          isEmpty,
        );
      },
    );
  }
  test('unsafe names and oversized clipboard offers rejected', () {
    for (final name in ['../a', r'..\a', 'a\n']) {
      expect(
        () => TransferManifest('files', [(name: name, size: 1)]),
        throwsFormatException,
      );
    }
    expect(
      () => TransferManifest('text', [(name: 'x', size: 5000000)]),
      throwsFormatException,
    );
  });
}
