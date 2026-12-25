import 'package:flutter/material.dart';

import 'motor_progress_indicator_xuan.dart';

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

/// The draggable toast measures its content only once. Reserve both lines
/// before progress arrives, including when Android switches fallback fonts.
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
