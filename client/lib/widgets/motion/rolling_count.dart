import 'package:flutter/material.dart';

import '../../theme/app_motion.dart';

/// 数字变大时新数字从下面滚上来，变小时从上面滚下来。
class RollingCount extends StatefulWidget {
  const RollingCount(this.value, {super.key, this.style, this.animate = true});

  final int value;
  final TextStyle? style;
  final bool animate;

  @override
  State<RollingCount> createState() => _RollingCountState();
}

class _RollingCountState extends State<RollingCount> {
  bool _up = true;

  @override
  void didUpdateWidget(RollingCount oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) _up = widget.value > oldWidget.value;
  }

  @override
  Widget build(BuildContext context) {
    final current = ValueKey(widget.value);
    final still = AppMotion.reducedMotion(context);
    return ClipRect(
      child: AnimatedSwitcher(
        duration: widget.animate && !still ? AppMotion.normal : Duration.zero,
        switchInCurve: AppMotion.standard,
        switchOutCurve: AppMotion.standard.flipped,
        layoutBuilder: (child, previous) => Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [...previous, if (child != null) child],
        ),
        transitionBuilder: (child, animation) {
          final entering = child.key == current;
          return SlideTransition(
            position: Tween(
              begin: Offset(0, entering == _up ? 1 : -1),
              end: Offset.zero,
            ).animate(animation),
            child: FadeTransition(opacity: animation, child: child),
          );
        },
        child: Text('${widget.value}', key: current, style: widget.style),
      ),
    );
  }
}
