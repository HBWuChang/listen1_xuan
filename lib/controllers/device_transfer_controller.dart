import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../funcs.dart';
import '../main.dart' show navigatorKey, supabaseKey;
import '../services/device_transfer.dart';
import '../services/transfer_presence.dart';
import '../widgets/device_transfer_quota.dart';
import '../widgets/transfer_toast_card.dart';
import '../widgets/draggable_toast/draggable_toast.dart';
import 'BroadcastWsController.dart';
import 'receiveSharingIntentController.dart';

part '../widgets/device_transfer_ui.dart';

enum ReceivePolicy {
  ask('每次确认'),
  automatic('自动接收'),
  deny('拒绝接收');

  final String label;
  const ReceivePolicy(this.label);
  static ReceivePolicy parse(Object? value) =>
      values.firstWhere((p) => p.name == value, orElse: () => ask);
}

typedef _Data = Map<String, dynamic>;

class _Job {
  final String id, peer, name;
  final TransferManifest manifest;
  final TransferSource? source;
  final VoidCallback? onSuccess;
  final message = '等待对方确认…'.obs;
  final fraction = 0.0.obs;
  double? get progress => fraction.value == 0 ? null : fraction.value;
  _Job(
    this.id,
    this.peer,
    this.name,
    this.manifest, {
    required int senderLanes,
    this.source,
    this.onSuccess,
  }) : lanes = DeviceTransfer.lanesFor(manifest, senderLanes);
  final int lanes;
  Timer? timer;
  SimpleKeyPair? pair;
  DeviceTransfer? transfer;
  DraggableToastController? toast;
  bool accepted = false;
  bool get sending => source != null;
  void dispose() {
    timer?.cancel();
    toast?.dismiss();
    transfer?.cancel();
  }
}

class DeviceTransferController extends GetxController {
  final _client = Supabase.instance.client;
  final _device = Get.find<BroadcastWsController>().deviceId;
  final _prefs = SharedPreferencesAsync();
  final textPolicy = ReceivePolicy.ask.obs, filePolicy = ReceivePolicy.ask.obs;
  final deviceName = ''.obs;
  final promptEnabled = true.obs;
  final parallelism = DeviceTransfer.defaultLanes.obs;

  Future<void> setParallelism(int value) async {
    final count = value.clamp(1, DeviceTransfer.maxLanes);
    await _prefs.setInt('l1ft.parallelism', count);
    parallelism.value = count;
  }

  late final _presence = TransferPresence(
    create: _createChannel,
    clearPeers: devices.clear,
    payload: () => {
      'name': deviceName.value,
      'os': Platform.operatingSystem,
      'text': textPolicy.value.name,
      'files': filePolicy.value.name,
    },
  );
  AppLifecycleListener? _lifecycle;
  StreamSubscription<List<ConnectivityResult>>? _network;
  final devices = <_Data>[].obs;
  StreamSubscription<AuthState>? _auth;
  RealtimeChannel? get _channel => _presence.channel;
  String? _user;
  _Job? _job;
  DraggableToastController? _prompt;
  Object? _promptKey;
  bool _choosing = false;
  final _ready = Completer<void>();
  final _seen = <String>{};
  final _ui = Completer<void>();

  void uiReady() {
    if (!_ui.isCompleted) _ui.complete();
  }

  @override
  void onInit() {
    super.onInit();
    _init();
  }

