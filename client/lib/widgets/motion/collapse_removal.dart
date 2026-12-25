import 'package:flutter/material.dart';

import '../../theme/app_motion.dart';

/// 删除的一行先淡出再收起。[removing] 变 true 后等 [duration] 再真正移除数据。
class CollapseRemoval extends StatelessWidget {
  const CollapseRemoval({
    super.key,
    required this.removing,
    required this.child,
  });

  static const duration = Duration(milliseconds: 340);

  final bool removing;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: removing ? 1 : 0),
        duration: AppMotion.duration(context, duration),
        child: child,
        builder: (context, t, child) {
          final collapse =
              const Interval(.35, 1, curve: AppMotion.movement).transform(t);
          return ClipRect(
            clipBehavior: t == 0 ? Clip.none : Clip.hardEdge,
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: 1 - collapse,
              child: Opacity(
                  opacity: 1 - (t / .35).clamp(0.0, 1.0), child: child),
            ),
          );
        },
      );
}
