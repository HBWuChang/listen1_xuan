import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;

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
          info: utf8.encode('l1ft-v2:${manifest.encode()}'),
        );
    final bytes = await material.extractBytes();
    return TransferKeys._(
      bytes.take(32).map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
      SecretKey(bytes.sublist(32)),
    );
  }
}

typedef _Block = ({int file, int offset, int size});

class _Pending {
  _Pending(this.frame, this.block);
  final Uint8List frame;
  final _Block block;
  int attempts = 0;
  int sent = 0;
  int lane = -1;
}

class DeviceTransfer {
  static const chunk = 256 * 1024;
  static const defaultLanes = 16;
  static const maxLanes = 64;
  static const _window = 64; // At most 16 MiB of unique unacknowledged payload.
  static const _perLane = 4;
  static const _finalAck = 0xffffffff;

  static int lanesFor(TransferManifest manifest, int requested) {
    if (manifest.isText) return 1;
    return min(requested.clamp(1, maxLanes), _blocks(manifest));
  }

  static int _blocks(TransferManifest m) => m.entries.fold(
    0,
    (total, e) => total + max(1, (e.size + chunk - 1) ~/ chunk),
  );

  final _cipher = Chacha20.poly1305Aead();
  final TransferKeys keys;
  final TransferManifest manifest;
  final void Function(int bytes, int index) progress;
  final Duration tailDelay;
  DeviceTransfer(
    this.keys,
    this.manifest,
    this.progress, {
    this.tailDelay = const Duration(seconds: 2),
  });

  final clock = Stopwatch();
  final _events = StreamController<(int, Object?)>();
  final _opened = <int, WebSocket>{};
  final _ready = <int, WebSocket>{};
  final _pending = <int, _Pending>{};
  final _load = <int, int>{};
  late final int _total = _blocks(manifest);
  bool cancelled = false, _finished = false;
  int _remaining = 0, _bytes = 0, _next = 0, _lastProgress = 0;
  int get _now => clock.elapsedMilliseconds;

  void cancel() {
    cancelled = true;
    if (!_finished) _events.add((-1, null));
  }

  _Block _block(int seq) {
    for (var i = 0; i < manifest.entries.length; i++) {
      final length = manifest.entries[i].size;
      final count = max(1, (length + chunk - 1) ~/ chunk);
      if (seq < count) {
        final offset = seq * chunk;
        return (file: i, offset: offset, size: min(chunk, length - offset));
      }
      seq -= count;
    }
    throw const FormatException('Invalid block');
  }

  // The same encrypted block may travel over multiple lanes. A retry never
  // reads the source again. ACKs and data have disjoint nonce domains.
  Uint8List _nonce(int seq, bool ack) =>
      (ByteData(12)
            ..setUint32(0, ack ? 1 : 0)
            ..setUint64(4, seq))
          .buffer
          .asUint8List();

  Future<Uint8List> _seal(int seq, List<int> bytes, {bool ack = false}) async {
    final box = await _cipher.encrypt(
      bytes,
      secretKey: keys.key,
      nonce: _nonce(seq, ack),
    );
    final frame = Uint8List(4 + bytes.length + 16);
    ByteData.sublistView(frame).setUint32(0, seq);
    frame.setRange(4, 4 + bytes.length, box.cipherText);
    frame.setRange(4 + bytes.length, frame.length, box.mac.bytes);
    return frame;
  }

  Future<List<int>> _open(Uint8List frame, int seq, int size, bool ack) async {
    if (frame.length != size + 20) {
      throw const FormatException('Invalid block length');
    }
    return _cipher.decrypt(
      SecretBox(
        Uint8List.sublistView(frame, 4, 4 + size),
        nonce: _nonce(seq, ack),
        mac: Mac(Uint8List.sublistView(frame, 4 + size)),
      ),
      secretKey: keys.key,
    );
  }

  Future<void> _join(int lane, Future<WebSocket> Function(int) connect) async {
    try {
      final socket = await connect(lane);
      if (_finished || cancelled) {
        await socket.close();
        return;
      }
      _opened[lane] = socket;
      await for (final data in socket) {
        if (_finished) break;
        _events.add((lane, data));
      }
    } catch (_) {
      // Other lanes continue, including when only one peer could connect.
    } finally {
      if (!_finished) _events.add((lane, null));
    }
  }

  Stream<(int, Uint8List)> _messages() async* {
    await for (final (lane, data) in _events.stream) {
      if (cancelled) throw const HttpException('Cancelled');
      if (data == 'ready') {
        if (!_opened.containsKey(lane)) continue;
        _ready[lane] = _opened[lane]!;
        if (!clock.isRunning) clock.start();
      } else if (data == null && lane >= 0) {
        _ready.remove(lane);
        _opened.remove(lane);
        if (--_remaining == 0) throw const HttpException('No usable lanes');
      } else if (data is Uint8List &&
          data.length >= 20 &&
          _ready.containsKey(lane)) {
        yield (lane, data);
        continue;
      }
      if (_now - _lastProgress > 45000) throw TimeoutException('No progress');
      if (_ready.isNotEmpty) yield (-1, Uint8List(0));
    }
  }

  int? _select({int avoid = -1, bool rescue = false}) {
    int? best;
    for (final id in _ready.keys) {
      if (id == avoid && _ready.length > 1) continue;
      final load = _load[id] ?? 0;
      if (load < _perLane + (rescue ? 1 : 0) &&
          (best == null || load < (_load[best] ?? 0))) {
        best = id;
      }
    }
    return best;
  }