  Future<void> _init() async {
    deviceName.value =
        await _prefs.getString('l1ft.name') ??
        '${Platform.operatingSystem} · ${_device.split("-").first}';
    textPolicy.value = ReceivePolicy.parse(await _prefs.getString('l1ft.text'));
    filePolicy.value = ReceivePolicy.parse(
      await _prefs.getString('l1ft.files'),
    );
    parallelism.value =
        (await _prefs.getInt('l1ft.parallelism') ?? DeviceTransfer.defaultLanes)
            .clamp(1, DeviceTransfer.maxLanes);
    promptEnabled.value = await _prefs.getBool('l1ft.prompt') ?? true;
    await _ui.future;
    if (isClosed) return;
    _ready.complete();
    _lifecycle = AppLifecycleListener(
      onPause: _presence.pause,
      onResume: _presence.resume,
    );
    _network = Connectivity().onConnectivityChanged.listen((states) {
      if (states.any((state) => state != ConnectivityResult.none)) {
        _presence.ensureConnected();
      }
    }, onError: (_) => debugPrint('[TransferPresence] 网络状态监听失败'));
    _auth = _client.auth.onAuthStateChange.listen(
      (_) {
        _syncAccount();
      },
      onError: (_) {
        _syncAccount();
      },
    );
    _syncAccount();
  }

  Future<void> setPolicy(bool text, ReceivePolicy mode) async {
    await _prefs.setString(text ? 'l1ft.text' : 'l1ft.files', mode.name);
    (text ? textPolicy : filePolicy).value = mode;
    _presence.updatePresence();
  }

  Future<void> rename(String name) async {
    if (name.trim().isEmpty) return;
    await _prefs.setString('l1ft.name', name.trim());
    deviceName.value = name.trim();
    _presence.updatePresence();
  }

  Future<void> setPrompt(bool value) async {
    await _prefs.setBool('l1ft.prompt', value);
    promptEnabled.value = value;
    if (!value) dismissPrompt();
  }

  void _syncAccount() {
    final uid = _client.auth.currentUser?.id;
    if (_user != null && uid != _user) _reset();
    _user = uid;
    _presence.setAccount(uid);
  }

  RealtimeChannel _createChannel(String uid) {
    final channel = _client.channel(
      'l1ft:v2:$uid',
      opts: RealtimeChannelConfig(
        private: true,
        ack: true,
        key: _device,
        enabled: true,
      ),
    );
    return channel
        .onPresenceSync((_) {
          if (channel != _channel) return;
          final peers = <String, _Data>{};
          for (final state in channel.presenceState()) {
            if (state.key == _device || state.presences.isEmpty) continue;
            final data = state.presences.last.payload;
            if (data['name'] is String) {
              peers[state.key] = {...data, 'id': state.key};
            }
          }
          devices.assignAll(peers.values);
        })
        .onBroadcast(
          event: 'transfer',
          callback: (data) {
            if (channel == _channel && _client.auth.currentUser?.id == uid) {
              final payload = data['payload'];
              _signal(payload is _Data ? payload : data);
            }
          },
        );
  }

  Future<bool> _notify(
    _Job job,
    String action, [
    _Data extra = const {},
  ]) async {
    final channel = _channel;
    if (channel == null ||
        !channel.canPush ||
        _client.auth.currentUser?.id != _user) {
      return false;
    }
    try {
      return await channel.sendBroadcastMessage(
            event: 'transfer',
            payload: {
              'from': _device,
              'to': job.peer,
              'id': job.id,
              'action': action,
              ...extra,
            },
          ) ==
          ChannelResponse.ok;
    } catch (_) {
      return false;
    }
  }

