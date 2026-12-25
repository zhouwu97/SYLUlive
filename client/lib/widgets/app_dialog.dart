import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_motion.dart';
import '../theme/app_radius.dart';
import '../theme/app_theme_tokens.dart';
import 'app_card.dart';
import 'app_surface_transition.dart';
import 'glass_panel.dart';

/// 弹窗覆盖层独立于卡片不透明度：开毛玻璃时弹窗本身是玻璃，否则为实色。
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useSafeArea = true,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  Offset? anchorPoint,
  TraversalEdgeBehavior? traversalEdgeBehavior,
  bool fullscreenDialog = false,
  bool? requestFocus,
  AnimationStyle? animationStyle,
}) {
  if (GlassPanel.enabledFor(context, listen: false)) {
    final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
    return navigator.push<T>(_GlassDialogRoute<T>(
      context: context,
      builder: (dialogContext) => AppSolidSurfaceScope(
        child: _DialogEntrance(child: builder(dialogContext)),
      ),
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      barrierColor: barrierColor ?? GlassPanel.barrierOf(context),
      barrierDismissible: barrierDismissible,
      barrierLabel: barrierLabel,
      useSafeArea: useSafeArea,
      settings: routeSettings,
      anchorPoint: anchorPoint,
      traversalEdgeBehavior:
          traversalEdgeBehavior ?? TraversalEdgeBehavior.closedLoop,
      fullscreenDialog: fullscreenDialog,
      requestFocus: requestFocus,
      animationStyle: animationStyle,
    ));
  }
  return showDialog<T>(
    context: context,
    builder: (dialogContext) => AppSolidSurfaceScope(
      child: _DialogEntrance(child: builder(dialogContext)),
    ),
    barrierDismissible: barrierDismissible,
    barrierColor: barrierColor,
    barrierLabel: barrierLabel,
    useSafeArea: useSafeArea,
    useRootNavigator: useRootNavigator,
    routeSettings: routeSettings,
    anchorPoint: anchorPoint,
    traversalEdgeBehavior: traversalEdgeBehavior,
    fullscreenDialog: fullscreenDialog,
    requestFocus: requestFocus,
    animationStyle: animationStyle,
  );
}

/// 系统弹窗整窗淡入会让模糊层采不到背景；这里改由玻璃底面和内容分别淡入。
class _GlassDialogRoute<T> extends DialogRoute<T> {
  _GlassDialogRoute({
    required super.context,
    required super.builder,
    super.themes,
    super.barrierColor,
    super.barrierDismissible,
    super.barrierLabel,
    super.useSafeArea,
    super.settings,
    super.requestFocus,
    super.anchorPoint,
    super.traversalEdgeBehavior,
    super.fullscreenDialog,
    super.animationStyle,
  });

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation, Widget child) =>
      AppSurfaceFadeTransition(
        opacity: animation.drive(CurveTween(curve: Curves.easeOut)),
        child: child,
      );
}

/// 保留系统 Dialog 的布局、安全区、键盘避让与语义，底面随毛玻璃设置切换。
class AppDialog extends Dialog {
  const AppDialog({
    super.key,
    super.backgroundColor,
    super.elevation,
    super.shadowColor,
    super.surfaceTintColor,
    super.insetAnimationDuration,
    super.insetAnimationCurve,
    super.insetPadding,
    super.clipBehavior,
    super.shape,
    super.alignment,
    super.child,
    super.semanticsRole,
    super.constraints,
  });

  @override
  Widget build(BuildContext context) {
    final theme = DialogTheme.of(context);
    final dialogShape = shape ??
        theme.shape ??
        const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(AppRadius.lg)));
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      insetAnimationDuration: insetAnimationDuration,
      insetAnimationCurve: insetAnimationCurve,
      insetPadding: insetPadding,
      clipBehavior: Clip.none,
      shape: dialogShape,
      alignment: alignment,
      constraints: constraints,
      semanticsRole: semanticsRole,
      child: GlassPanel.enabledFor(context) && dialogShape is OutlinedBorder
          ? GlassPanel(
              shape: dialogShape,
              color: backgroundColor ??
                  theme.backgroundColor ??
                  Theme.of(context).colorScheme.surfaceContainerHigh,
              child: child ?? const SizedBox.shrink(),
            )
          : AppCardMaterial(
        followCardOpacity: false,
        elevation: elevation ?? theme.elevation ?? 6,
        shadowColor: shadowColor ?? theme.shadowColor,
        surfaceTintColor: surfaceTintColor ?? theme.surfaceTintColor,
        color: backgroundColor ??
            theme.backgroundColor ??
            Theme.of(context).colorScheme.surfaceContainerHigh,
        shape: dialogShape,
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}

