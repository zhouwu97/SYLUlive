import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../theme/app_theme_tokens.dart';
import '../../providers/theme_provider.dart';
import '../../theme/app_text_scaler.dart';
import '../../utils/responsive_util.dart';
import '../../widgets/settings/campus_segmented_control.dart';
import '../../widgets/settings/settings_page_scaffold.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_slider_tile.dart';
import '../../widgets/settings/settings_switch.dart';
import '../../widgets/settings/settings_tile.dart';
import '../../widgets/app_cached_image.dart';
import 'widgets/background_picker_sheet.dart';
import 'bottom_navigation_settings_screen.dart';
import 'frosted_glass_settings_screen.dart';
import '../../widgets/app_card.dart';
import '../../features/theme_pack/theme_layout_decoration_screen.dart';
import '../../features/theme_pack/theme_section.dart';
import '../../features/theme_pack/theme_current_banner.dart';
import '../../features/theme_pack/installed_themes_screen.dart';
import '../../features/theme_pack/theme_store_screen.dart';
import '../../features/theme_pack/theme_workshop_screen.dart';
import 'package:shenliyuan/theme/app_icons.dart';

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
  int _playbackGeneration = 0;

  Future<void> _saveSchedule(ThemeDaySchedule value) async {
    if (value.light == value.dark) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请选择两个不同的切换时间')));
      return;
    }
    final saved = await context.read<ThemeProvider>().setDaySchedule(value);
    if (!mounted || saved) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: const Text('定时切换未保存'),
      action: SnackBarAction(
          label: '重试',
          onPressed: () {
            if (mounted) _saveSchedule(value);
          }),
    ));
  }

  Widget _scheduleRow(ThemeDaySchedule schedule, {required bool light}) {
    final minutes = light ? schedule.light : schedule.dark;
    final initial = TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);
    return SettingsTile(
      title: light ? '切换浅色' : '切换深色',
      value: initial.format(context),
      onTap: () async {
        final picked =
            await showTimePicker(context: context, initialTime: initial);
        if (picked == null || !mounted) return;
        final next = picked.hour * 60 + picked.minute;
        await _saveSchedule(ThemeDaySchedule(
          enabled: true,
          light: light ? next : schedule.light,
          dark: light ? schedule.dark : next,
        ));
      },
    );
  }

  Future<void> _setPlayback(ThemePlayback value) async {
    final request = ++_playbackGeneration;
    final ok = await context.read<ThemeProvider>().setPlayback(value);
    if (!mounted || request != _playbackGeneration || ok) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: const Text('动态效果未保存'),
      action: SnackBarAction(
          label: '重试',
          onPressed: () {
            if (mounted && request == _playbackGeneration) _setPlayback(value);
          }),
    ));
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

  Widget _buildPhotoPreview(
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
    final bgPath = themeProvider.getCustomBackgroundImageFor(context);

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
    if (bgPath != null && bgPath.isNotEmpty) {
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
                                AppIcons.meFill,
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
      title: '界面',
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
        // 手动照片需要按设备方向预览裁切，纯色和主题模式共用仓库的首页样例。
        if (themeProvider.appearanceMode == AppAppearanceMode.custom &&
            themeProvider.shouldShowCustomBackground &&
            !themeProvider.usesThemeWallpapers &&
            !themeProvider.hasImmersiveHero('home'))
          _buildPhotoPreview(context, themeProvider)
        else
          const ThemeCurrentBanner(),
        SettingsSection(
          title: '深浅色',
          showCard: false,
          children: [
            if (!themeProvider.daySchedule.enabled)
              CampusSegmentedControl<ThemeMode>(
                key: const ValueKey('appearance-theme-mode'),
                items: const [
                  CampusSegmentItem(value: ThemeMode.system, label: '跟随系统'),
                  CampusSegmentItem(value: ThemeMode.light, label: '浅色'),
                  CampusSegmentItem(value: ThemeMode.dark, label: '深色'),
                ],
                selectedValue: themeProvider.themeMode,
                onSelectionChanged: (mode) =>
                    _handleThemeModeChange(context, themeProvider, mode),
              ),
            SettingsTile(
              title: '定时切换深浅色',
              subtitle: '使用本机时间，关闭后恢复原来的选择',
              trailing: SettingsSwitch(
                value: themeProvider.daySchedule.enabled,
                onChanged: (enabled) => _saveSchedule(ThemeDaySchedule(
                    enabled: enabled,
                    light: themeProvider.daySchedule.light,
                    dark: themeProvider.daySchedule.dark)),
              ),
            ),
            if (themeProvider.daySchedule.enabled) ...[
              _scheduleRow(themeProvider.daySchedule, light: true),
              _scheduleRow(themeProvider.daySchedule, light: false),
            ],
          ],
        ),

        if (!widget.showThemeFirst) themeSection,
        SettingsSection(
          title: '动态效果',
          showCard: false,
          children: [
            CampusSegmentedControl<ThemePlayback>(
              key: const ValueKey('theme-playback'),
              items: [
                for (final level in ThemePlayback.values)
                  CampusSegmentItem(value: level, label: level.label),
              ],
              selectedValue: themeProvider.playback,
              onSelectionChanged: _setPlayback,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              child: Text(
                  MediaQuery.disableAnimationsOf(context)
                      ? '系统已开启减少动态效果，当前仅显示静态装饰'
                      : themeProvider.playback.description,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: AppThemeTokens.of(context).textSecondary)),
            ),
          ],
        ),
        SettingsSection(
          title: '文字',
          children: [
            SettingsSliderTile(
              title: '字体大小',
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

        SettingsSection(
          title: '背景与卡片',
          children: [
            SettingsTile(
              title: '背景图片',
              value: themeProvider.hasAnyBackground ? '已设置' : '未设置',
              onTap: () {
                BackgroundPickerSheet.show(
                  context,
                  isLandscape: isLandscapeScreen,
                );
              },
            ),
            SettingsSliderTile(
              title: '背景模糊',
              subtitle: customBackgroundActive ? null : '选择背景图片后可调节',
              value: themeProvider.backgroundBlur,
              min: 0,
              max: 30,
              valueLabel: '${themeProvider.backgroundBlur.toInt()}px',
              semanticFormatterCallback: (value) => '${value.toInt()}px',
              applyOnRelease: true,
              enabled: customBackgroundActive,
              onChanged: _saveBlur,
            ),
            SettingsTile(
              title: '卡片外观',
              subtitle:
                  themeProvider.frostedGlass
                      ? '毛玻璃 · ${themeProvider.frostedGlassPresetLabel}'
                      : '不透明度 ${(themeProvider.componentOpacityLevel * 100).round()}% · 毛玻璃关闭',
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => const FrostedGlassSettingsScreen(),
              )),
            ),
          ],
        ),

        SettingsSection(
          title: '布局与手势',
          children: [
            SettingsTile(
              title: navigationTitle,
              value: _bottomNavSummary(themeProvider,
                  sideNavigation: sideNavigation),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const BottomNavigationSettingsScreen(),
                ),
              ),
            ),
            SettingsTile(
              title: '页头、贴纸与卡片样式',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ThemeLayoutDecorationScreen(),
                ),
              ),
            ),
            if (Platform.isAndroid ||
                Theme.of(context).platform == TargetPlatform.android)
              SettingsTile(
                title: '预测性返回手势',
                subtitle: '侧滑时露出完整的上一页，需安卓 14',
                trailing: SettingsSwitch(
                  value: themeProvider.predictiveBack,
                  onChanged: themeProvider.setPredictiveBack,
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
