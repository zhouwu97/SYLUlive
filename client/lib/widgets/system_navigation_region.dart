import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform/app_platform.dart';

/// Flutter 单独从屏幕下沿取样。把样式放在 Navigator 外层，避免路由和弹窗
/// 沿用 AppBar 的深色背景，同时保留页面原有的安全区和手势响应。
class SystemNavigationRegion extends StatelessWidget {
  const SystemNavigationRegion({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!AppPlatforms.current.isAndroid) return child;
    final bottom = max(
      MediaQuery.viewPaddingOf(context).bottom,
      MediaQuery.systemGestureInsetsOf(context).bottom,
    );
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(fit: StackFit.expand, children: [
      child,
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        height: bottom + 1,
        child: IgnorePointer(
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle(
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarDividerColor: Colors.transparent,
              systemNavigationBarContrastEnforced: false,
              systemNavigationBarIconBrightness:
                  dark ? Brightness.light : Brightness.dark,
            ),
            child: const SizedBox.expand(),
          ),
        ),
      ),
    ]);
  }
}
