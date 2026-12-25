import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;

import 'paste_file_transfer.dart';

typedef TransferEntry = ({String name, int size});

class TransferManifest {
  final String kind;
  final List<TransferEntry> entries;
  bool get isText => kind == 'text';
  int get size => entries.fold(0, (sum, item) => sum + item.size);
  TransferManifest(this.kind, this.entries) {
    if (!['text', 'image', 'files'].contains(kind) ||
        entries.isEmpty ||
        entries.length > 128 ||
        (kind != 'files' && entries.length != 1) ||
        (isText && size > 4 * 1024 * 1024) ||
        entries.any(
          (e) =>
              e.size < 0 ||
              e.name.isEmpty ||
              e.name.length > 255 ||
              RegExp(r'[\\/\x00-\x1f\x7f]').hasMatch(e.name),
        )) {
      throw const FormatException('Invalid transfer');
    }
  }

  String encode() => jsonEncode([
    kind,
    for (final e in entries) [e.name, e.size],
  ]);
  factory TransferManifest.decode(String value) {
    final data = jsonDecode(value) as List;
    return TransferManifest(data.first as String, [
      for (final e in data.skip(1)) (name: e[0] as String, size: e[1] as int),
    ]);
  }
}

class TransferSource {
  final TransferManifest manifest;
  final List<String> paths;
  final Uint8List? bytes;
  TransferSource._(this.manifest, this.paths, this.bytes);
  factory TransferSource.memory(String kind, String name, List<int> bytes) =>
      TransferSource._(
        TransferManifest(kind, [(name: name, size: bytes.length)]),
        const [],
        Uint8List.fromList(bytes),
      );

  static Future<TransferSource> files(List<String> paths) async {
    final copy = List<String>.unmodifiable(paths);
    return TransferSource._(
      TransferManifest('files', [
        for (final path in copy)
          (name: p.basename(path), size: await File(path).length()),
      ]),
      copy,
      null,
    );
  }
}

// One ephemeral key pair per offer. Only the two endpoints learn the room
// identifier. Bind the approved manifest and task id to the session keys.
class TransferKeys {
  final String room;
  final SecretKey key;
  TransferKeys._(this.room, this.key);
  static Future<TransferKeys> derive(
    SimpleKeyPair pair,
    String publicKey,
    String id,
    TransferManifest manifest,
  ) async {
    final remote = base64Decode(publicKey);
    if (remote.length != 32) throw const FormatException('Invalid public key');
    final shared = await X25519().sharedSecretKey(
      keyPair: pair,
      remotePublicKey: SimplePublicKey(remote, type: KeyPairType.x25519),
    );
    if ((await shared.extractBytes()).every((b) => b == 0)) {
      throw const FormatException('Invalid exchange');
    }
    final material = await Hkdf(hmac: Hmac.sha256(), outputLength: 64)
        .deriveKey(
          secretKey: shared,
          nonce: utf8.encode(id),
          info: utf8.encode('l1ft-v1:${manifest.encode()}'),
        );
    final bytes = await material.extractBytes();
    return TransferKeys._(
      bytes.take(32).map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
      SecretKey(bytes.sublist(32)),
    );
  }
}

class DeviceTransfer {
  static const chunk = 512 * 1024;
  static const window = 4;
  final _cipher = Chacha20.poly1305Aead();
  final TransferKeys keys;
  final TransferManifest manifest;
  final void Function(int bytes, int index) progress;
  DeviceTransfer(this.keys, this.manifest, this.progress);
  WebSocket? _socket;
  late StreamIterator<dynamic> _input;
  bool cancelled = false;
  int _sequence = 0, _count = 0;

  void cancel() {
    cancelled = true;
    _socket?.close();
  }

  Future<dynamic> _next() async {
    if (cancelled ||
        !await _input.moveNext().timeout(const Duration(seconds: 45))) {
      throw const HttpException('Relay disconnected');
    }
    return _input.current;
  }

  // Distinct nonce spaces for data and cumulative acknowledgements.
  Uint8List _nonce(bool ack) =>
      (ByteData(12)
            ..setUint32(0, ack ? 1 : 0)
            ..setUint64(4, _sequence))
          .buffer
          .asUint8List();

  Future<void> _write(List<int> bytes, {bool ack = false}) async {
    final box = await _cipher.encrypt(
      bytes,
      secretKey: keys.key,
      nonce: _nonce(ack),
    );
    if (cancelled) throw const HttpException('Cancelled');
    _socket!.add(box.concatenation(nonce: false));
  }

  Future<List<int>> _read(int size, {bool ack = false}) async {
    final frame = await _next();
    if (frame is! List<int> || frame.length != size + 16) {
      throw const FormatException('Invalid frame');
    }
    final box = SecretBox(
      frame.sublist(0, size),
      nonce: _nonce(ack),
      mac: Mac(frame.sublist(size)),
    );
    return _cipher.decrypt(box, secretKey: keys.key);
  }

  bool _last(int index, int offset) =>
      index == manifest.entries.length - 1 &&
      offset == manifest.entries.last.size;

  Future<void> _send(TransferSource source) async {
    for (var i = 0; i < manifest.entries.length; i++) {
      final length = manifest.entries[i].size;
      final file = source.bytes == null
          ? await File(source.paths[i]).open()
          : null;
      try {
        if (file != null && await file.length() != length) {
          throw const FormatException('File changed');
        }
        var offset = 0;
        do {
          final size = min(chunk, length - offset);
          final data = file == null
              ? Uint8List.sublistView(source.bytes!, offset, offset + size)
              : await file.read(size);
          if (data.length != size) throw const FormatException('File changed');
          await _write(data);
          offset += size;
          _sequence++;
          _count += size;
          final last = _last(i, offset);
          if (last || _sequence % window == 0) {
            final ack = await _read(1, ack: true);
            if (ack.single != (last ? 1 : 0)) {
              throw const FormatException('Invalid acknowledgement');
            }
            progress(_count, i);
          }
        } while (offset < length);
      } finally {
        await file?.close();
      }
    }
  }

  Stream<List<int>> _receive(int index) async* {
    final length = manifest.entries[index].size;
    var offset = 0;
    do {
      final size = min(chunk, length - offset);
      yield await _read(size);
      offset += size;
      _sequence++;
      _count += size;
      progress(_count, index);
      if (!_last(index, offset) && _sequence % window == 0) {
        await _write([0], ack: true);
      }
    } while (offset < length);
  }

  Future<void> run({
    required Future<WebSocket> Function() connect,
    TransferSource? source,
    required Future<String> Function() directory,
    required Future<void> Function(String) copyText,
  }) async {
    final pending = connect();
    try {
      _socket = await pending.timeout(
        const Duration(seconds: 20),
        onTimeout: () {
          unawaited(
            pending.then<void>((ws) {
              ws.close();
            }, onError: (_) {}),
          );
          throw TimeoutException('Connect timeout');
        },
      );
      if (cancelled) return;
      _input = StreamIterator(_socket!);
      if (await _next() != 'ready') {
        throw const FormatException('Invalid relay');
      }
      if (source != null) {
        await _send(source);
      } else {
        if (manifest.isText) {
          final text = await utf8.decoder.bind(_receive(0)).join();
          if (cancelled) return;
          await copyText(text);
        } else {
          await PasteFileTransfer.receiveBatch(
            saveDir: await directory(),
            entries: manifest.entries,
            read: _receive,
            isCancelled: () => cancelled,
          );
        }
        // A final authenticated acknowledgement follows publication, never just receipt.
        await _write([1], ack: true);
      }
    } finally {
      await _socket?.close();
    }
  }
}
