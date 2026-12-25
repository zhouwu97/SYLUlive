import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'src/presentation/course_palette.dart';
import 'src/theme/app_colors.dart';
import 'src/theme/app_palette.dart';

export 'src/presentation/course_palette.dart';

typedef TimetableSurfaceBuilder = Widget Function(
  BuildContext context,
  TimetableSurface surface,
);

/// 宿主自己的底部面板入口，用来统一材质；不提供时用系统默认面板。
typedef TimetableSheetPresenter = Future<T?> Function<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool isScrollControlled,
  bool isDismissible,
  bool enableDrag,
  bool useRootNavigator,
  bool showDragHandle,
});

/// 课表里的底部面板都从这里弹出。
Future<T?> showTimetableSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool isDismissible = true,
  bool enableDrag = true,
  bool useRootNavigator = false,
  bool showDragHandle = false,
}) {
  final present = context
      .getInheritedWidgetOfExactType<TimetableTheme>()
      ?.sheetPresenter;
  if (present != null) {
    return present<T>(
      context,
      builder: builder,
      isScrollControlled: isScrollControlled,
      isDismissible: isDismissible,
      enableDrag: enableDrag,
      useRootNavigator: useRootNavigator,
      showDragHandle: showDragHandle,
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    builder: builder,
    isScrollControlled: isScrollControlled,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    useRootNavigator: useRootNavigator,
    showDragHandle: showDragHandle,
    // 自带拖动条的面板用主题底色，其余面板自己画底。
    backgroundColor: showDragHandle ? null : Colors.transparent,
  );
}

/// Retains the host's palette, shape and surface material across popup routes.
class TimetableTheme extends InheritedTheme {
  const TimetableTheme({
    super.key,
    required this.colors,
    required this.shape,
    this.surfaceBuilder,
    this.sheetPresenter,
    required super.child,
  });

  final TimetableColors Function(BuildContext context) colors;
  final TimetableShape Function(BuildContext context) shape;
  final TimetableSurfaceBuilder? surfaceBuilder;
  final TimetableSheetPresenter? sheetPresenter;

  static TimetableTheme? _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TimetableTheme>();

  @override
  Widget wrap(BuildContext context, Widget child) => TimetableTheme(
        colors: colors,
        shape: shape,
        surfaceBuilder: surfaceBuilder,
        sheetPresenter: sheetPresenter,
        child: child,
      );

  @override
  bool updateShouldNotify(TimetableTheme oldWidget) =>
      colors != oldWidget.colors ||
      shape != oldWidget.shape ||
      surfaceBuilder != oldWidget.surfaceBuilder ||
      sheetPresenter != oldWidget.sheetPresenter;
}

class TimetableColors {
  const TimetableColors({
    required this.primary,
    required this.onPrimary,
    Color? primaryFill,
    Color? onPrimaryFill,
    required this.primaryContainer,
    required this.onPrimaryContainer,
    required this.background,
    required this.surface,
    required this.surfaceMuted,
    required this.card,
    required this.cardBorder,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.textDisabled,
    required this.divider,
    required this.outline,
    required this.inputBackground,
    Color Function()? resolveContentSecondary,
    required this.warningSurface,
    required this.error,
    required this.warning,
    required this.success,
    required this.courseCardText,
    required this.timetableGrid,
    required this.todayFill,
    required this.todayText,
    required this.tagBackground,
    required this.tagText,
    required this.coursePalette,
    required this.isDark,
  })  : primaryFill = primaryFill ?? primary,
        onPrimaryFill = onPrimaryFill ?? onPrimary,
        _resolveContentSecondary = resolveContentSecondary;

  final Color primary;
  final Color onPrimary;

  /// 实心按钮的底色和文字，没有单独指定时用主色。
  final Color primaryFill;
  final Color onPrimaryFill;
  final Color primaryContainer;
  final Color onPrimaryContainer;
  final Color background;
  final Color surface;
  final Color surfaceMuted;
  final Color card;
  final Color cardBorder;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color textDisabled;
  final Color divider;
  final Color outline;
  final Color inputBackground;
  final Color Function()? _resolveContentSecondary;
  Color get contentSecondary =>
      _resolveContentSecondary?.call() ?? textSecondary;
  /// 列表行尾的箭头，比最浅的文字再淡一档。
  Color get chevron => Color.lerp(textTertiary, card, .52)!;
  final Color warningSurface;
  final Color error;
  final Color warning;
  final Color success;
  final Color courseCardText;
  final Color timetableGrid;
  final Color todayFill;
  final Color todayText;
  final Color tagBackground;
  final Color tagText;
  final List<Color> coursePalette;
  final bool isDark;

  static TimetableColors fromCampusTheme(
    BuildContext context, {
    Color Function()? resolveContentSecondary,
  }) {
    final theme = Theme.of(context);
    final palette =
        theme.extension<AppPalette>() ?? AppPalette.defaults(theme.brightness);
    final isDark = theme.brightness == Brightness.dark;
    final todayFill = palette.timetableToday.a == 0
        ? palette.primaryContainer
        : Color.alphaBlend(palette.timetableToday, palette.background);
    final todayText = readableOn(palette.onPrimaryContainer, todayFill);
    return TimetableColors(
      primary: palette.primary,
      onPrimary: palette.onPrimary,
      primaryFill: palette.primaryFill,
      onPrimaryFill: palette.onPrimaryFill,
      primaryContainer: palette.primaryContainer,
      onPrimaryContainer: palette.onPrimaryContainer,
      background: palette.background,
      surface: palette.surface,
      surfaceMuted: palette.surfaceMuted,
      card: palette.card,
      cardBorder: palette.cardBorder,
      textPrimary: palette.textPrimary,
      textSecondary: palette.textSecondary,
      textTertiary: palette.textTertiary,
      textDisabled: palette.textDisabled,
      divider: palette.divider,
      outline: palette.outline,
      inputBackground: palette.inputFill,
      resolveContentSecondary: resolveContentSecondary,
      warningSurface:
          isDark ? AppColors.warningSurfaceDark : AppColors.warningSurfaceLight,
      error: AppColors.dangerText(isDark),
      warning: AppColors.warningText(isDark),
      success: AppColors.successText(isDark),
      courseCardText: palette.courseCardText,
      timetableGrid: palette.timetableGrid,
      todayFill: todayFill,
      todayText: todayText,
      tagBackground: palette.tagBackground,
      tagText: palette.tagText,
      coursePalette: palette.coursePalette,
      isDark: isDark,
    );
  }

  static Color readableOn(Color preferred, Color surface,
      {double minContrast = 4.5}) {
    if (_contrastRatio(preferred, surface) >= minContrast) return preferred;
    return _contrastRatio(Colors.white, surface) >= 4.5
        ? Colors.white
        : Colors.black;
  }

  static double _contrastRatio(Color foreground, Color background) {
    final a = foreground.computeLuminance();
    final b = background.computeLuminance();
    return (math.max(a, b) + .05) / (math.min(a, b) + .05);
  }

  static TimetableColors of(BuildContext context) {
    final inherited = TimetableTheme._of(context);
    if (inherited != null) return inherited.colors(context);
    final theme = Theme.of(context);
    if (theme.extension<AppPalette>() != null) return fromCampusTheme(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return TimetableColors(
      primary: scheme.primary,
      onPrimary: scheme.onPrimary,
      primaryContainer: scheme.primaryContainer,
      onPrimaryContainer: scheme.onPrimaryContainer,
      background: theme.scaffoldBackgroundColor,
      surface: scheme.surface,
      surfaceMuted: scheme.surfaceContainerHighest,
      card: theme.cardColor,
      cardBorder: scheme.outlineVariant,
      textPrimary: scheme.onSurface,
      textSecondary: scheme.onSurfaceVariant,
      textTertiary: scheme.onSurfaceVariant,
      textDisabled: theme.disabledColor,
      divider: theme.dividerColor,
      outline: scheme.outline,
      inputBackground: scheme.surfaceContainerHighest,
      warningSurface:
          isDark ? const Color(0xFF2E2413) : const Color(0xFFFFF3DD),
      error: scheme.error,
      warning: const Color(0xFFD97706),
      success: const Color(0xFF15803D),
      courseCardText: Colors.white,
      timetableGrid: isDark ? const Color(0x33FFFFFF) : const Color(0x0D000000),
      todayFill: scheme.primaryContainer,
      todayText: scheme.onPrimaryContainer,
      tagBackground: scheme.secondaryContainer,
      tagText: scheme.onSecondaryContainer,
      coursePalette: defaultCoursePalette,
      isDark: isDark,
    );
  }

  ThemeData withAccent(ThemeData base) => base.copyWith(
        colorScheme: base.colorScheme.copyWith(
          primary: primary,
          onPrimary: onPrimary,
          primaryContainer: primaryContainer,
          onPrimaryContainer: onPrimaryContainer,
          secondary: primary,
          onSecondary: onPrimary,
          secondaryContainer: primaryContainer,
          onSecondaryContainer: onPrimaryContainer,
        ),
      );
}

class TimetableShape {
  const TimetableShape({
    this.sm = 8,
    this.md = 12,
    this.lg = 16,
    this.sheet = 24,
  });

  final double sm;
  final double md;
  final double lg;
  final double sheet;

  static TimetableShape of(BuildContext context) =>
      TimetableTheme._of(context)?.shape(context) ?? fromCampusTheme(context);

  static TimetableShape fromCampusTheme(BuildContext context) {
    final shape = AppShape.of(context);
    return TimetableShape(
      sm: shape.sm,
      md: shape.md,
      lg: shape.lg,
      sheet: shape.sheet,
    );
  }
}

/// Paints a timetable card with the host's material when one is provided.
class TimetableSurface extends StatelessWidget {
  const TimetableSurface({
    super.key,
    this.alignment,
    this.padding,
    this.color,
    this.decoration,
    this.width,
    this.height,
    this.constraints,
    this.margin,
    this.clipBehavior = Clip.none,
    this.blur = 10,
    this.surfaceOpacity,
    this.applyCardStyle,
    this.themeArt = true,
    this.followCardOpacity = true,
    this.child,
  });

  final AlignmentGeometry? alignment;
  final EdgeInsetsGeometry? padding;
  final Color? color;
  final BoxDecoration? decoration;
  final double? width;
  final double? height;
  final BoxConstraints? constraints;
  final EdgeInsetsGeometry? margin;
  final Clip clipBehavior;
  final double blur;
  final double? surfaceOpacity;
  final bool? applyCardStyle;
  final bool themeArt;
  final bool followCardOpacity;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final builder = TimetableTheme._of(context)?.surfaceBuilder;
    if (builder != null) return builder(context, this);
    final box = decoration ?? const BoxDecoration();
    final fill = color ?? box.color ?? TimetableColors.of(context).card;
    return Container(
      alignment: alignment,
      padding: padding,
      decoration: box.copyWith(
        color: fill.withValues(alpha: fill.a * (surfaceOpacity ?? 1)),
      ),
      width: width,
      height: height,
      constraints: constraints,
      margin: margin,
      clipBehavior: clipBehavior,
      child: child,
    );
  }
}
