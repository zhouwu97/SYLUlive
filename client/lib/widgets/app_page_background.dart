import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/theme_provider.dart';
import '../theme/app_theme_tokens.dart';
import 'global_background_wrapper.dart';

/// 普通二级内容页共用的背景入口，覆盖加载、空数据和失败分支。
/// 页面仍保留自己的 Scaffold、导航、表单状态和滚动控制器。
class AppPageBackground extends StatelessWidget {
  const AppPageBackground({super.key, required this.builder});

  final WidgetBuilder builder;

  // 与 GlobalBackgroundWrapper 绘制的槽位一致，二级页不继承首页的壁纸开关。
  static bool showsWallpaper(BuildContext context) {
    final theme = context.watch<ThemeProvider?>();
    if (theme == null) return false;
    if (!theme.usesThemeWallpapers) return theme.shouldShowCustomBackground;
    return theme.themeBackdrop != null ||
        theme.themeWallpaperFor(
                secondary: ModalRoute.isFirstOf(context) == false) !=
            null;
  }

  static Color? color(BuildContext context, Color? fallback) =>
      showsWallpaper(context) ? Colors.transparent : fallback;

  @override
  Widget build(BuildContext context) {
    final appearance = context.watch<ThemeProvider?>();
    if (appearance == null) return Builder(builder: builder);
    final theme = Theme.of(context);
    final custom = showsWallpaper(context);
    return GlobalBackgroundWrapper(
      child: Theme(
        data: custom
            ? theme.copyWith(
                scaffoldBackgroundColor: Colors.transparent,
                appBarTheme: theme.appBarTheme.copyWith(
                  backgroundColor: Colors.transparent,
                  surfaceTintColor: Colors.transparent,
                  elevation: 0,
                  scrolledUnderElevation: 0,
                ),
              )
            : theme,
        child: Builder(builder: builder),
      ),
    );
  }
}

/// 自选照片的明暗与前景色无关，顶栏下沿渐隐以保留壁纸的连续性。
class PhotoHeaderBackdrop extends StatelessWidget {
  const PhotoHeaderBackdrop({super.key, this.child});

  final Widget? child;

  @override
  Widget build(BuildContext context) {
    if (context.watch<ThemeProvider?>()?.needsPhotoContrast != true) {
      return child ?? const SizedBox.shrink();
    }
    final color = AppThemeTokens.of(context).background;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, .72, 1],
          colors: [
            color.withValues(alpha: .72),
            color.withValues(alpha: .60),
            color.withValues(alpha: 0),
          ],
        ),
      ),
      child: child ?? const SizedBox.expand(),
    );
  }
}
