import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/theme_provider.dart';
import '../theme/app_theme_tokens.dart';
import 'frosted_glass.dart';
import 'global_background_wrapper.dart';
import 'opacity_safe_backdrop_filter.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 浮在内容上方的玻璃胶囊：首页顶栏、悬浮返回键和更多按钮共用。
class GlassCapsule extends StatelessWidget {
  const GlassCapsule({
    super.key,
    required this.child,
    this.height = 44,
    this.radius = 22,
    this.color,
  });

  /// 深色照片上的胶囊：固定深底，配白色图标。
  const GlassCapsule.onPhoto({
    super.key,
    required this.child,
    this.height = 44,
    this.radius = 22,
  }) : color = const Color(0x59000000);

  final Widget child;
  final double? height;
  final double radius;
  final Color? color;

  /// 二级页固定顶栏下面不会滚过内容，只有柔化过的壁纸，不必实时模糊。
  static bool _onPlainAppBar(BuildContext context) =>
      context.findAncestorWidgetOfExactType<AppBar>() != null &&
      Scrollable.maybeOf(context) == null &&
      Scaffold.maybeOf(context)?.widget.extendBodyBehindAppBar == false &&
      CustomBackgroundLayer.isSoft(context);

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final blur = context.select<ThemeProvider?, bool>(
      (theme) => theme?.frostedGlass ?? false,
    );
    final flat = blur && color == null && _onPlainAppBar(context);
    final glass = tokens.card.withValues(alpha: blur ? .52 : .95);
    final shape = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: color != null
            ? null
            : [
                BoxShadow(
                  color:
                      Colors.black.withValues(alpha: tokens.isDark ? .3 : .07),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: OpacitySafeBackdropFilter(
          enabled: blur && !flat,
          filter: glassBlurFilter(22, dark: tokens.isDark),
          blendMode: BlendMode.srcOver,
          child: Container(
            height: height,
            color: color ??
                (flat
                    ? Color.alphaBlend(
                        glass, FrostedGlass.softTint(tokens.isDark))
                    : glass),
            // 描边画在前景，不占按钮的点按区域。
            foregroundDecoration: BoxDecoration(
              borderRadius: shape,
              border: Border.all(
                width: .8,
                color: Colors.white.withValues(
                  alpha: color != null || tokens.isDark ? .12 : .7,
                ),
              ),
            ),
            child: IconTheme.merge(
              data: IconThemeData(
                color: color == null ? tokens.textPrimary : Colors.white,
              ),
              child: Material(type: MaterialType.transparency, child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// 胶囊里的图标按钮，可带未读红点。
class GlassCapsuleButton extends StatelessWidget {
  const GlassCapsuleButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.dot = false,
    this.width = 44,
  });

  final String tooltip;
  final Widget icon;
  final VoidCallback? onPressed;
  final bool dot;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        height: 44,
        child: Stack(
          alignment: Alignment.center,
          children: [
            IconButton(
              tooltip: tooltip,
              onPressed: onPressed,
              color: IconTheme.of(context).color,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.expand(),
              icon: icon,
            ),
            if (dot)
              const Positioned(
                top: 10,
                right: 10,
                child: IgnorePointer(
                  child: CircleAvatar(
                    radius: 4,
                    // theme: fixed — 未读红点
                    backgroundColor: Color(0xFFFF3B30),
                  ),
                ),
              ),
          ],
        ),
      );
}

/// 胶囊形返回键，用在自绘顶栏上；AppBar 里的返回键由主题统一绘制。
class GlassBackButton extends StatelessWidget {
  const GlassBackButton({super.key, this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => GlassCapsule(
        child: GlassCapsuleButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          icon: const Icon(AppIcons.back, size: 19),
          onPressed: onPressed ?? () => Navigator.maybePop(context),
        ),
      );
}

/// 开毛玻璃时 AppBar 里的返回键，与右侧的操作胶囊同一材质。
final glassBackIconTheme = ActionIconThemeData(
  backButtonIconBuilder: (context) {
    const icon = SizedBox.square(
      dimension: 44,
      child: Icon(AppIcons.back, size: 19),
    );
    // 看图、相机等页面的顶栏是黑底白箭头。
    final onPhoto = Theme.of(context).brightness == Brightness.light &&
        (IconTheme.of(context).color?.computeLuminance() ?? 0) > .8;
    // AppBar 只给图标留 40，圆底比它大一圈，左缘对齐 16 的页边距。
    return Transform.translate(
      offset: const Offset(10, 0),
      child: SizedBox.square(
        dimension: 40,
        child: OverflowBox(
          minWidth: 44,
          maxWidth: 44,
          minHeight: 44,
          maxHeight: 44,
          child: onPhoto
              ? const GlassCapsule.onPhoto(child: icon)
              : const GlassCapsule(child: icon),
        ),
      ),
    );
  },
);

/// AppBar 右侧的图标操作，收进一个胶囊。
class GlassCapsuleActions extends StatelessWidget {
  const GlassCapsuleActions({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => children.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(right: 16),
          child: Center(
            child: GlassCapsule(
              child: IconButtonTheme(
                data: IconButtonThemeData(
                  style: IconButton.styleFrom(
                    fixedSize: const Size.square(44),
                    minimumSize: const Size.square(44),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: children),
              ),
            ),
          ),
        );
}