  void _dispatch(int lane, _Pending part) {
    if (part.lane >= 0) _load[part.lane] = _load[part.lane]! - 1;
    part.lane = lane;
    part.sent = _now;
    part.attempts++;
    _load[lane] = (_load[lane] ?? 0) + 1;
    _ready[lane]!.add(part.frame);
  }

  Future<void> _send(TransferSource source) async {
    RandomAccessFile? file;
    var index = -1;
    try {
      await for (final (id, frame) in _messages()) {
        if (id >= 0) {
          final seq = ByteData.sublistView(frame).getUint32(0);
          await _open(frame, seq, 0, true);
          if (seq == _finalAck) {
            progress(manifest.size, manifest.entries.length - 1);
            return;
          }
          final part = _pending.remove(seq);
          if (part != null) {
            _load[part.lane] = _load[part.lane]! - 1;
            _bytes += part.block.size;
            _lastProgress = _now;
            progress(_bytes, part.block.file);
          }
        }
        // An ACK immediately frees one slot. No batch-wide barrier.
        while (_pending.length < _window && _next < _total && !cancelled) {
          final lane = _select();
          if (lane == null) break;
          final block = _block(_next);
          if (source.bytes == null && index != block.file) {
            await file?.close();
            index = block.file;
            file = await File(source.paths[index]).open();
            if (await file.length() != manifest.entries[index].size) {
              throw const FormatException('File changed');
            }
          }
          final bytes = file == null
              ? Uint8List.sublistView(
                  source.bytes!,
                  block.offset,
                  block.offset + block.size,
                )
              : await file.read(block.size);
          if (bytes.length != block.size) {
            throw const FormatException('File changed');
          }
          final part = _Pending(await _seal(_next, bytes), block);
          if (cancelled) break;
          _pending[_next++] = part;
          _dispatch(lane, part);
        }
        final tail =
            _next == _total && _pending.length <= max(4, _ready.length);
        for (final part in _pending.values) {
          final lost = !_ready.containsKey(part.lane);
          final threshold =
              (tail ? tailDelay.inMilliseconds : 10000) * part.attempts;
          if (part.attempts >= 4) {
            if (_now - part.sent > 15000) {
              throw TimeoutException('Block retries exhausted');
            }
            continue;
          }
          if (!lost && _now - part.sent < threshold) continue;
          // If all lanes are full, allow one extra rescue slot per lane.
          // Otherwise a lost window of ACKs could prevent every retry.
          final other = _select(avoid: part.lane, rescue: true);
          if (other != null || (_ready.length == 1 && !lost)) {
            _dispatch(other ?? part.lane, part);
          }
        }
      }
    } finally {
      await file?.close();
    }
  }

  Future<void> _receive(Future<void> Function(_Block, List<int>) write) async {
    final saved = <int>{};
    await for (final (lane, frame) in _messages()) {
      if (lane < 0) continue;
      final seq = ByteData.sublistView(frame).getUint32(0);
      final block = _block(seq);
      final bytes = await _open(frame, seq, block.size, false);
      if (saved.add(seq)) {
        await write(block, bytes);
        _lastProgress = _now;
        _bytes += bytes.length;
        progress(_bytes, block.file);
        if (cancelled) throw const HttpException('Cancelled');
        if (saved.length == _total) return;
      }
      _ready[lane]!.add(await _seal(seq, const [], ack: true));
    }
  }

  Future<void> _receiveFiles(List<String> paths) async {
    final outputs = <RandomAccessFile>[];
    try {
      for (final path in paths) {
        if (cancelled) throw const HttpException('Cancelled');
        outputs.add(await File(path).open(mode: FileMode.write));
      }
      await _receive((block, bytes) async {
        final output = outputs[block.file];
        await output.setPosition(block.offset);
        await output.writeFrom(bytes);
      });
      for (var i = 0; i < outputs.length; i++) {
        if (await outputs[i].length() != manifest.entries[i].size) {
          throw const FormatException('Incomplete transfer');
        }
      }
    } finally {
      await Future.wait(outputs.map((output) => output.close()));
    }
  }

  Future<void> run({
    required Future<WebSocket> Function(int lane) connect,
    int lanes = defaultLanes,
    TransferSource? source,
    required List<String> stagingPaths,
    required Future<void> Function(String? text) commit,
  }) async {
    if (_total >= _finalAck) throw const FormatException('Too many blocks');
    _remaining = lanesFor(manifest, lanes);
    for (var i = 0; i < _remaining; i++) {
      unawaited(_join(i, connect));
    }
    final timer = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _events.add((-1, null)),
    );
    final timeout = Timer(const Duration(seconds: 20), () {
      if (!clock.isRunning) _events.addError(TimeoutException('No ready lane'));
    });
    try {
      if (source != null) {
        await _send(source);
        return;
      }
      String? text;
      if (manifest.isText) {
        final data = Uint8List(manifest.size);
        await _receive(
          (block, bytes) async =>
              data.setRange(block.offset, block.offset + bytes.length, bytes),
        );
        text = utf8.decode(data);
      } else {
        await _receiveFiles(stagingPaths);
      }
      if (cancelled) throw const HttpException('Cancelled');
      // Wait for the caller to publish the whole batch or write the clipboard.
      await commit(text);
      final ack = await _seal(_finalAck, const [], ack: true);
      for (final socket in _ready.values) {
        socket.add(ack);
      }
    } finally {
      _finished = true;
      timer.cancel();
      timeout.cancel();
      unawaited(_events.close());
      // Slow redundant lanes must not hold up a confirmed transfer.
      await Future.wait(
        _opened.values.map((socket) async {
          try {
            await socket.close().timeout(const Duration(seconds: 2));
          } catch (_) {
            // Cleanup must not replace a successful commit or the original error.
          }
        }),
      );
    }
  }
}
