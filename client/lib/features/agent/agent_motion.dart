import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../widgets/motion/pressable_scale.dart';

class AiPressable extends StatelessWidget {
  const AiPressable({
    super.key,
    required this.child,
    this.onTap,
    this.tooltip,
  });

  final Widget child;
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final tap = onTap;
    final body = PressableScale(
      enabled: tap != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap == null
            ? null
            : () {
                HapticFeedback.lightImpact();
                tap();
              },
        child: child,
      ),
    );
    final tip = tooltip;
    return Semantics(
      button: true,
      enabled: tap != null,
      label: tip,
      child: tip == null
          ? body
          : Tooltip(message: tip, excludeFromSemantics: true, child: body),
    );
  }
}
