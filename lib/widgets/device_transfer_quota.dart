import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../main.dart' show supabaseKey;
import 'motor_progress_indicator_xuan.dart';

class DeviceTransferQuota extends StatefulWidget {
  const DeviceTransferQuota({super.key, this.loadUsage});
  final Future<Map<String, dynamic>> Function()? loadUsage;
  @override
  State<DeviceTransferQuota> createState() => _DeviceTransferQuotaState();
}

class _DeviceTransferQuotaState extends State<DeviceTransferQuota> {
  static ({DateTime at, Map<String, dynamic> usage})? _cache;
  late Future<Map<String, dynamic>> _usage = _load();

  Future<Map<String, dynamic>> _load() async {
    if (widget.loadUsage != null) return widget.loadUsage!();
    final now = DateTime.now().toUtc();
    final cached = _cache;
    if (cached != null &&
        now.day == cached.at.day &&
        now.difference(cached.at).inSeconds < 60) {
      return cached.usage;
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final token = Supabase.instance.client.auth.currentSession!.accessToken;
      final request = await client.getUrl(
        Uri.https('l1ft.040905.xyz', '/quota'),
      );
      request.followRedirects = false;
      request.headers.set('Authorization', 'Bearer $token');
      request.headers.set('apikey', supabaseKey);
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      if (response.statusCode != 200) {
        throw const HttpException('Usage unavailable');
      }
      final data =
          jsonDecode(
                await utf8
                    .decodeStream(response)
                    .timeout(const Duration(seconds: 5)),
              )
              as Map<String, dynamic>;
      for (final key in [
        'requests',
        'duration',
        'requestLimit',
        'durationLimit',
      ]) {
        if (data[key] is! num || data[key] < 0) throw const FormatException();
      }
      if (data['requestLimit'] == 0 || data['durationLimit'] == 0) {
        throw const FormatException();
      }
      _cache = (at: now, usage: data);
      return data;
    } finally {
      client.close(force: true);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
    future: _usage,
    builder: (context, snapshot) {
      final data = snapshot.data;
      final loading = snapshot.connectionState != ConnectionState.done;
      final requests = data == null
          ? 0
          : max(0, (data['requestLimit'] as int) - (data['requests'] as int));
      final duration = data == null
          ? 0.0
          : max(
              0.0,
              ((data['durationLimit'] as num) - (data['duration'] as num))
                  .toDouble(),
            );
      final double? remaining = data == null
          ? null
          : min(
              requests / data['requestLimit'],
              duration / data['durationLimit'],
            );
      final colors = Theme.of(context).colorScheme;
      return IconButton(
        tooltip: 'Cloudflare 中转额度',
        onPressed: loading
            ? null
            : () {
                if (data == null) {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    const SnackBar(content: Text('额度暂不可用，正在重试，不影响选择设备')),
                  );
                  setState(() {
                    _usage = _load();
                  });
                  return;
                }
                showDialog<void>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Cloudflare 中转额度'),
                    content: Text(
                      '今日预计剩余 ${(remaining! * 100).toStringAsFixed(1)}%\n\n'
                      '请求数　$requests / ${data['requestLimit']}\n'
                      '运行时长　${duration.toStringAsFixed(1)} / ${data['durationLimit']} GB·s\n\n'
                      '进度环取两项剩余比例中的较低值。北京时间每天 08:00 重置。\n\n'
                      '按本功能所有用户的中转用量估算。未计入其他服务，休眠时间也可能计入，实际额度以 Cloudflare 为准。',
                    ),
                    scrollable: true,
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('知道了'),
                      ),
                    ],
                  ),
                );
              },
        icon: snapshot.hasError
            ? const Icon(Icons.help_outline)
            : SizedBox.square(
                dimension: 24,
                child: MotorCircularProgressIndicator(
                  value: remaining,
                  strokeWidth: 3,
                  backgroundColor: colors.surfaceContainerHighest,
                  color: remaining != null && remaining < 0.15
                      ? colors.error
                      : colors.primary,
                  semanticsLabel: '预计剩余中转额度',
                ),
              ),
      );
    },
  );
}
