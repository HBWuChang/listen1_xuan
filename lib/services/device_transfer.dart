import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:l1ft_core/l1ft_core.dart';
import 'package:path/path.dart' as p;

export 'package:l1ft_core/l1ft_core.dart'
    show TransferBlock, TransferEntry, TransferKeys, TransferManifest;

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

/// Native file and socket adapters. The worker still owns all file handles.
class DeviceTransfer extends TransferEngine {
  static const chunk = TransferEngine.chunk;
  static const defaultLanes = TransferEngine.defaultLanes;
  static const maxLanes = TransferEngine.maxLanes;
  static int lanesFor(TransferManifest m, int requested) =>
      TransferEngine.lanesFor(m, requested);

  DeviceTransfer(
    super.keys,
    super.manifest,
    super.progress, {
    super.onBlockCompleted,
    super.tailDelay,
  });

  Future<void> run({
    required Future<WebSocket> Function(int lane) connect,
    int lanes = defaultLanes,
    TransferSource? source,
    required List<String> stagingPaths,
    required Future<void> Function(String? text) commit,
  }) async {
    RandomAccessFile? file;
    var index = -1;
    final outputs = <RandomAccessFile>[];
    Future<Uint8List> read(TransferBlock block) async {
      final bytes = source!.bytes;
      if (bytes != null) {
        return Uint8List.sublistView(
          bytes,
          block.offset,
          block.offset + block.size,
        );
      }
      if (index != block.file) {
        await file?.close();
        index = block.file;
        file = await File(source.paths[index]).open();
        if (await file!.length() != manifest.entries[index].size) {
          throw const FormatException('File changed');
        }
      }
      return file!.read(block.size);
    }

    Future<void> closeOutputs() async {
      final closing = outputs.toList();
      outputs.clear();
      await Future.wait(closing.map((output) => output.close()));
    }

    try {
      if (source == null && !manifest.isText) {
        for (final path in stagingPaths) {
          if (cancelled) throw const HttpException('Cancelled');
          outputs.add(await File(path).open(mode: FileMode.write));
        }
      }
      await exchange(
        lanes: lanes,
        connect: (lane) async {
          final ws = await connect(lane);
          return TransferLane(ws, ws.add, () async {
            await ws.close();
          });
        },
        read: source == null ? null : read,
        write: (block, bytes) async {
          final output = outputs[block.file];
          await output.setPosition(block.offset);
          await output.writeFrom(bytes);
        },
        commit: (text) async {
          for (var i = 0; i < outputs.length; i++) {
            if (await outputs[i].length() != manifest.entries[i].size) {
              throw const FormatException('Incomplete transfer');
            }
          }
          await closeOutputs();
          if (cancelled) throw const HttpException('Cancelled');
          await commit(text);
        },
      );
    } finally {
      await file?.close();
      await closeOutputs();
    }
  }
}
