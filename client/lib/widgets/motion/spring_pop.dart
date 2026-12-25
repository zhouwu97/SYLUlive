import 'package:flutter/material.dart';

import '../../theme/app_motion.dart';
import 'spring.dart';

/// [active] 变成 true 时从 [from] 弹到原大小；变回 false 不动。
class SpringPop extends StatefulWidget {
  const SpringPop({
    super.key,
    required this.active,
    required this.child,
    this.from = .92,
    this.milliseconds = 350,
    this.bounce = .3,
  });

  final bool active;
  final double from;
  final int milliseconds;
  final double bounce;
  final Widget child;

  @override
  State<SpringPop> createState() => _SpringPopState();
}

class _SpringPopState extends State<SpringPop>
    with SingleTickerProviderStateMixin {
  late final _scale = AnimationController.unbounded(vsync: this, value: 1);

  @override
  void didUpdateWidget(SpringPop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active || oldWidget.active || AppMotion.reducedMotion(context)) {
      return;
    }
    _scale.value = widget.from;
    _scale.springTo(1,
        milliseconds: widget.milliseconds, bounce: widget.bounce);
  }

  @override
  void dispose() {
    _scale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ScaleTransition(scale: _scale, child: widget.child);
}
