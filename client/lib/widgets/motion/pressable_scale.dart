import 'package:flutter/material.dart';

import '../../theme/app_motion.dart';

/// 按住时整个按钮缩小一点，松手弹回。只负责外观，点击仍由里面的按钮处理。
class PressableScale extends StatefulWidget {
  const PressableScale({
    super.key,
    required this.child,
    this.enabled = true,
    this.scale = .97,
  });

  final Widget child;
  final bool enabled;
  final double scale;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
  bool _down = false;

  void _set(bool down) {
    if (_down != down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: widget.enabled ? (_) => _set(true) : null,
        onPointerUp: (_) => _set(false),
        onPointerCancel: (_) => _set(false),
        child: AnimatedScale(
          scale: _down && !AppMotion.reducedMotion(context) ? widget.scale : 1,
          duration: AppMotion.tab,
          curve: AppMotion.standard,
          child: widget.child,
        ),
      );
}
