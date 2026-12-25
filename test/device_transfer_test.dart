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

  Future<void> transfer(
    TransferSource source, {
    Future<void> Function(String)? copy,
    bool tamper = false,
    bool cancel = false,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final peers = <WebSocket>[];
    server.transform(WebSocketTransformer()).listen((socket) {
      peers.add(socket);
      socket.listen(
        (data) {
          final other = peers.firstWhere((p) => p != socket);
          if (tamper && data.length > 17) data[0] ^= 1;
          other.add(data);
        },
        onDone: () {
          for (final p in peers) {
            p.close();
          }
        },
      );
      if (peers.length == 2) {
        for (final peer in peers) {
          peer.add('ready');
        }
      }
    });
    Future<WebSocket> connect() =>
        WebSocket.connect('ws://127.0.0.1:${server.port}');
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
    final sender = DeviceTransfer(x, m, (_, index) {});
    late DeviceTransfer receiver;
    receiver = DeviceTransfer(y, parsed, (_, index) {
      if (cancel) receiver.cancel();
    });
    Future<String> save() async => dir.path;
    try {
      await Future.wait([
        sender.run(
          connect: connect,
          source: source,
          directory: save,
          copyText: (_) async => fail('unexpected'),
        ),
        receiver.run(
          connect: connect,
          directory: save,
          copyText: copy ?? (_) async => fail('unexpected'),
        ),
      ]).timeout(const Duration(seconds: 15));
    } finally {
      for (final peer in peers) {
        peer.close();
      }
      await server.close(force: true);
    }
  }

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
      await transfer(await TransferSource.files([file.path, empty.path]));
      expect(await File('${dir.path}/测试(1).bin').readAsBytes(), bytes);
      expect(await File('${dir.path}/empty(1)').length(), 0);
    },
  );
  test('image uses a byte snapshot', () async {
    final bytes = Uint8List.fromList([1, 2, 3]);
    final source = TransferSource.memory('image', 'clip.png', bytes);
    bytes[0] = 5;
    await transfer(source);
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
