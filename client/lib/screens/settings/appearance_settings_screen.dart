import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/theme_provider.dart';
import '../../theme/app_text_scaler.dart';
import '../../utils/responsive_util.dart';
import '../../widgets/settings/campus_segmented_control.dart';
import '../../widgets/settings/settings_page_scaffold.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_slider_tile.dart';
import '../../widgets/settings/settings_switch.dart';
import '../../widgets/settings/settings_tile.dart';
import 'widgets/background_picker_sheet.dart';
import 'bottom_navigation_settings_screen.dart';
import 'frosted_glass_settings_screen.dart';
import '../../features/theme_pack/theme_layout_decoration_screen.dart';
import '../../features/theme_pack/theme_section.dart';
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

  Future<void> _handleBackgroundModeChange(
    BuildContext context,
    ThemeProvider themeProvider,
    AppBackgroundMode mode,
  ) async {
    if (mode == AppBackgroundMode.clean) {
      await themeProvider.setCleanBackgroundMode();
      return;
    }

    if (themeProvider.hasAnyBackground) {
      await themeProvider.trySetCustomBackgroundMode();
      return;
    }

    final isLandscapeScreen =
        MediaQuery.of(context).orientation == Orientation.landscape;

    if (context.mounted) {
      await BackgroundPickerSheet.show(
        context,
        isLandscape: isLandscapeScreen,
      );
    }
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
        themeSection,

        // 主题模式段落
        SettingsSection(
          title: '界面主题模式',
          showCard: false,
          children: [
            CampusSegmentedControl<AppBackgroundMode>(
              items: const [
                CampusSegmentItem(
                  value: AppBackgroundMode.clean,
                  label: '简洁模式',
                ),
                CampusSegmentItem(
                  value: AppBackgroundMode.custom,
                  label: '自定义背景',
                ),
              ],
              selectedValue: themeProvider.backgroundMode,
              onSelectionChanged: (mode) =>
                  _handleBackgroundModeChange(context, themeProvider, mode),
            ),
          ],
        ),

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
                  : '仅在“自定义背景”模式下生效，请先选择背景图片',
              value: themeProvider.backgroundBlur,
              min: 0,
              max: 30,
              valueLabel: '${themeProvider.backgroundBlur.toInt()}px',
              enabled: customBackgroundActive,
              onChanged: (val) => themeProvider.setBackgroundBlur(val),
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