/// 居中的标题和说明，下方是等宽的胶囊按钮。
///
/// 页面照常传 [TextButton]、[FilledButton]，外观由这里统一：最后一个是主操作，
/// 用红色标出的是危险操作，其余是灰底的次要操作。
class AppAlertDialog extends AlertDialog {
  const AppAlertDialog({
    super.key,
    super.icon,
    super.iconPadding,
    super.iconColor,
    super.title,
    super.titlePadding,
    super.titleTextStyle,
    super.content,
    super.contentPadding,
    super.contentTextStyle,
    super.actions,
    super.actionsPadding,
    super.backgroundColor,
    super.elevation,
    super.shadowColor,
    super.surfaceTintColor,
    super.semanticLabel,
    super.insetPadding,
    super.clipBehavior,
    super.shape,
    super.alignment,
    super.scrollable,
    super.constraints,
  });

  /// 纯文字的弹窗固定这个宽度，避免每个弹窗宽窄不一。
  static const _width = 312.0;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final dialogTheme = DialogTheme.of(context);
    final plain = content == null || content is Text;

    Widget? head = title == null
        ? null
        : Padding(
            padding: titlePadding ?? const EdgeInsets.fromLTRB(24, 0, 24, 0),
            child: DefaultTextStyle(
              style: titleTextStyle ??
                  dialogTheme.titleTextStyle ??
                  Theme.of(context).textTheme.titleMedium!,
              textAlign: TextAlign.center,
              child: Semantics(container: true, child: title),
            ),
          );
    if (icon != null) {
      head = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: iconPadding ?? const EdgeInsets.only(bottom: 10),
            child: IconTheme(
              data: IconThemeData(size: 30, color: iconColor ?? tokens.primary),
              child: Center(child: icon),
            ),
          ),
          if (head != null) head,
        ],
      );
    }

    Widget? body = content == null
        ? null
        : Padding(
            padding: contentPadding ??
                EdgeInsets.fromLTRB(24, head == null ? 0 : (plain ? 8 : 16), 24, 0),
            child: DefaultTextStyle(
              style: contentTextStyle ??
                  Theme.of(context).textTheme.bodyMedium!.copyWith(
                        fontSize: 14.5,
                        height: 1.5,
                        color: tokens.textSecondary,
                      ),
              textAlign: plain ? TextAlign.center : TextAlign.start,
              child: Semantics(container: true, child: content),
            ),
          );
    if (scrollable && body != null) {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [if (head != null) head, body],
      );
      head = null;
    }
    if (body != null && (plain || scrollable)) {
      body = SingleChildScrollView(child: body);
    }

    Widget child = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 26),
        if (head != null) head,
        if (body != null) Flexible(child: body),
        if (actions?.isNotEmpty ?? false)
          Padding(
            padding: actionsPadding ?? const EdgeInsets.fromLTRB(18, 22, 18, 18),
            child: AppDialogActions(children: actions!),
          )
        else
          const SizedBox(height: 24),
      ],
    );
    child = plain
        ? SizedBox(width: _width, child: child)
        : ConstrainedBox(
            constraints: const BoxConstraints(minWidth: _width),
            child: IntrinsicWidth(child: child),
          );

    return AppDialog(
      backgroundColor: backgroundColor,
      elevation: elevation,
      shadowColor: shadowColor,
      surfaceTintColor: surfaceTintColor,
      insetPadding: insetPadding ??
          const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      clipBehavior: clipBehavior,
      shape: shape,
      alignment: alignment,
      constraints: constraints,
      semanticsRole: SemanticsRole.alertDialog,
      child: Semantics(
        scopesRoute: true,
        explicitChildNodes: true,
        namesRoute: true,
        label: semanticLabel ??
            MaterialLocalizations.of(context).alertDialogLabel,
        child: child,
      ),
    );
  }
}

