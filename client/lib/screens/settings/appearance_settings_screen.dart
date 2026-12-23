import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/theme_provider.dart';
import '../../theme/app_text_scaler.dart';
import '../../utils/responsive_util.dart';
import '../../widgets/settings/campus_segmented_control.dart';
import '../../widgets/app_card.dart';
import '../../widgets/settings/settings_page_scaffold.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_slider_tile.dart';
import '../../widgets/settings/settings_switch.dart';
import '../../widgets/settings/settings_tile.dart';
import '../../widgets/app_cached_image.dart';
import '../../theme/app_theme_tokens.dart';
import 'widgets/background_picker_sheet.dart';
import 'bottom_navigation_settings_screen.dart';
import 'frosted_glass_settings_screen.dart';
import '../../features/theme_pack/theme_layout_decoration_screen.dart';
import '../../features/theme_pack/theme_section.dart';
import '../../features/theme_pack/installed_themes_screen.dart';
import '../../features/theme_pack/theme_store_screen.dart';
import '../../features/theme_pack/themed_wallpaper_layer.dart';
import '../../features/theme_pack/theme_workshop_screen.dart';

/// 界面设置二级页
class AppearanceSettingsScreen extends StatefulWidget {
  const AppearanceSettingsScreen({super.key, this.showThemeFirst = false});

  final bool showThemeFirst;

  @override
  State<AppearanceSettingsScreen> createState() =>
      _AppearanceSettingsScreenState();
}

class _AppearanceSettingsScreenState extends State<AppearanceSettingsScreen> {
  int _themeSaveGeneration = 0;
  int _blurGeneration = 0;