  void _signal(_Data data) {
    if (data['to'] != _device ||
        data['from'] == _device ||
        data['id'] is! String) {
      return;
    }
    final job = _job;
    switch (data['action']) {
      case 'offer':
        if (!_seen.add(data['id'])) return;
        if (_seen.length > 128) _seen.remove(_seen.first);
        final peer = devices.firstWhereOrNull((d) => d['id'] == data['from']);
        if (peer == null || data['key'] is! String) return;
        late final _Job incoming;
        try {
          incoming = _Job(
            data['id'],
            peer['id'],
            peer['name'],
            TransferManifest.decode(data['manifest']),
            senderLanes: data['lanes'] as int,
          );
        } catch (_) {
          return;
        }
        final mode = (incoming.manifest.isText ? textPolicy : filePolicy).value;
        if (job != null || _choosing || mode == ReceivePolicy.deny) {
          _notify(incoming, 'decline');
          return;
        }
        dismissPrompt();
        _job = incoming;
        if (mode == ReceivePolicy.automatic) {
          _accept(incoming, data['key']);
        } else {
          incoming.toast = _confirm(
            incoming,
            () => _accept(incoming, data['key']),
          );
          incoming.timer = Timer(
            const Duration(seconds: 30),
            () => _cancel(incoming),
          );
        }
      case 'accept':
        if (job != null &&
            job.sending &&
            job.id == data['id'] &&
            job.peer == data['from'] &&
            job.pair != null &&
            !job.accepted &&
            data['key'] is String) {
          job.accepted = true;
          job.timer?.cancel();
          _run(job, data['key']);
        }
      case 'decline':
      case 'cancel':
        if (job != null && job.id == data['id'] && job.peer == data['from']) {
          _finish(job, data['action'] == 'decline' ? '对方拒绝接收或正在忙' : '对方已取消传输');
        }
    }
  }

  void dismissPrompt([Object? key]) {
    if (key != null && key != _promptKey) return;
    _prompt?.dismiss();
    _prompt = null;
    _promptKey = null;
  }

  bool get canOffer => _client.auth.currentUser != null && promptEnabled.value;

  bool offer(
    Object key,
    Future<TransferSource> Function() snapshot, {
    required VoidCallback onSuccess,
  }) {
    final uid = _client.auth.currentUser?.id;
    if (uid == null || !promptEnabled.value) return false;
    if (_job != null || _choosing) {
      showInfoSnackbar('正在处理另一项跨设备传输', null);
      return true;
    }
    if (identical(_promptKey, key)) return true;
    dismissPrompt();
    _promptKey = key;
    _ready.future.then((_) {
      if (!promptEnabled.value ||
          !identical(key, _promptKey) ||
          _client.auth.currentUser?.id != uid) {
        return;
      }
      _prompt = _ask(key, () async {
        if (!identical(key, _promptKey)) return;
        dismissPrompt();
        // Retire any pre-login LAN retry before ownership passes to the picker.
        if (Get.isRegistered<ReceiveSharingIntentController>()) {
          Get.find<ReceiveSharingIntentController>().clearPending();
        }
        _choosing = true;
        try {
          final source = await snapshot();
          if (uid != _user) {
            showInfoSnackbar('Supabase 账号尚未就绪', null);
            return;
          }
          _presence.ensureConnected();
          final peer = await _pick(source.manifest);
          if (peer == null || uid != _user || _job != null) return;
          final job = _Job(
            const Uuid().v4(),
            peer['id'],
            peer['name'],
            source.manifest,
            senderLanes: parallelism.value,
            source: source,
            onSuccess: onSuccess,
          );
          _job = job;
          job.toast = _progress(job);
          final publicKey = await _prepare(job);
          if (_job != job) return;
          job.timer = Timer(
            const Duration(seconds: 35),
            () => _cancel(job, '对方未响应'),
          );
          final ok = await _notify(job, 'offer', {
            'lanes': job.lanes,
            'manifest': job.manifest.encode(),
            'key': publicKey,
          });
          if (!ok && !job.accepted) _finish(job, 'Supabase 发送请求失败');
        } catch (_) {
          _job?.dispose();
          _job = null;
          showWarningSnackbar('无法发送', '请检查文件可读性、数量及大小');
        } finally {
          _choosing = false;
        }
      });
    });
    return true;
  }

  Future<String> _prepare(_Job job) async {
    final pair = await X25519().newKeyPair();
    job.pair = pair;
    return base64Encode((await pair.extractPublicKey()).bytes);
  }