/// 弹窗底部的一排按钮：两个短按钮并排，其余上下排列、主操作在最上面。
class AppDialogActions extends StatelessWidget {
  const AppDialogActions({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    // 次要按钮的底色按弹窗底面推算，深色下也看得出轮廓。
    final muted = Color.alphaBlend(
        tokens.textPrimary.withValues(alpha: tokens.isDark ? .12 : .06),
        tokens.surfaceElevated);
    final label = Theme.of(context).textTheme.labelLarge!.copyWith(
        fontSize: 16, height: 1.25, fontWeight: FontWeight.w600);
    final soleAction = children.length == 1;
    final buttons = [
      for (final (index, action) in children.indexed)
        _styled(action, tokens, muted, label,
            last: index == children.length - 1, sole: soleAction),
    ];
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final sideBySide = children.length == 2 &&
        children.every((action) => _labelLength(action) * scale <= 6);
    return Theme(
      data: Theme.of(context).copyWith(
        // 包在 Builder 等组件里的按钮取不到上面的角色，用主题兜住尺寸和底色。
        textButtonTheme: TextButtonThemeData(
            style: _style(muted, tokens.textPrimary, tokens, label)),
        filledButtonTheme: FilledButtonThemeData(
            style: _style(
                tokens.primaryFill, tokens.onPrimaryFill, tokens, label)),
      ),
      child: sideBySide
          ? Row(
              children: [
                Expanded(child: buttons.first),
                const SizedBox(width: 10),
                Expanded(child: buttons.last),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: buttons.reversed.toList(),
            ),
    );
  }

  static int _labelLength(Widget action) {
    final label = action is ButtonStyleButton ? action.child : null;
    return label is Text ? label.data?.length ?? 4 : 4;
  }

  static ButtonStyle _style(
          Color background, Color foreground, AppThemeTokens tokens,
          TextStyle label) =>
      ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(0, 46)),
        padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
        shape: const WidgetStatePropertyAll(StadiumBorder()),
        side: const WidgetStatePropertyAll(BorderSide.none),
        elevation: const WidgetStatePropertyAll(0),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: WidgetStatePropertyAll(label),
        backgroundColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.disabled)
                ? tokens.surfaceMuted
                : background),
        foregroundColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.disabled)
                ? tokens.textDisabled
                : foreground),
      );

  static Widget _styled(
      Widget action, AppThemeTokens tokens, Color muted, TextStyle label,
      {required bool last, required bool sole}) {
    if (action is! ButtonStyleButton) return action;
    final emphasized = action is FilledButton || action is ElevatedButton;
    final given = emphasized
        ? action.style?.backgroundColor?.resolve(const {})
        : action.style?.foregroundColor?.resolve(const {});
    final danger = given != null && _isRed(given) && given != tokens.primary;
    final (background, foreground) = switch ((danger, emphasized || last)) {
      (true, true) => (AppColors.dangerFill, Colors.white),
      (true, false) => (muted, tokens.error),
      (false, true) when sole && !emphasized => (
          tokens.primaryContainer,
          tokens.onPrimaryContainer
        ),
      (false, true) => (tokens.primaryFill, tokens.onPrimaryFill),
      _ => (muted, tokens.textPrimary),
    };
    final style = _style(background, foreground, tokens, label);
    final child = action.child ?? const SizedBox.shrink();
    return switch (action) {
      FilledButton() => FilledButton(
          key: action.key,
          onPressed: action.onPressed,
          style: style,
          child: child),
      ElevatedButton() => ElevatedButton(
          key: action.key,
          onPressed: action.onPressed,
          style: style,
          child: child),
      OutlinedButton() => OutlinedButton(
          key: action.key,
          onPressed: action.onPressed,
          style: style,
          child: child),
      TextButton() => TextButton(
          key: action.key,
          onPressed: action.onPressed,
          style: style,
          child: child),
      _ => action,
    };
  }

  static bool _isRed(Color color) {
    final hsv = HSVColor.fromColor(color);
    return hsv.saturation > .45 && (hsv.hue < 14 || hsv.hue > 345);
  }
}

/// 弹窗从略小的尺寸长到正常大小，淡入仍由路由负责。
class _DialogEntrance extends StatelessWidget {
  const _DialogEntrance({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null || AppMotion.reducedMotion(context)) return child;
    return ScaleTransition(
      scale: animation.drive(Tween(begin: .92, end: 1.0)
          .chain(CurveTween(curve: Curves.easeOutCubic))),
      child: child,
    );
  }
}
