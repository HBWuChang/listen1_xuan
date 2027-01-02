part of '../controllers/device_transfer_controller.dart';

String _size(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1048576) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  return '${(bytes / 1048576).toStringAsFixed(1)} MiB';
}

String _summary(TransferManifest m) =>
    '${m.isText
        ? '文本'
        : m.kind == 'image'
        ? '图片'
        : '${m.entries.length} 个文件'} · ${_size(m.size)}';

extension _TransferUI on DeviceTransferController {
  Widget _actions(
    String negative,
    VoidCallback dismiss,
    String positive,
    VoidCallback accept,
  ) => Row(
    mainAxisAlignment: MainAxisAlignment.end,
    children: [
      TextButton(onPressed: dismiss, child: Text(negative)),
      FilledButton(onPressed: accept, child: Text(positive)),
    ],
  );

  DraggableToastController _ask(Object key, VoidCallback choose) =>
      draggableToastManager.show(
        autoDismiss: true,
        initialDisplayDuration: const Duration(seconds: 5),
        autoDismissDuration: const Duration(seconds: 3),
        icon: const Icon(Icons.devices),
        onDismiss: () => dismissPrompt(key),
        builder: (_, state, c) => TransferToastCard('未连接 WebSocket', [
          const Text('是否发送到登录了同一 Supabase 账号的其他设备？'),
          _actions('取消', () => dismissPrompt(key), '选择设备', choose),
        ]),
      );

  DraggableToastController _confirm(_Job job, VoidCallback accept) =>
      draggableToastManager.show(
        inLockMode: true,
        initialDisplayDuration: const Duration(seconds: 30),
        onDismiss: () => _cancel(job),
        builder: (_, state, c) => TransferToastCard('来自 ${job.name}', [
          Text(_summary(job.manifest)),
          if (!job.manifest.isText)
            Text(
              job.manifest.entries.take(3).map((e) => e.name).join('、'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          const Text('30 秒内未确认将自动拒绝'),
          _actions(
            '拒绝',
            () => _cancel(job),
            job.manifest.isText ? '接收并复制' : '接收',
            accept,
          ),
        ]),
      );

  DraggableToastController _progress(_Job job) => draggableToastManager.show(
    inLockMode: true,
    icon: Obx(() => TransferProgressIcon(value: job.progress.value?.fraction)),
    onDismiss: () => _cancel(job),
    builder: (_, state, c) =>
        TransferToastCard('${job.sending ? '发送至' : '接收自'} ${job.name}', [
          Obx(() => TransferProgressBar(progress: job.progress.value)),
          const SizedBox(height: 6),
          Obx(() => TransferStatusText(job.message.value)),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => _cancel(job),
              child: const Text('取消'),
            ),
          ),
        ]),
  );

  Future<_Data?> _pick(TransferManifest manifest) => showDialog<_Data>(
    context: navigatorKey.currentContext!,
    builder: (context) => AlertDialog(
      title: const Row(
        children: [
          Expanded(child: Text('选择接收设备')),
          DeviceTransferQuota(),
        ],
      ),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('同一 Supabase 账号 · ${_summary(manifest)}'),
            const SizedBox(height: 12),
            Flexible(
              child: Obx(() {
                if (!_presence.online.value) {
                  final error = _presence.failure.value;
                  if (error == null) return const Text('正在连接 Supabase 实时服务…');
                  return Text('Supabase 实时服务连接异常（$error），将自动重试。');
                }
                if (devices.isEmpty) {
                  return const Text('暂无其他在线设备。请在另一台设备上打开应用，并登录同一 Supabase 账号。');
                }
                return SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final peer in devices)
                        _peerTile(context, peer, manifest.isText),
                    ],
                  ),
                );
              }),
            ),
          ],
        ),
      ),
      actions: [
        Obx(
          () => TextButton(
            onPressed: _presence.failure.value != null || _presence.online.value
                ? _presence.ensureConnected
                : null,
            child: Text(_presence.failure.value == null ? '刷新' : '立即重试'),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
      ],
    ),
  );

  Widget _peerTile(BuildContext context, _Data peer, bool text) {
    final mode = ReceivePolicy.parse(peer[text ? 'text' : 'files']);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        ['android', 'ios'].contains(peer['os'])
            ? Icons.smartphone
            : Icons.computer,
      ),
      title: Text(peer['name'], maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('${peer['os']} · ${mode.label}'),
      enabled: mode != ReceivePolicy.deny,
      onTap: () => Navigator.pop(context, peer),
    );
  }
}

class DeviceTransferSettings extends StatelessWidget {
  const DeviceTransferSettings({super.key});

  Future<void> _edit(
    BuildContext context,
    DeviceTransferController controller,
  ) async {
    var name = controller.deviceName.value;
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('本机名称'),
        content: TextFormField(
          initialValue: name,
          maxLength: 32,
          onChanged: (v) => name = v,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, name),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (value != null) await controller.rename(value);
  }

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<DeviceTransferController>();
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('跨设备传输'),
      subtitle: const Text('仅限同一 Supabase 账号，设置仅对本机生效'),
      children: [
        Obx(
          () => ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('本机名称'),
            subtitle: Text(controller.deviceName.value),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => _edit(context, controller),
          ),
        ),
        Obx(
          () => SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('未连接 WebSocket 时提示跨设备发送'),
            value: controller.promptEnabled.value,
            onChanged: controller.setPrompt,
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('文件发送并发数'),
          subtitle: const Text('默认 16 路，仅在本机发送文件或图片时生效'),
          trailing: Obx(
            () => DropdownButton<int>(
              value: controller.parallelism.value,
              menuMaxHeight: 320,
              items: [
                for (var n = 1; n <= DeviceTransfer.maxLanes; n++)
                  DropdownMenuItem(value: n, child: Text('$n 路')),
              ],
              onChanged: (n) {
                if (n != null) controller.setParallelism(n);
              },
            ),
          ),
        ),
        for (final text in [true, false])
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(text ? '接收文本' : '接收文件和图片'),
            trailing: Obx(
              () => DropdownButton<ReceivePolicy>(
                value: (text ? controller.textPolicy : controller.filePolicy)
                    .value,
                items: [
                  for (final mode in ReceivePolicy.values)
                    DropdownMenuItem(value: mode, child: Text(mode.label)),
                ],
                onChanged: (mode) {
                  if (mode != null) controller.setPolicy(text, mode);
                },
              ),
            ),
          ),
      ],
    );
  }
}