  Future<void> _accept(_Job job, String senderKey) async {
    if (job != _job || job.accepted) return;
    job.accepted = true;
    job.timer?.cancel();
    job.toast?.dismiss();
    job.message.value = '正在确认接收…';
    job.toast = _progress(job);
    try {
      final publicKey = await _prepare(job);
      if (job != _job) return;
      if (!await _notify(job, 'accept', {
        'key': publicKey,
        'lanes': job.lanes,
      })) {
        _finish(job, 'Supabase 确认接收失败');
        return;
      }
      if (job == _job) await _run(job, senderKey);
    } catch (_) {
      _cancel(job, '确认接收失败');
    }
  }

  Future<void> _run(_Job job, String peerKey) async {
    if (!job.accepted || job != _job) return;
    job.message.value = '正在连接中转服务…';
    final List<String> savedFiles;
    try {
      final keys = await TransferKeys.derive(
        job.pair!,
        peerKey,
        job.id,
        job.manifest,
      );
      final session = _client.auth.currentSession;
      if (job != _job) return;
      if (session == null || session.user.id != _user) {
        throw StateError('Signed out');
      }
      late final DeviceTransfer transfer;
      transfer = DeviceTransfer(keys, job.manifest, (bytes, index) {
        final speed = (bytes * 1000 / (transfer.clock.elapsedMilliseconds + 1))
            .round();
        job.message.value =
            '${index + 1}/${job.manifest.entries.length} · ${_size(bytes)} / ${_size(job.manifest.size)} · ${_size(speed)}/s';
        job.fraction.value = job.manifest.size == 0
            ? 1
            : bytes / job.manifest.size;
      });
      job.transfer = transfer;
      savedFiles = await transfer.run(
        lanes: job.lanes,
        connect: (lane) => WebSocket.connect(
          'wss://l1ft.040905.xyz/v2',
          headers: {
            'Authorization': 'Bearer ${session.accessToken}',
            'apikey': supabaseKey,
            'X-Room': keys.room,
            'X-Lane': lane.toString(),
            'X-Role': job.sending ? 'send' : 'receive',
          },
          compression: CompressionOptions.compressionOff,
        ),
        source: job.source,
        directory: getPasteFileDownloadDir,
        copyText: (text) => Clipboard.setData(ClipboardData(text: text)),
      );
      if (job != _job || transfer.cancelled) return;
      if (job.sending && Get.isRegistered<ReceiveSharingIntentController>()) {
        Get.find<ReceiveSharingIntentController>().clearPending();
      }
      job.onSuccess?.call();
      _finish(
        job,
        job.sending
            ? '已发送至 ${job.name}'
            : job.manifest.isText
            ? '已复制到剪贴板'
            : '已保存至下载目录',
        success: true,
      );
    } catch (_) {
      _cancel(job, '跨设备传输未确认完成，请检查网络和存储空间');
      return;
    }

    if (savedFiles.isEmpty) return;
    try {
      final box = navigatorKey.currentContext?.findRenderObject();
      await SharePlus.instance.share(
        ShareParams(
          files: savedFiles.map((path) => XFile(path)).toList(),
          sharePositionOrigin: box is RenderBox && box.hasSize
              ? box.localToGlobal(Offset.zero) & box.size
              : null,
        ),
      );
    } catch (_) {
      showWarningSnackbar('无法打开分享面板', '文件已保存至下载目录');
    }
  }

  void _cancel(_Job job, [String reason = '已取消传输']) {
    if (job != _job) return;
    _notify(job, !job.sending && !job.accepted ? 'decline' : 'cancel');
    _finish(job, reason);
  }

  void _finish(_Job job, String result, {bool success = false}) {
    if (job != _job) return;
    _job = null;
    job.dispose();
    if (success) {
      showSuccessSnackbar(result, null);
    } else {
      showInfoSnackbar(result, null);
    }
  }

  void _reset() {
    dismissPrompt();
    _job?.dispose();
    _job = null;
    _presence.setAccount(null);
    _seen.clear();
  }

  @override
  void onClose() {
    _lifecycle?.dispose();
    _network?.cancel();
    _auth?.cancel();
    _reset();
    super.onClose();
  }
}
