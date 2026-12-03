import 'package:flutter/material.dart';

const defaultCoursePalette = <Color>[
  Color(0xFF448AFF),
  Color(0xFF00C853),
  Color(0xFF9C27B0),
  Color(0xFFFF5252),
  Color(0xFFFF9800),
];

typedef TimetableSurfaceBuilder = Widget Function(
  BuildContext context,
  TimetableSurface surface,
);

/// Retains the host's palette, shape and surface material across popup routes.
class TimetableTheme extends InheritedTheme {
  const TimetableTheme({
    super.key,
    required this.colors,
    required this.shape,
    this.surfaceBuilder,
    required super.child,
  });

  final TimetableColors Function(BuildContext context) colors;
  final TimetableShape Function(BuildContext context) shape;
  final TimetableSurfaceBuilder? surfaceBuilder;

  static TimetableTheme? _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TimetableTheme>();

  @override
  Widget wrap(BuildContext context, Widget child) => TimetableTheme(
        colors: colors,
        shape: shape,
        surfaceBuilder: surfaceBuilder,
        child: child,
      );

  @override
  bool updateShouldNotify(TimetableTheme oldWidget) =>
      colors != oldWidget.colors ||
      shape != oldWidget.shape ||
      surfaceBuilder != oldWidget.surfaceBuilder;
}

class TimetableColors {
  const TimetableColors({
    required this.primary,
    required this.onPrimary,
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
  }) : _resolveContentSecondary = resolveContentSecondary;

  final Color primary;
  final Color onPrimary;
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

  static TimetableColors of(BuildContext context) {
    final inherited = TimetableTheme._of(context);
    if (inherited != null) return inherited.colors(context);
    final theme = Theme.of(context);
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
      TimetableTheme._of(context)?.shape(context) ?? const TimetableShape();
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
