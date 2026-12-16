import 'package:flutter/material.dart';

import '../theme/app_radius.dart';

/// 弹出菜单覆盖层独立于卡片不透明度，始终保持实色底面。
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
    return PopupMenuButton<T>(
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
      color: color,
      elevation: elevation,
      surfaceTintColor: surfaceTintColor,
      shadowColor: shadowColor,
      shape: menuShape,
      menuPadding: menuPadding,
      itemBuilder: itemBuilder,
      child: child,
    );
  }
}
