import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';

import 'device_transfer.dart';
import 'paste_file_transfer.dart';

typedef TransferRange = ({int start, int endExclusive});

class DeviceTransferProgress {
  final int bytes, total, index, elapsedMs;
  final List<TransferRange>? ranges;

  const DeviceTransferProgress({
    required this.bytes,
    required this.total,
    required this.index,
    required this.elapsedMs,
    this.ranges,
  });

  double get fraction => total == 0 ? 1 : bytes / total;
  double get bytesPerSecond => bytes * 1000 / (elapsedMs + 1);
}

/// Files share a single byte axis in manifest order, without chunk padding.
class _CompletedRanges {
  final _offsets = <int>[];
  final _ends = SplayTreeMap<int, int>();

  _CompletedRanges(TransferManifest manifest) {
    var offset = 0;
    for (final entry in manifest.entries) {
      _offsets.add(offset);
      offset += entry.size;
    }
  }

  // The engine delivers unique, non-overlapping blocks, in any order.
  void add(TransferBlock block) {
    if (block.size == 0) return;
    final start = _offsets[block.file] + block.offset;
    final end = start + block.size;
    final previous = _ends.lastKeyBefore(start);
    final left = previous != null && _ends[previous] == start ? previous : start;
    _ends[left] = _ends.remove(end) ?? end;
  }

  List<TransferRange> snapshot(int bytes, int total) {
    // The sender's final ACK also covers outstanding individual ACKs.
    if (bytes == total) return [(start: 0, endExclusive: total)];
    return [
      for (final entry in _ends.entries)
        (start: entry.key, endExclusive: entry.value),
    ];
  }
}

// Keep the spawn payload independent of controllers, plugin objects and sockets.
// File sources contain paths only. An in-memory snapshot is copied once.
typedef _Request = ({
  SendPort events,
  TransferKeys keys,
  TransferManifest manifest,
  TransferSource? source,
  List<String> stagingPaths,
  int lanes,
  Duration tailDelay,
  String url,
  Map<String, String> headers,
  HttpOverrides? overrides,
});

enum _Command { cancel, committed }

enum _Result { done, failed }

/// One worker per transfer. The caller owns the UI and the final commit.
class DeviceTransferWorker {
  SendPort? _commands;
  bool _cancelled = false;
  bool get cancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    _commands?.send(_Command.cancel);
  }

  Future<List<String>> run({
    required TransferKeys keys,
    required TransferManifest manifest,
    required int lanes,
    required String url,
    required Map<String, String> headers,
    required Future<String> Function() directory,
    required Future<void> Function(String) copyText,
    required void Function(DeviceTransferProgress update) progress,
    TransferSource? source,
    HttpOverrides? overrides,
    Duration tailDelay = const Duration(seconds: 2),
  }) async {
    if (cancelled) throw const HttpException('Cancelled');
    final events = ReceivePort();
    PasteFileBatch? batch;
    List<String> saved = const [];
    try {
      if (source == null && !manifest.isText) {
        batch = await PasteFileBatch.create(await directory(), [
          for (final entry in manifest.entries) entry.name,
        ]);
      }
      if (cancelled) throw const HttpException('Cancelled');
      await Isolate.spawn<_Request>(
        _runTransfer,
        (
          events: events.sendPort,
          keys: keys,
          manifest: manifest,
          source: source,
          stagingPaths: batch?.paths ?? const <String>[],
          lanes: lanes,
          tailDelay: tailDelay,
          url: url,
          headers: headers,
          overrides: overrides,
        ),
        debugName: 'DeviceTransfer',
        onError: events.sendPort,
        onExit: events.sendPort,
      );
      await for (final event in events) {
        switch (event) {
          case SendPort port:
            _commands = port;
            if (cancelled) cancel();
          case DeviceTransferProgress update:
            if (cancelled) continue;
            try {
              progress(update);
            } catch (_) {
              // Drain the worker before removing any open staging files.
              cancel();
            }
          case (commit: String? text):
            if (cancelled) continue;
            try {
              if (text == null) {
                saved = batch!.publish();
              } else {
                await copyText(text);
              }
              if (!cancelled) _commands!.send(_Command.committed);
            } catch (_) {
              cancel();
            }
          case _Result.done:
            if (cancelled) throw const HttpException('Cancelled');
            return saved;
          default:
            // Includes uncaught isolate errors and exit without a result.
            throw const HttpException('Transfer worker failed');
        }
      }
      throw const HttpException('Transfer worker stopped');
    } finally {
      _commands = null;
      events.close();
      await batch?.dispose();
    }
  }
}

Future<void> _runTransfer(_Request request) async {
  HttpOverrides.global = request.overrides;
  final client = HttpClient();
  final commands = ReceivePort();
  final committed = Completer<bool>();
  final size = request.manifest.size;
  final ranges = request.manifest.isText || size == 0
      ? null
      : _CompletedRanges(request.manifest);
  var nextUpdate = 0;
  var complete = false;
  late final DeviceTransfer transfer;
  transfer = DeviceTransfer(
    request.keys,
    request.manifest,
    (bytes, index) {
      final now = transfer.clock.elapsedMilliseconds;
      if (complete || (now < nextUpdate && bytes != size)) return;
      nextUpdate = now + 100;
      complete = bytes == size;
      request.events.send(
        DeviceTransferProgress(
          bytes: bytes,
          total: size,
          index: index,
          elapsedMs: now,
          ranges: ranges?.snapshot(bytes, size),
        ),
      );
    },
    onBlockCompleted: ranges?.add,
    tailDelay: request.tailDelay,
  );
  commands.listen((command) {
    if (command == _Command.cancel) transfer.cancel();
    if (!committed.isCompleted) {
      committed.complete(command == _Command.committed);
    }
  });
  request.events.send(commands.sendPort);
  var result = _Result.failed;
  try {
    await transfer.run(
      lanes: request.lanes,
      source: request.source,
      stagingPaths: request.stagingPaths,
      connect: (lane) => WebSocket.connect(
        request.url,
        customClient: client,
        headers: {...request.headers, 'X-Lane': lane.toString()},
        compression: CompressionOptions.compressionOff,
      ),
      commit: (text) async {
        request.events.send((commit: text));
        if (!await committed.future) throw const HttpException('Cancelled');
      },
    );
    result = _Result.done;
  } catch (_) {
    // Do not forward network exceptions containing request details.
  } finally {
    commands.close();
    client.close(force: true);
  }
  Isolate.exit(request.events, result);
}
