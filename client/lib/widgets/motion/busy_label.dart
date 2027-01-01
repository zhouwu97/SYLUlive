import 'package:flutter/material.dart';

import '../../theme/app_motion.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 提交按钮里的内容：文字 → 转圈 → 对勾加文字。
class BusyLabel extends StatelessWidget {
  const BusyLabel({
    super.key,
    required this.label,
    this.busy = false,
    this.done = false,
    this.style,
  });

  final String label;
  final bool busy;
  final bool done;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final color = DefaultTextStyle.of(context).style.color;
    return AnimatedSwitcher(
      duration: AppMotion.duration(context, const Duration(milliseconds: 260)),
      switchInCurve: AppMotion.standard,
      switchOutCurve: const Threshold(.6),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
            scale: Tween(begin: .8, end: 1.0).animate(animation), child: child),
      ),
      child: busy
          ? SizedBox.square(
              key: const ValueKey('busy'),
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2.4, color: color),
            )
          : Row(
              key: ValueKey((label, done)),
              mainAxisSize: MainAxisSize.min,
              children: [
                if (done) ...[
                  const Icon(AppIcons.check, size: 20),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style),
                ),
              ],
            ),
    );
  }
}
