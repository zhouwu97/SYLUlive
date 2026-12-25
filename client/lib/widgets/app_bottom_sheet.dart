import 'package:flutter/material.dart';

import '../theme/app_motion.dart';
import '../theme/app_radius.dart';
import 'app_card.dart';
import 'glass_panel.dart';
import 'package:timetable/campus_theme.dart' show AppSheetHandle;

/// 底部弹层独立于卡片不透明度：开毛玻璃时整块面板是玻璃，否则为实色。
///
/// 自带深色底面或长文列表、不适合透出背景的弹层传 [glass] 为 false。
Future<T?> showAppModalBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
  String? barrierLabel,
  double? elevation,
  ShapeBorder? shape,
  Clip? clipBehavior,
  BoxConstraints? constraints,
  Color? barrierColor,
  bool isScrollControlled = false,
  double scrollControlDisabledMaxHeightRatio = 9 / 16,
  bool useRootNavigator = false,
  bool isDismissible = true,
  bool enableDrag = true,
  bool? showDragHandle,
  bool useSafeArea = false,
  RouteSettings? routeSettings,
  AnimationController? transitionAnimationController,
  Offset? anchorPoint,
  AnimationStyle? sheetAnimationStyle,
  bool? requestFocus,
  bool glass = true,
}) {
  final frosted = glass && GlassPanel.enabledFor(context, listen: false);
  return showModalBottomSheet<T>(
    context: context,
    builder: (sheetContext) => AppSolidSurfaceScope(
      child: !frosted
          ? builder(sheetContext)
          : GlassPanel(
              bleedsOffBottom: true,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(
                    top: Radius.circular(AppRadius.sheet)),
              ),
              color: (backgroundColor?.a ?? 0) == 0 ? null : backgroundColor,
              child: showDragHandle == true
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const AppSheetHandle(
                            margin: EdgeInsets.symmetric(vertical: 14)),
                        Flexible(child: Builder(builder: builder)),
                      ],
                    )
                  : Builder(builder: builder),
            ),
    ),
    backgroundColor: frosted ? Colors.transparent : backgroundColor,
    barrierLabel: barrierLabel,
    elevation: frosted ? 0 : elevation,
    shape: shape,
    clipBehavior: clipBehavior,
    constraints: constraints,
    barrierColor:
        barrierColor ?? (frosted ? GlassPanel.barrierOf(context) : null),
    isScrollControlled: isScrollControlled,
    scrollControlDisabledMaxHeightRatio: scrollControlDisabledMaxHeightRatio,
    useRootNavigator: useRootNavigator,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    showDragHandle: frosted ? false : showDragHandle,
    useSafeArea: useSafeArea,
    routeSettings: routeSettings,
    transitionAnimationController: transitionAnimationController,
    anchorPoint: anchorPoint,
    sheetAnimationStyle: sheetAnimationStyle ??
        const AnimationStyle(
          duration: AppMotion.page,
          reverseDuration: AppMotion.sheetExit,
        ),
    requestFocus: requestFocus,
  );
}
