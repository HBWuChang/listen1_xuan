import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:listen1_xuan/controllers/paste_controller.dart';
import 'package:listen1_xuan/controllers/websocket_card_controller.dart';
import 'package:listen1_xuan/controllers/websocket_client_controller.dart';
import 'package:listen1_xuan/funcs.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import 'device_transfer_controller.dart';

class ReceiveSharingIntentController extends GetxController {
  late StreamSubscription _intentSub;
  final _sharedFiles = <SharedMediaFile>[];
  @override
  void onInit() {
    super.onInit();
    _intentSub = ReceiveSharingIntent.instance.getMediaStream().listen(
      (value) {
        if (value.isEmpty) return;
        _sharedFiles.clear();
        // Filter out items with empty path (from unresolvable content URIs)
        _sharedFiles.addAll(value.where((f) => f.path.isNotEmpty));
        processFiles();
      },
      onError: (err) {
        debugPrint('[ReceiveSharingIntentController] Stream error: $err');
      },
    );

    // Get the media sharing coming from outside the app while the app is closed.
    ReceiveSharingIntent.instance
        .getInitialMedia()
        .then((value) {
          final valid = value.where((f) => f.path.isNotEmpty).toList();
          if (valid.isEmpty) return;
          _sharedFiles.clear();
          _sharedFiles.addAll(valid);
          processFiles();

          ReceiveSharingIntent.instance.reset();
        })
        .catchError((err) {
          debugPrint(
            '[ReceiveSharingIntentController] getInitialMedia error: $err',
          );
        });
  }

  @override
  void onClose() {
    _intentSub.cancel();
    clearPending();
    super.onClose();
  }

  Worker? wscReg;
  Worker? wssReg;
  VoidCallback? _pending;

  void clearPending() {
    wscReg?.dispose();
    wssReg?.dispose();
    wscReg = wssReg = null;
    _pending = null;
    _sharedFiles.clear();
  }

  void processFiles() {
    if (_sharedFiles.isEmpty) return;
    final file = _sharedFiles.first;
    final paths = _sharedFiles.map((e) => e.path).toList();
    clearPending();
    final paste = Get.find<PasteController>();
    void send() {
      if (file.type == SharedMediaType.text ||
          file.type == SharedMediaType.edit ||
          file.type == SharedMediaType.url) {
        paste.onTextPasted(file.path);
      } else {
        paste.onFilesPasted(paths);
      }
    }

    // The cloud prompt owns the snapshot exclusively. Never arm a second
    // delayed LAN send, including while the device picker is open.
    final relay = Get.find<DeviceTransferController>();
    if (isConnected() || relay.canOffer) {
      send();
      return;
    }
    _pending = send;
    showInfoSnackbar('检测到分享内容，正在等待WebSocket连接...', null);
    regController();
  }

  void regController() {
    if (_pending == null) return;
    if (Get.isRegistered<WebSocketClientController>()) {
      wscReg ??= ever(
        Get.find<WebSocketClientController>().i_isConnected,
        (_) => _retry(),
      );
    }
    if (Get.isRegistered<WebSocketCardController>()) {
      wssReg ??= ever(
        Get.find<WebSocketCardController>().i_clientCount,
        (_) => _retry(),
      );
    }
    _retry();
  }

  void _retry() {
    if (!isConnected()) return;
    final send = _pending;
    clearPending();
    send?.call();
  }

  bool isConnected() {
    final wsc = Get.isRegistered<WebSocketClientController>()
        ? Get.find<WebSocketClientController>()
        : null;
    final wss = Get.isRegistered<WebSocketCardController>()
        ? Get.find<WebSocketCardController>()
        : null;
    if (wsc != null && wsc.isConnected) {
      return true;
    }
    if (wss != null && wss.clientCount == 1) {
      return true;
    }
    return false;
  }
}