  Future<void> _installFullFont() async {
    if (!mounted) return;
    try {
      await context.read<ThemeProvider>().installFullFont();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text('字库下载失败，仍可使用常用字库'),
        action: SnackBarAction(label: '重试', onPressed: _installFullFont),
      ));
    }
  }

  Future<void> _saveBlur(double value) async {
    final theme = context.read<ThemeProvider>();
    final generation = ++_blurGeneration;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    final saved = await theme.setBackgroundBlur(value);
    if (!mounted || generation != _blurGeneration || saved) return;
    messenger.showSnackBar(SnackBar(
      content: const Text('背景模糊未保存'),
      action: SnackBarAction(
        label: '重试',
        onPressed: () {
          if (mounted && generation == _blurGeneration) {
            _saveBlur(theme.backgroundBlur);
          }
        },
      ),
    ));
  }

  Future<void> _handleThemeModeChange(
    BuildContext context,
    ThemeProvider themeProvider,
    ThemeMode mode,
  ) async {
    final generation = ++_themeSaveGeneration;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    final saved = await themeProvider.setThemeMode(mode);
    if (!context.mounted || generation != _themeSaveGeneration || saved) return;

    messenger.showSnackBar(SnackBar(
      content: const Text('配色已切换，但未能保存，请重试'),
      action: SnackBarAction(
        label: '重试',
        onPressed: () => _handleThemeModeChange(
          context,
          themeProvider,
          themeProvider.themeMode,
        ),
      ),
    ));
  }

  bool _switchingMode = false;

  Future<void> _selectMode(AppAppearanceMode mode) async {
    if (_switchingMode) return;
    final theme = context.read<ThemeProvider>();
    final messenger = ScaffoldMessenger.of(context);
    if (theme.isInTrial) {
      messenger.showSnackBar(const SnackBar(content: Text('请先结束或应用正在试用的主题')));
      return;
    }
    setState(() => _switchingMode = true);
    try {
      if (await theme.switchAppearanceMode(mode) || !mounted) return;
      final installed = await theme.installedThemes();
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => installed.isEmpty
            ? const ThemeStoreScreen()
            : const InstalledThemesScreen(),
      ));
    } catch (_) {
      if (mounted) {
        messenger.showSnackBar(const SnackBar(content: Text('外观切换失败，请重试')));
      }
    } finally {
      if (mounted) setState(() => _switchingMode = false);
    }
  }

  /// 智能自适应微缩预览模型 (引用全局 CampusTheme 标准规范 Token)
  Widget _buildLivePreviewCard(
      BuildContext context, ThemeProvider themeProvider) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryColor = AppThemeTokens.of(context).primary;

    // 统一引用全局主题规范 Token
    final pageBgColor = AppThemeTokens.of(context).background;
    final outerContainerBg = isDark
        ? AppThemeTokens.of(context).card.withValues(alpha: 0.5)
        : AppThemeTokens.of(context).cardBorder.withValues(alpha: 0.4);

    final isLandscapeScreen =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final bgPath = themeProvider.shouldShowCustomBackground
        ? themeProvider.getCustomBackgroundImageFor(context)
        : null;

    final isLandscapeBg = isLandscapeScreen ||
        (bgPath != null &&
            themeProvider.landscapeBackgroundImage != null &&
            bgPath == themeProvider.landscapeBackgroundImage);

    final frameWidth = isLandscapeBg ? 230.0 : 122.0;
    final frameHeight = isLandscapeBg ? 130.0 : 216.0;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final previewWidth = (frameWidth * dpr).ceil();
    final previewHeight = (frameHeight * dpr).ceil();
    Widget backgroundWidget;
    if (themeProvider.usesThemeWallpapers &&
        themeProvider.themeWallpaper != null) {
      backgroundWidget = ThemedWallpaperLayer(
        settings: themeProvider.themeWallpaper,
      );
    } else if (bgPath != null &&
        bgPath.isNotEmpty &&
        !themeProvider.isCleanBackgroundMode) {
      final isAsset = ThemeProvider.isBundledAssetBackground(bgPath);
      final isLocalFile = ThemeProvider.isLocalFileBackground(bgPath);
      if (isAsset || isLocalFile) {
        final imageProvider = isAsset
            ? AssetImage(ThemeProvider.resolveBundledAssetPath(bgPath))
                as ImageProvider
            : FileImage(File(bgPath)) as ImageProvider;
        backgroundWidget = Image(
          image: ResizeImage(
            imageProvider,
            width: previewWidth,
            height: previewHeight,
            policy: ResizeImagePolicy.fit,
          ),
          fit: BoxFit.cover,
          alignment: Alignment.center,
          errorBuilder: (_, __, ___) => Container(color: pageBgColor),
        );
      } else {
        backgroundWidget = AppCachedImage.public(
          imageUrl: bgPath,
          fit: BoxFit.cover,
          alignment: Alignment.center,
          memCacheWidth: previewWidth,
          memCacheHeight: previewHeight,
          errorWidget: (_, __, ___) => Container(color: pageBgColor),
        );
      }

      // 微缩预览按实际显示比例缩小模糊值，避免小预览糊成一整块。
      final customBackgroundActive =
          themeProvider.isCustomBackgroundMode && bgPath.isNotEmpty;

      if (customBackgroundActive && themeProvider.backgroundBlur > 0.01) {
        final previewBlur =
            (themeProvider.backgroundBlur * 0.3).clamp(0.0, 9.0);

        backgroundWidget = ClipRect(
          child: ImageFiltered(
            imageFilter: ImageFilter.blur(
              sigmaX: previewBlur,
              sigmaY: previewBlur,
            ),
            child: Transform.scale(
              scale: 1.0 + previewBlur / 100.0,
              child: backgroundWidget,
            ),
          ),
        );
      }
      // 缩略预览与真实页面保持相同明暗遮罩，深色下不再显示过亮壁纸。
      backgroundWidget = Stack(fit: StackFit.expand, children: [
        ColoredBox(color: pageBgColor, child: backgroundWidget),
        ColoredBox(
          color: isDark
              ? Colors.black
                  .withValues(alpha: 0.35) // theme: fixed 设备模型装饰色、图片明暗遮罩和光照阴影
              : Colors.white
                  .withValues(alpha: 0.25), // theme: fixed 设备模型装饰色、图片明暗遮罩和光照阴影
        ),
      ]);
    } else {
      backgroundWidget = Container(color: pageBgColor);
    }

    final cardOpacity = themeProvider.effectiveComponentOpacity;

    return AppCardSurface(
      height: 240,
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: outerContainerBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: AppThemeTokens.of(context).cardBorder,
        ),
      ),
      child: Center(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
          width: frameWidth,
          height: frameHeight,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isDark
                  ? Colors.white30
                  : Colors.white, // theme: fixed 设备模型装饰色、图片明暗遮罩和光照阴影
              width: 3,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                    alpha: 0.12), // theme: fixed 设备模型装饰色、图片明暗遮罩和光照阴影
                blurRadius: 14,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(15),
            child: Stack(
              fit: StackFit.expand,
              children: [
                backgroundWidget,
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: (AppThemeTokens.of(context).card)
                              .withValues(alpha: cardOpacity),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: AppThemeTokens.of(context).cardBorder,
                            width: 0.8,
                          ),
                        ),
                        child: Text(
                          '实时预览',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                            color: primaryColor,
                          ),
                        ),
                      ),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: (AppThemeTokens.of(context).card)
                              .withValues(alpha: cardOpacity),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AppThemeTokens.of(context).cardBorder,
                            width: 0.8,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(
                                  alpha:
                                      0.03), // theme: fixed 设备模型装饰色、图片明暗遮罩和光照阴影
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 14,
                              height: 14,
                              decoration: BoxDecoration(
                                color: primaryColor.withValues(alpha: 0.2),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.person_rounded,
                                size: 10,
                                color: primaryColor,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    height: 5,
                                    width: 45,
                                    decoration: BoxDecoration(
                                      color: AppThemeTokens.of(context)
                                          .textPrimary,
                                      borderRadius: BorderRadius.circular(2.5),
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Container(
                                    height: 3.5,
                                    width: 65,
                                    decoration: BoxDecoration(
                                      color: AppThemeTokens.of(context)
                                          .textSecondary,
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final themeProvider = context.watch<ThemeProvider>();
    final sideNavigation = ResponsiveUtil.useSideNavigation(context);
    final navigationTitle = sideNavigation ? '侧边导航栏' : '底部导航栏';
    final isLandscapeScreen =
        MediaQuery.of(context).orientation == Orientation.landscape;

    final customBackgroundActive =
        themeProvider.isCustomBackgroundMode && themeProvider.hasAnyBackground;

    final themeSection = ThemeSection(
      onEditTheme: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const ThemeWorkshopScreen(),
        ),
      ),
    );
    return SettingsPageScaffold(
      title: '界面设置',
      centerTitle: true,
      children: [
        // 模式选择置于可变高度的主题摘要之前，切换后按钮保持原位。
        SettingsSection(
          title: '外观模式',
          showCard: false,
          children: [
            CampusSegmentedControl<AppAppearanceMode>(
              items: [
                for (final mode in AppAppearanceMode.values)
                  CampusSegmentItem(value: mode, label: mode.label),
              ],
              selectedValue: themeProvider.appearanceMode,
              onSelectionChanged: _selectMode,
            ),
            if (_switchingMode) const LinearProgressIndicator(),
          ],
        ),

        if (widget.showThemeFirst) themeSection,
        _buildLivePreviewCard(context, themeProvider),
        SettingsSection(
          title: '配色模式',
          showCard: false,
          children: [
            CampusSegmentedControl<ThemeMode>(
              key: const ValueKey('appearance-theme-mode'),
              items: const [
                CampusSegmentItem(value: ThemeMode.system, label: '跟随系统'),
                CampusSegmentItem(value: ThemeMode.light, label: '浅色模式'),
                CampusSegmentItem(value: ThemeMode.dark, label: '深色模式'),
              ],
              selectedValue: themeProvider.themeMode,
              onSelectionChanged: (mode) =>
                  _handleThemeModeChange(context, themeProvider, mode),
            ),
          ],
        ),

        if (!widget.showThemeFirst) themeSection,
        SettingsSection(
          title: '文字显示',
          children: [
            SettingsSliderTile(
              icon: Icons.format_size_rounded,
              title: '字体大小',
              subtitle: '调整应用内文字大小，系统字体设置继续叠加，最大显示为 150%',
              value: AppFontSizePreset.values
                  .indexOf(themeProvider.fontSizePreset)
                  .toDouble(),
              min: 0,
              max: 5,
              divisions: 5,
              valueLabel: _fontSizeLabel(themeProvider.fontSizePreset),
              semanticFormatterCallback: (value) => _fontSizeLabel(
                AppFontSizePreset.values[value.round().clamp(0, 5)],
              ),
              onChanged: (value) => themeProvider.setFontSizePreset(
                AppFontSizePreset.values[value.round().clamp(0, 5)],
              ),
            ),
            SettingsTile(
              icon: Icons.font_download_outlined,
              title: '完整中文字库',
              subtitle: themeProvider.fullFontInstalled
                  ? '已下载，可离线使用。主题自带字体优先'
                  : themeProvider.downloadingFont
                      ? '正在下载，完成后自动生效'
                      : '已内置常用字。点此下载完整字库（16.4 MB）',
              onTap:
                  themeProvider.fullFontInstalled || themeProvider.downloadingFont
                      ? null
                      : _installFullFont,
              trailing: themeProvider.downloadingFont
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(themeProvider.fullFontInstalled
                      ? Icons.check_rounded
                      : Icons.download_rounded),
            ),
          ],
        ),

        // 交互与视觉效果
        SettingsSection(
          title: '交互与视觉效果',
          children: [
            if (Platform.isAndroid ||
                Theme.of(context).platform == TargetPlatform.android)
              SettingsTile(
                icon: Icons.swipe_right_alt_rounded,
                title: '预测性返回手势',
                subtitle: 'Android 14+ 返回时预览上一页，默认关闭',
                trailing: SettingsSwitch(
                  value: themeProvider.predictiveBack,
                  onChanged: themeProvider.setPredictiveBack,
                ),
              ),
          ],
        ),

        // 自定义背景设置
        SettingsSection(
          title: '自定义背景偏好',
          children: [
            SettingsTile(
              icon: Icons.image_outlined,
              title: '选择背景图片',
              subtitle: themeProvider.hasAnyBackground
                  ? '已配置自定义壁纸，点击重选或调整'
                  : '尚未选择背景图，点击打开壁纸库',
              onTap: () {
                BackgroundPickerSheet.show(
                  context,
                  isLandscape: isLandscapeScreen,
                );
              },
            ),
            SettingsSliderTile(
              icon: Icons.blur_on_rounded,
              title: '背景高斯模糊',
              subtitle: customBackgroundActive
                  ? '仅模糊自定义背景图片，不影响文字、卡片和按钮'
                  : '选择背景图片后可调节模糊程度',
              value: themeProvider.backgroundBlur,
              min: 0,
              max: 30,
              valueLabel: '${themeProvider.backgroundBlur.toInt()}px',
              semanticFormatterCallback: (value) => '${value.toInt()}px',
              applyOnRelease: true,
              enabled: customBackgroundActive,
              onChanged: _saveBlur,
            ),
          ],
        ),

        SettingsSection(
          title: '卡片',
          children: [
            SettingsTile(
              icon: Icons.tune_rounded,
              title: '卡片外观',
              subtitle: '不透明度 ${(themeProvider.componentOpacityLevel * 100).round()}% · '
                  '${themeProvider.frostedGlass ? themeProvider.frostedGlassPresetLabel : '毛玻璃关闭'}',
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => const FrostedGlassSettingsScreen(),
              )),
            ),
          ],
        ),

        // 底栏采用独立二级页：样式、动效和设备性能策略在同一处完成配置。
        SettingsSection(
          title: navigationTitle,
          children: [
            SettingsTile(
              icon: Icons.navigation_outlined,
              title: navigationTitle,
              subtitle: _bottomNavSummary(themeProvider,
                  sideNavigation: sideNavigation),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const BottomNavigationSettingsScreen(),
                ),
              ),
            ),
          ],
        ),

        SettingsSection(
          title: '布局与页头装饰',
          children: [
            SettingsTile(
              icon: Icons.dashboard_customize_outlined,
              title: '页头模板、贴纸与卡片样式',
              subtitle: '调整首页、校园、我的页头模板、背景贴纸及内容卡片描边与阴影',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ThemeLayoutDecorationScreen(),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  String _bottomNavSummary(ThemeProvider theme,
      {required bool sideNavigation}) {
    if (theme.bottomNavStyle == BottomNavStyle.normal) {
      return sideNavigation ? '标准侧栏' : BottomNavStyle.normal.label;
    }
    if (theme.bottomNavStyle == BottomNavStyle.floating ||
        theme.bottomNavPerformanceMode == BottomNavPerformanceMode.off) {
      return sideNavigation ? '悬浮侧栏' : BottomNavStyle.floating.label;
    }
    final style = sideNavigation ? '液态玻璃侧栏' : BottomNavStyle.liquidGlass.label;
    final preset = theme.bottomNavPerformanceMode;
    return preset == BottomNavPerformanceMode.off
        ? style
        : '$style · ${preset.label}';
  }

  String _fontSizeLabel(AppFontSizePreset preset) {
    return '${preset.label} ${(preset.scaleFactor * 100).round()}%';
  }
}
