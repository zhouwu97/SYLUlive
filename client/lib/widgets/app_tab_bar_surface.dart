import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../theme/app_theme_tokens.dart';
import 'app_card.dart';

/// 灰底槽里当前项的底色。深色下没有比底槽更浅的现成色，叠一层白让它浮起来。
Color raisedSegmentColor(AppThemeTokens tokens) => tokens.isDark
    ? Color.alphaBlend(Colors.white.withValues(alpha: .13), tokens.searchFill)
    : tokens.card;

/// 页内切换用的标签栏：灰底槽里浮起当前项，可放在 AppBar.bottom 或内容区。
class AppTabBarSurface extends StatelessWidget implements PreferredSizeWidget {
  const AppTabBarSurface({
    super.key,
    required this.child,
    this.margin = const EdgeInsets.fromLTRB(16, 4, 16, 8),
  });

  final TabBar child;
  final EdgeInsetsGeometry margin;

  static const double _height = 44;

  // AppBar 必须同时预留上下留白，避免标签栏挤进标题区或被裁切。
  @override
  Size get preferredSize => Size.fromHeight(_height + margin.vertical);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final radius = AppShape.of(context).md;
    return AppCardSurface(
      height: _height,
      margin: margin,
      decoration: BoxDecoration(
        color: tokens.searchFill,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Theme(
        data: theme.copyWith(
          tabBarTheme: theme.tabBarTheme.copyWith(
            dividerColor: Colors.transparent,
            indicatorSize: TabBarIndicatorSize.tab,
            indicator: _InsetIndicator(BoxDecoration(
              color: raisedSegmentColor(tokens),
              borderRadius: BorderRadius.circular(radius - 3),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: .08),
                  blurRadius: 5,
                  offset: const Offset(0, 1),
                ),
              ],
            )),
            labelColor: tokens.textPrimary,
            unselectedLabelColor: tokens.textPrimary,
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: child,
        ),
      ),
    );
  }
}

/// 浮起块四周留 3px 槽边，标签本身仍占满 44 高度，点击区域不缩小。
class _InsetIndicator extends Decoration {
  const _InsetIndicator(this.inner);

  final BoxDecoration inner;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _InsetIndicatorPainter(inner.createBoxPainter(onChanged));
}

class _InsetIndicatorPainter extends BoxPainter {
  _InsetIndicatorPainter(this.inner);

  final BoxPainter inner;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final rect = (offset & configuration.size!).deflate(3);
    inner.paint(canvas, rect.topLeft, configuration.copyWith(size: rect.size));
  }

  @override
  void dispose() {
    inner.dispose();
    super.dispose();
  }
}
