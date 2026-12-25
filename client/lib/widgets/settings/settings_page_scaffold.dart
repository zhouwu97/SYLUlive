import 'package:flutter/material.dart';
import '../../theme/app_theme_tokens.dart';
import 'package:provider/provider.dart';
import '../../providers/theme_provider.dart';
import '../campus/campus_theme.dart';
import '../app_page_background.dart';
import '../global_background_wrapper.dart';
import '../liquid_glass/liquid_glass_scene.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import '../fading_app_bar.dart';

/// 统一的设置中心页面脚手架 (左右留白 16)
class SettingsPageScaffold extends StatelessWidget {
  final String title;

  /// 顶栏居中的切换控件，传入后代替文字标题。
  final Widget? titleWidget;
  final List<Widget> children;
  final List<Widget>? actions;
  final Future<void> Function()? onRefresh;

  /// 按需承托亮壁纸上的标题；默认仍使用原有顶栏背景。
  final Widget? appBarBackground;

  const SettingsPageScaffold({
    super.key,
    required this.title,
    this.titleWidget,
    required this.children,
    this.actions,
    this.onRefresh,
    this.appBarBackground,
  });

  @override
  Widget build(BuildContext context) {
    final baseTheme = Theme.of(context);
    final appearance = context.watch<ThemeProvider?>();
    final wallpaper = AppPageBackground.showsWallpaper(context);
    final pageBg =
        wallpaper ? Colors.transparent : CampusTheme.pageBackground(context);

    Widget content = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: ListView(
          addRepaintBoundaries: false,
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          padding: const EdgeInsets.only(
            left: 16,
            right: 16,
            top: 8,
            bottom: 24,
          ),
          children: children,
        ),
      ),
    );

    if (onRefresh != null) {
      content = AppRefreshIndicator(
        onRefresh: onRefresh!,
        color: AppThemeTokens.of(context).primary,
        child: content,
      );
    }

    final page = Scaffold(
      backgroundColor: pageBg,
      appBar: FadingAppBar(child: AppBar(
        flexibleSpace: appBarBackground ?? const PhotoHeaderBackdrop(),
        centerTitle: titleWidget == null ? null : true,
        title: titleWidget ?? Text(
          title,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: AppThemeTokens.of(context).textPrimary,
          ),
        ),
        backgroundColor: pageBg,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        iconTheme: IconThemeData(
          color: AppThemeTokens.of(context).textPrimary,
        ),
        actions: actions,
      )),
      body: SafeArea(
        top: false,
        child: content,
      ),
    );
    return Theme(
      data: CampusTheme.withBrandAccent(baseTheme),
      child: LiquidGlassScene(
        background: Stack(fit: StackFit.expand, children: [
          if (appearance != null) const CustomBackgroundLayer(),
          if (!wallpaper) ColoredBox(color: pageBg),
        ]),
        overlay: BackdropGroup(child: page),
      ),
    );
  }
}
