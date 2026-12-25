import 'package:flutter/animation.dart';
import 'package:flutter/physics.dart';

/// 弹簧动画，可以在中途改目标，从当前位置和速度接着走。
/// 有回弹时数值会越过目标，控制器要用 [AnimationController.unbounded]。
extension SpringController on AnimationController {
  TickerFuture springTo(
    double target, {
    int milliseconds = 350,
    double bounce = .15,
  }) =>
      animateWith(SpringSimulation(
        SpringDescription.withDurationAndBounce(
          duration: Duration(milliseconds: milliseconds),
          bounce: bounce,
        ),
        value,
        target,
        isAnimating ? velocity : 0,
        snapToEnd: true,
      ));
}
