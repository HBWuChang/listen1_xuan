import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:xuan_downloader/xuan_downloader.dart';
import 'package:listen1_xuan/widgets/ext/ext_widget.dart';

class HyperDownloadController extends GetxController {
  final isDownloading = false.obs;
  final downloadProgress = 0.0.obs;
  final downloadSpeed = 0.0.obs;
  final remainTime = 0.0.obs;
  final currentCount = 0.obs;
  final totalCount = 0.obs;
  DownloadTask? _task;

  Future<void> downloadFile({
    required String url,
    required String savePath,
    required Future<void> Function() onComplete,
    required void Function(String) onFailed,
    String? digest,
    bool showDialog = true,
    void Function(DownloadProgress)? onProgress,
  }) async {
    if (_task != null) {
      onFailed('已有下载任务正在进行');
      return;
    }
    final task = DownloadTask(
      concurrency: Platform.numberOfProcessors.clamp(2, 8),
      onProgress: (info) {
        downloadProgress.value = info.fraction;
        downloadSpeed.value = info.bytesPerSecond;
        remainTime.value = info.remainingSeconds;
        currentCount.value = info.received;
        totalCount.value = info.total;
        onProgress?.call(info);
      },
    );
    _task = task;
    isDownloading.value = true;
    downloadProgress.value = downloadSpeed.value = 0;
    remainTime.value = -1;
    currentCount.value = 0;
    totalCount.value = -1;
    if (showDialog) _showDownloadDialog();
    try {
      final source = Uri.parse(url);
      await task.download(
        [
          if (source.scheme == 'https')
            Uri.parse(
              url.replaceFirst(
                'https://',
                'https://h3.040905.xyz/default/https/',
              ),
            ),
          source,
        ],
        File(savePath),
        sha256Hex: digest == null || digest.trim().isEmpty ? null : digest,
      );
    } on DownloadCancelled {
      return;
    } catch (error) {
      onFailed(error.toString());
      return;
    } finally {
      _task = null;
      isDownloading.value = false;
      if (showDialog) _closeDownloadDialog();
    }
    await onComplete();
  }

  /// 显示不可关闭的下载进度对话框
  void _showDownloadDialog() {
    Get.dialog(
      barrierDismissible: false,
      AlertDialog(
        title: const Text('文件下载中'),
        content: Obx(
          () => SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LinearProgressIndicator(
                  value: totalCount.value > 0 ? downloadProgress.value : null,
                ),
                16.sbh,
                if (totalCount.value > 0)
                  Text(
                    '进度: ${(downloadProgress.value * 100).toStringAsFixed(2)}%',
                  ),
                8.sbh,
                Text('速度: ${_formatSpeed(downloadSpeed.value)}'),
                8.sbh,
                Text('剩余时间: ${_formatTime(remainTime.value)}'),
                8.sbh,
                Text(
                  totalCount.value > 0
                      ? '已下载: ${currentCount.value} / ${totalCount.value}'
                      : '已下载: ${currentCount.value} B',
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: cancelDownload, child: const Text('取消')),
        ],
      ),
    );
  }

  /// 关闭下载对话框
  void _closeDownloadDialog() {
    try {
      if (Get.isDialogOpen ?? false) {
        Get.back();
      }
    } catch (e) {
      debugPrint('Close download dialog error: $e');
    }
  }

  /// 格式化速度显示
  String _formatSpeed(double speed) {
    if (speed < 1024) {
      return '${speed.toStringAsFixed(2)} B/s';
    } else if (speed < 1024 * 1024) {
      return '${(speed / 1024).toStringAsFixed(2)} KB/s';
    } else {
      return '${(speed / 1024 / 1024).toStringAsFixed(2)} MB/s';
    }
  }

  /// 格式化时间显示
  String _formatTime(double seconds) {
    if (seconds < 0) {
      return '计算中...';
    }
    final int hours = seconds.toInt() ~/ 3600;
    final int minutes = (seconds.toInt() % 3600) ~/ 60;
    final int secs = seconds.toInt() % 60;

    if (hours > 0) {
      return '$hours小时$minutes分$secs秒';
    } else if (minutes > 0) {
      return '$minutes分$secs秒';
    } else {
      return '${secs}秒';
    }
  }

  void cancelDownload() => _task?.cancel();

  @override
  void onClose() {
    cancelDownload();
    super.onClose();
  }
}
