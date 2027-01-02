import 'package:flutter/material.dart';
import 'package:xuan_downloader/xuan_downloader.dart';

import '../services/device_transfer_worker.dart';
import 'motor_progress_indicator_xuan.dart';
import 'segmented_download_progress_indicator.dart';

class TransferProgressBar extends StatelessWidget {
  const TransferProgressBar({super.key, required this.progress});

  final DeviceTransferProgress? progress;

  @override
  Widget build(BuildContext context) {
    final update = progress;
    final ranges = update?.ranges;
    if (update == null || ranges == null) {
      return LinearProgressIndicator(value: update?.fraction);
    }
    return SegmentedDownloadProgressIndicator(
      minHeight: 4,
      progress: DownloadProgress(
        update.bytes,
        update.total,
        update.bytesPerSecond,
        ranges: [
          for (final range in ranges)
            DownloadRange(
              range.start,
              range.endExclusive,
              range.endExclusive - range.start,
            ),
        ],
      ),
    );
  }
}

class TransferProgressIcon extends StatelessWidget {
  const TransferProgressIcon({super.key, required this.value});

  final double? value;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onPrimary;
    return Stack(
      alignment: Alignment.center,
      children: [
        SizedBox.square(
          dimension: 32,
          child: MotorCircularProgressIndicator(
            value: value,
            strokeWidth: 3,
            color: color,
            backgroundColor: color.withValues(alpha: 0.24),
            semanticsLabel: '传输进度',
          ),
        ),
        Icon(Icons.swap_vert_rounded, color: color, size: 24),
      ],
    );
  }
}

class TransferToastCard extends StatelessWidget {
  const TransferToastCard(this.title, this.body, {super.key});
  final String title;
  final List<Widget> body;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 28, bottom: 6),
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        ...body,
      ],
    ),
  );
}

class TransferStatusText extends StatelessWidget {
  const TransferStatusText(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) {
    final strut = StrutStyle.fromTextStyle(
      DefaultTextStyle.of(context).style,
      forceStrutHeight: true,
      height: 1.5,
    );
    return Stack(
      children: [
        ExcludeSemantics(child: Text('\n', strutStyle: strut)),
        Text(
          message,
          strutStyle: strut,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}
