import 'package:flutter/material.dart';

import '../../theme/app_motion.dart';

/// 切换分段后，新内容从所切方向移过来一点并淡入。
/// 内容自己的状态（滚动位置、已加载的数据）不受影响。
class SegmentSwitch extends StatefulWidget {
  const SegmentSwitch({super.key, required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  State<SegmentSwitch> createState() => _SegmentSwitchState();
}

class _SegmentSwitchState extends State<SegmentSwitch>
    with SingleTickerProviderStateMixin {
  late final _controller =
      AnimationController(vsync: this, duration: AppMotion.normal, value: 1);
  late final _progress =
      CurvedAnimation(parent: _controller, curve: AppMotion.standard);
  double _direction = 1;

  @override
  void didUpdateWidget(SegmentSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index == oldWidget.index) return;
    _direction = widget.index > oldWidget.index ? 1 : -1;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _progress.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = AppMotion.reducedMotion(context);
    return FadeTransition(
      opacity: _progress,
      child: AnimatedBuilder(
        animation: _progress,
        child: widget.child,
        builder: (context, child) => Transform.translate(
          offset:
              Offset(still ? 0 : 16 * _direction * (1 - _progress.value), 0),
          child: child,
        ),
      ),
    );
  }
}
