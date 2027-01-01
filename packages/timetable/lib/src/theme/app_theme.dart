import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_colors.dart';
import 'app_palette.dart';
import 'app_radius.dart';
import 'app_icons.dart';

class AppTheme {
  // 主题色 — 全局统一为品牌蓝
  static const Color primaryColor = AppColors.brandPrimary;
  static const Color secondaryColor = AppColors.info;
  static const Color accentColor = AppColors.warning;

  // 圆角 — 国产 UI 紧凑风格
  static const double borderRadius = AppRadius.md;
  static const double borderRadiusSmall = AppRadius.sm;
  static const double borderRadiusLarge = AppRadius.lg;

  // 阴影
  static const double shadowBlur = 10.0;
  static const double shadowOffset = 2.0;

  // 间距 — 紧凑
  static const double spacing = 12.0;
  static const double spacingSmall = 6.0;
  static const double spacingLarge = 20.0;

  static const List<String> defaultFontFallback = [
    'NotoSansCJKsc',
    'Noto Color Emoji',
    'Segoe UI Emoji',
    'Apple Color Emoji',
  ];

  static ThemeData build({
    required Brightness brightness,
    AppPalette? palette,
    AppShape shape = const AppShape(),
    Map? rawCardStyle,
    AppCardStyle? cardStyle,
    Color seedColor = AppColors.brandPrimary,
    DynamicSchemeVariant variant = DynamicSchemeVariant.tonalSpot,
    String? fontFamily,
    bool useSystemFont = false,
  }) {
    final effectiveCardStyle = cardStyle ?? AppCardStyle.fromJson(rawCardStyle);
    final effectiveFont = (fontFamily != null && fontFamily.isNotEmpty)
        ? fontFamily
        : useSystemFont
            ? null
            : 'NotoSansCJKsc';
    final fallback = useSystemFont ? null : defaultFontFallback;
    // 顶栏、按钮等单独指定的样式要和正文用同一套系统字体。
    final styleFont = effectiveFont ??
        Typography.material2021(platform: defaultTargetPlatform)
            .black
            .bodyMedium!
            .fontFamily;
    final colors = palette ?? AppPalette.defaults(brightness);
    final systemIconBrightness =
        brightness == Brightness.dark ? Brightness.light : Brightness.dark;
    var scheme = ColorScheme.fromSeed(
      seedColor: palette == null ? AppColors.brandPrimary : seedColor,
      brightness: brightness,
      dynamicSchemeVariant:
          palette == null ? DynamicSchemeVariant.tonalSpot : variant,
    );
    scheme = scheme.copyWith(
      primary: colors.primary,
      onPrimary: colors.onPrimary,
      primaryContainer: colors.primaryContainer,
      onPrimaryContainer: colors.onPrimaryContainer,
      secondaryContainer: palette == null ? colors.primaryContainer : null,
      onSecondaryContainer: palette == null ? colors.onPrimaryContainer : null,
      surface: colors.background,
      onSurface: colors.textPrimary,
      onSurfaceVariant: colors.textSecondary,
      surfaceContainerLowest: colors.card,
      surfaceContainerLow: colors.surface,
      surfaceContainerHigh: colors.surfaceElevated,
      surfaceContainerHighest: colors.surfaceMuted,
      outline: colors.outline,
      outlineVariant: colors.divider,
    );

    final barrier = Colors.black
        .withValues(alpha: brightness == Brightness.dark ? .56 : .34);
    // 默认外观的按钮是胶囊形；主题包沿用自己的圆角。
    final OutlinedBorder buttonShape = palette == null
        ? const StadiumBorder()
        : RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(shape.md),
          );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      extensions: [colors, shape, effectiveCardStyle],
      // 默认图标保留原有黑白前景，应用主题后跟随正文配色。
      iconTheme:
          palette == null ? null : IconThemeData(color: colors.textPrimary),
      // 默认亮色沿用 Material 主色，应用主题后才与语义主色对齐。
      primaryColor: palette == null && brightness == Brightness.light
          ? scheme.primary
          : colors.primary,
      scaffoldBackgroundColor: colors.background,
      canvasColor: colors.background,
      fontFamily: effectiveFont,
      fontFamilyFallback: fallback,
      typography: _typography(scheme),
      // 按下只变暗一层，不扩散水波纹。
      splashFactory: NoSplash.splashFactory,
      splashColor: Colors.transparent,
      highlightColor: colors.textPrimary.withValues(alpha: .06),
      // 全局紧凑密度
      visualDensity: VisualDensity.compact,
      dividerTheme: DividerThemeData(
        color: colors.divider,
        thickness: 0.5,
      ),
      actionIconTheme: ActionIconThemeData(
        // 顶栏返回键是浮起的圆形按钮，右移几格与页面内容对齐。
        backButtonIconBuilder: (context) {
          // 看图、相机等页面的顶栏是黑底白箭头，圆底也要跟着变深。
          final onPhoto = brightness == Brightness.light &&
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
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: onPhoto ? const Color(0x59000000) : colors.card,
                    shape: BoxShape.circle,
                    boxShadow: [
                      if (!onPhoto)
                        BoxShadow(
                          color: Colors.black.withValues(
                              alpha: brightness == Brightness.dark ? .3 : .07),
                          blurRadius: 14,
                          offset: const Offset(0, 3),
                        ),
                    ],
                  ),
                  child: const Icon(AppIcons.back, size: 19),
                ),
              ),
            ),
          );
        },
      ),
      appBarTheme: AppBarTheme(
        // 页面底部没有单独的系统栏样式时，Flutter 也会从 AppBar 读取导航栏颜色。
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarBrightness: brightness,
          statusBarIconBrightness: systemIconBrightness,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarDividerColor: Colors.transparent,
          systemNavigationBarContrastEnforced: false,
          systemNavigationBarIconBrightness: systemIconBrightness,
        ),
        centerTitle: true,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: colors.appBarBackground,
        surfaceTintColor: Colors.transparent,
        toolbarHeight: 56,
        titleTextStyle: TextStyle(
          fontFamily: styleFont,
          fontFamilyFallback: fallback,
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: colors.appBarForeground,
        ),
      ),
      // 卡片 — 紧凑圆角
      cardTheme: CardThemeData(
        elevation: 0,
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(shape.md),
        ),
      ),
      // 按钮 — 紧凑
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          shape: buttonShape,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          textStyle: TextStyle(
            fontFamily: styleFont,
            fontFamilyFallback: fallback,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          // 默认浅色不写死颜色，FilledButton.tonal 才会是浅蓝底；
          // 默认深色的 tonal 按钮用 AppThemeTokens.tonalButton。
          backgroundColor: palette == null ? colors.fill : scheme.primary,
          foregroundColor: palette == null ? colors.onFill : scheme.onPrimary,
          shape: buttonShape,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          textStyle: TextStyle(
            fontFamily: styleFont,
            fontFamilyFallback: fallback,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: scheme.primary,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: buttonShape,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        ),
      ),
      // 输入框 — 紧凑
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
        // 默认外观用浅灰填充，不描边；主题包保留描边。
        filled: palette == null,
        fillColor: colors.inputFill,
        border: palette == null
            ? UnderlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              )
            : OutlineInputBorder(borderRadius: BorderRadius.circular(shape.md)),
      ),
      // 主题包沿用各自的菜单底色
      popupMenuTheme: palette == null
          ? PopupMenuThemeData(
              color: colors.card,
              surfaceTintColor: Colors.transparent,
              elevation: 14,
              shadowColor: Colors.black.withValues(alpha: .32),
              labelTextStyle: WidgetStateProperty.resolveWith((states) =>
                  TextStyle(
                    fontFamily: styleFont,
                    fontFamilyFallback: fallback,
                    fontSize: 15.5,
                    color: states.contains(WidgetState.disabled)
                        ? colors.textDisabled
                        : colors.textPrimary,
                  )),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(shape.lg),
              ),
            )
          : null,
      // 选项芯片：胶囊形，不描边
      chipTheme: ChipThemeData(
        backgroundColor: colors.surfaceMuted,
        selectedColor: colors.primaryContainer,
        side: BorderSide.none,
        shape: const StadiumBorder(),
        showCheckmark: false,
      ),
      // 分段选择：灰底槽里浮起当前项
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          side: const WidgetStatePropertyAll(BorderSide.none),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(shape.md),
            ),
          ),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? colors.primaryContainer
                : colors.surfaceMuted,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? colors.textDisabled
                : states.contains(WidgetState.selected)
                    ? colors.onPrimaryContainer
                    : colors.textPrimary,
          ),
        ),
      ),
      // 对话框 — 紧凑圆角
      dialogTheme: DialogThemeData(
        barrierColor: barrier,
        titleTextStyle: TextStyle(
          fontFamily: styleFont,
          fontFamilyFallback: fallback,
          fontSize: 18,
          height: 1.35,
          fontWeight: FontWeight.w600,
          color: colors.textPrimary,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
              palette == null ? AppRadius.sheet : shape.lg),
        ),
      ),
      // 底部弹窗
      bottomSheetTheme: BottomSheetThemeData(
        modalBarrierColor: barrier,
        dragHandleSize: const Size(36, 5),
        dragHandleColor: colors.textTertiary.withValues(alpha: .3),
        shape: const RoundedRectangleBorder(
          borderRadius:
              BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: colors.surfaceElevated,
        actionTextColor: colors.primary,
        elevation: 10,
        contentTextStyle: TextStyle(
          fontFamily: styleFont,
          fontFamilyFallback: fallback,
          fontSize: 14.5,
          height: 1.4,
          fontWeight: FontWeight.w500,
          color: colors.textPrimary,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      // Tab 栏
      tabBarTheme: TabBarThemeData(
        labelColor: scheme.primary,
        unselectedLabelColor: colors.textSecondary,
        indicatorColor: scheme.primary,
        labelStyle: TextStyle(
          fontFamily: styleFont,
          fontFamilyFallback: fallback,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelStyle: TextStyle(
          fontFamily: styleFont,
          fontFamilyFallback: fallback,
          fontSize: 14,
        ),
        indicatorSize: TabBarIndicatorSize.label,
      ),
      // 进度条
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.primary.withValues(alpha: 0.15),
      ),
      // Switch
      switchTheme: palette == null
          ? SwitchThemeData(
              thumbColor: const WidgetStatePropertyAll(Colors.white),
              // 空图标让关闭时的滑块和打开时一样大。
              thumbIcon: const WidgetStatePropertyAll(Icon(null)),
              trackColor: WidgetStateProperty.resolveWith((states) =>
                  states.contains(WidgetState.selected)
                      ? const Color(0xFF34C759)
                      : scheme.brightness == Brightness.dark
                          ? const Color(0xFF3F434C)
                          : const Color(0xFFE3E3E8)),
              trackOutlineColor:
                  const WidgetStatePropertyAll(Colors.transparent),
            )
          : SwitchThemeData(
              thumbColor: WidgetStateProperty.resolveWith((states) =>
                  states.contains(WidgetState.selected)
                      ? colors.onPrimary
                      : null),
              trackColor: WidgetStateProperty.resolveWith((states) =>
                  states.contains(WidgetState.selected)
                      ? scheme.primary
                      : null),
            ),
      // 导航栏
      navigationBarTheme: NavigationBarThemeData(
        height: 60,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(shape.md),
        ),
      ),
      // FloatingActionButton
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        elevation: 2,
      ),
    );
  }

  /// Material 默认给正文加字距，中文会显得松散，统一去掉。
  static Typography _typography(ColorScheme scheme) {
    final base = Typography.material2021(
      platform: defaultTargetPlatform,
      colorScheme: scheme,
    );
    TextTheme tight(TextTheme text) => text.apply(letterSpacingFactor: 0);
    return base.copyWith(
      englishLike: tight(base.englishLike),
      dense: tight(base.dense),
      tall: tight(base.tall),
    );
  }

  static ThemeData get lightTheme =>
      build(brightness: Brightness.light, useSystemFont: true);
  static ThemeData get darkTheme =>
      build(brightness: Brightness.dark, useSystemFont: true);
}
