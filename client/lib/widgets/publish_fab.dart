import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/app_motion.dart';
import '../theme/app_theme_style.dart';
import '../theme/app_theme_tokens.dart';
import 'motion/pressable_scale.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 首页和集市右下角的发布按钮，往下看时收起。
class PublishFab extends StatelessWidget {
  const PublishFab({
    super.key,
    required this.visible,
    required this.onPressed,
    this.tooltip = '发布',
  });

  final ValueNotifier<bool> visible;
  final VoidCallback onPressed;
  final String tooltip;

  /// 往下看时收起发布按钮，往回滑再出现。
  static bool handleScroll(
    ValueNotifier<bool> visible,
    UserScrollNotification notification,
  ) {
    if (notification.metrics.axis == Axis.vertical) {
      if (notification.direction == ScrollDirection.reverse) {
        visible.value = false;
      } else if (notification.direction == ScrollDirection.forward) {
        visible.value = true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return ValueListenableBuilder<bool>(
      valueListenable: visible,
      builder: (context, visible, child) => IgnorePointer(
        ignoring: !visible,
        child: AnimatedScale(
          scale: visible ? 1 : 0,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : AppMotion.tab,
          curve: AppMotion.movement,
          child: child,
        ),
      ),
      child: ThemeOrnamented(
        slot: 'fab',
        child: SizedBox.square(
          dimension: 52,
          child: PressableScale(
            scale: .92,
            child: FloatingActionButton(
            // 窄宽屏切换底栏/侧栏与路由返回叠加时，固定 heroTag 会触发重复 Hero 断言。
            heroTag: null,
            tooltip: tooltip,
            onPressed: onPressed,
            backgroundColor: tokens.primaryFill,
            elevation: 2,
            shape: const CircleBorder(),
            child:
                Icon(AppIcons.plus, color: tokens.onPrimaryFill, size: 28),
          ),
          ),
        ),
      ),
    );
  }
}
