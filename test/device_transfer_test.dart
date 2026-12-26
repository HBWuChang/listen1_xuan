import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:listen1_xuan/services/device_transfer.dart';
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
    bool tamper = false,
    bool cancel = false,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final peers = <WebSocket>[];
    final rooms = <int, List<WebSocket>>{};
    server.listen((request) async {
      final lane = int.parse(request.uri.pathSegments.first);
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
    Future<WebSocket> connect(int lane) =>
        WebSocket.connect('ws://127.0.0.1:${server.port}/$lane');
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
    final sender = DeviceTransfer(
      x,
      m,
      (_, index) {},
      tailDelay: const Duration(milliseconds: 100),
    );
    late DeviceTransfer receiver;
    receiver = DeviceTransfer(y, parsed, (count, index) {
      onSaved?.call(count);
      if (cancel) receiver.cancel();
    });
    Future<String> save() async => dir.path;
    try {
      final results = await Future.wait([
        sender.run(
          lanes: lanes,
          connect: connect,
          source: source,
          directory: save,
          copyText: (_) async => fail('unexpected'),
        ),
        receiver.run(
          lanes: lanes,
          connect: connect,
          directory: save,
          copyText: copy ?? (_) async => fail('unexpected'),
        ),
      ]).timeout(const Duration(seconds: 15));
      expect(results.first, isEmpty);
      if (m.isText) expect(results.last, isEmpty);
      return results.last;
    } finally {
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
      await transfer(
        TransferSource.memory('text', 'text', utf8.encode(text)),
        copy: (s) async {
          expect(s, text);
          await Future<void>.delayed(const Duration(milliseconds: 10));
          copied = true;
        },
      );
      expect(copied, isTrue);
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
