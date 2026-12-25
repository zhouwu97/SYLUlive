import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/theme_provider.dart';
import '../theme/app_palette.dart';
import 'app_card.dart';
import 'app_surface_transition.dart';
import 'frosted_glass.dart';

/// 弹窗和底部面板的毛玻璃底面。
///
/// 面板自己负责模糊和底色；子树里的“页面底色”随之变透明、卡片变半透，
/// 各弹窗照常取主题颜色即可，不必各写一套玻璃样式。
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.shape,
    required this.child,
    this.color,
    this.bleedsOffBottom = false,
  });

  final OutlinedBorder shape;
  final Color? color;
  final Widget child;

  /// 底部面板贴着屏幕下沿，只有上边和两侧需要亮边。
  final bool bleedsOffBottom;

  /// 用户开了毛玻璃，且当前外观有背景可透。
  static bool enabledFor(BuildContext context, {bool listen = true}) {
    final theme = Provider.of<ThemeProvider?>(context, listen: listen);
    return theme != null &&
        theme.frostedGlass &&
        theme.canCustomizeCardMaterial;
  }

  /// 玻璃要靠透出背景才成立，遮罩比实色弹窗浅一些。
  static Color barrierOf(BuildContext context) => Colors.black.withValues(
      alpha: Theme.of(context).brightness == Brightness.dark ? .42 : .26);

  static ThemeData _translucent(ThemeData theme) {
    final palette =
        theme.extension<AppPalette>() ?? AppPalette.defaults(theme.brightness);
    // 只改透明度，按颜色推算深浅的地方结果不变。
    Color clear(Color color) => color.withValues(alpha: 0);
    Color soft(Color color) => color.withValues(alpha: color.a * .6);
    // 深色卡片和面板几乎同色，换成一层薄薄的提亮才分得开。
    final card = theme.brightness == Brightness.dark
        ? Colors.white.withValues(alpha: .07)
        : soft(palette.card);
    return theme.copyWith(
      extensions: [
        ...theme.extensions.values.where((item) => item is! AppPalette),
        palette.copyWith(
          background: clear(palette.background),
          surface: clear(palette.surface),
          surfaceElevated: clear(palette.surfaceElevated),
          card: card,
          surfaceMuted: soft(palette.surfaceMuted),
          inputFill: soft(palette.inputFill),
          searchFill: soft(palette.searchFill),
        ),
      ],
      scaffoldBackgroundColor: clear(theme.scaffoldBackgroundColor),
      cardColor: card,
      cardTheme: theme.cardTheme.copyWith(color: card),
      colorScheme: theme.colorScheme
          .copyWith(surface: clear(theme.colorScheme.surface)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette =
        theme.extension<AppPalette>() ?? AppPalette.defaults(theme.brightness);
    // 面板开着时关掉毛玻璃，直接变回实色。
    final frosted = enabledFor(context);
    final strength =
        frosted ? context.watch<ThemeProvider>().frostedGlassStrength : 0;
    final progress = AppSurfaceTransition.progressOf(context);
    final fill = (color ?? palette.background)
        .withValues(alpha: (1 - .48 * strength) * progress);
    return ClipPath(
      clipper: ShapeBorderClipper(shape: shape),
      child: FrostedGlass(
        enabled: frosted,
        overContent: true,
        sigma: 14 * progress,
        child: DecoratedBox(
          decoration: BoxDecoration(color: fill),
          child: CustomPaint(
            foregroundPainter: _EdgePainter(
              shape.copyWith(side: glassEdge(context)),
              bleedsOffBottom ? 40 : 0,
            ),
            child: Theme(
              data: _translucent(theme),
              child: Material(
                type: MaterialType.transparency,
                child: AppSurfaceTransition.foreground(context,
                    progress: progress, child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EdgePainter extends CustomPainter {
  const _EdgePainter(this.shape, this.overflow);

  final OutlinedBorder shape;
  final double overflow;

  @override
  void paint(Canvas canvas, Size size) => shape.paint(
      canvas, Rect.fromLTWH(0, 0, size.width, size.height + overflow));

  @override
  bool shouldRepaint(_EdgePainter old) =>
      shape != old.shape || overflow != old.overflow;
}
