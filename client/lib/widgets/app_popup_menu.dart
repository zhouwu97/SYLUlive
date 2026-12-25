import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../theme/app_radius.dart';
import 'app_surface_transition.dart';
import 'glass_panel.dart';

/// 弹出菜单的统一入口：开了毛玻璃时用玻璃底，否则是实色底。
class AppPopupMenuButton<T> extends StatelessWidget {
  const AppPopupMenuButton({
    super.key,
    required this.itemBuilder,
    this.onSelected,
    this.onOpened,
    this.onCanceled,
    this.icon,
    this.child,
    this.tooltip,
    this.color,
    this.shape,
    this.elevation,
    this.padding = const EdgeInsets.all(8),
    this.offset = Offset.zero,
    this.enabled = true,
    this.iconSize,
    this.constraints,
    this.position,
    this.useRootNavigator = false,
    this.surfaceTintColor,
    this.shadowColor,
    this.menuPadding,
    this.initialValue,
  });

  final PopupMenuItemBuilder<T> itemBuilder;
  final PopupMenuItemSelected<T>? onSelected;
  final VoidCallback? onOpened;
  final VoidCallback? onCanceled;
  final Widget? icon;
  final Widget? child;
  final String? tooltip;
  final Color? color;
  final ShapeBorder? shape;
  final double? elevation;
  final EdgeInsetsGeometry padding;
  final Offset offset;
  final bool enabled;
  final double? iconSize;
  final BoxConstraints? constraints;
  final PopupMenuPosition? position;
  final bool useRootNavigator;
  final Color? surfaceTintColor;
  final Color? shadowColor;
  final EdgeInsetsGeometry? menuPadding;
  final T? initialValue;

  @override
  Widget build(BuildContext context) {
    final theme = PopupMenuTheme.of(context);
    final menuShape = shape ??
        theme.shape ??
        const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(AppRadius.lg)));
    final glass = menuShape is OutlinedBorder && GlassPanel.enabledFor(context);
    final button = PopupMenuButton<T>(
      initialValue: initialValue,
      icon: icon,
      tooltip: tooltip,
      onSelected: onSelected,
      onOpened: onOpened,
      onCanceled: onCanceled,
      padding: padding,
      offset: offset,
      enabled: enabled,
      iconSize: iconSize,
      constraints: constraints,
      position: position,
      useRootNavigator: useRootNavigator,
      // 玻璃底由外层的 GlassPanel 画，菜单自己不再铺底色和阴影。
      color: glass ? Colors.transparent : color,
      elevation: glass ? 0 : elevation,
      surfaceTintColor: glass ? Colors.transparent : surfaceTintColor,
      shadowColor: shadowColor,
      shape: menuShape,
      menuPadding: menuPadding,
      itemBuilder: itemBuilder,
      child: child,
    );
    return _GlassMenuScope(
      shape: glass ? menuShape : null,
      color: color ??
          theme.color ??
          Theme.of(context).extension<AppPalette>()?.card,
      child: button,
    );
  }
}

/// 菜单路由会把按钮外的 InheritedTheme 包到菜单外层。玻璃底借此放在
/// 菜单自带的淡入层之外，否则滤镜在离屏层里采不到背景，会闪黑。
class _GlassMenuScope extends InheritedTheme {
  const _GlassMenuScope({
    required this.shape,
    required this.color,
    required super.child,
  });

  /// 为空表示不用玻璃底。
  final OutlinedBorder? shape;
  final Color? color;

  @override
  Widget wrap(BuildContext context, Widget child) => shape == null
      ? child
      : _GlassMenu(shape: shape!, color: color, child: child);

  @override
  bool updateShouldNotify(_GlassMenuScope oldWidget) => false;
}

class _GlassMenu extends StatelessWidget {
  const _GlassMenu(
      {required this.shape, required this.color, required this.child});

  final OutlinedBorder shape;
  final Color? color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final panel = GlassPanel(shape: shape, color: color, child: child);
    return AnimatedBuilder(
      animation: ModalRoute.of(context)!.animation!,
      child: panel,
      builder: (context, child) {
        // 与菜单自带的淡入同一段。
        final progress = const Interval(0, 1 / 3)
            .transform(ModalRoute.of(context)!.animation!.value);
        return CustomPaint(
          painter: _MenuShadowPainter(shape, progress),
          child: AppSurfaceTransition(progress: progress, child: child!),
        );
      },
    );
  }
}

/// 菜单没有遮罩，靠阴影和页面分开；只画在外圈，不弄脏玻璃底。
class _MenuShadowPainter extends CustomPainter {
  const _MenuShadowPainter(this.shape, this.progress);

  final OutlinedBorder shape;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas
      ..save()
      ..clipPath(Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(rect.inflate(60))
        ..addPath(shape.getOuterPath(rect), Offset.zero))
      ..drawPath(
          shape.getOuterPath(rect.shift(const Offset(0, 6))),
          Paint()
            ..color = Colors.black.withValues(alpha: .18 * progress)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12))
      ..restore();
  }

  @override
  bool shouldRepaint(_MenuShadowPainter old) =>
      shape != old.shape || progress != old.progress;
}
