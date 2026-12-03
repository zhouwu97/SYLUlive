import 'package:flutter/material.dart';
import 'package:timetable/timetable_theme.dart';

import '../../features/theme_pack/theme_contrast.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_palette.dart';
import '../app_card.dart';

class ClientTimetableTheme extends StatelessWidget {
  const ClientTimetableTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => TimetableTheme(
        colors: _colors,
        shape: _shape,
        surfaceBuilder: _surface,
        child: child,
      );

  static TimetableColors _colors(BuildContext context) {
    final theme = Theme.of(context);
    final palette =
        theme.extension<AppPalette>() ?? AppPalette.defaults(theme.brightness);
    final isDark = theme.brightness == Brightness.dark;
    final todayFill = palette.timetableToday.a == 0
        ? palette.primaryContainer
        : Color.alphaBlend(palette.timetableToday, palette.background);
    final todayText =
        ThemeContrast.ratio(palette.onPrimaryContainer, todayFill) >= 4.5
            ? palette.onPrimaryContainer
            : ThemeContrast.ratio(Colors.white, todayFill) >= 4.5
                ? Colors.white
                : Colors.black;
    return TimetableColors(
      primary: palette.primary,
      onPrimary: palette.onPrimary,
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
      resolveContentSecondary: () =>
          appContentSecondaryColor(context, palette.textSecondary),
      warningSurface:
          isDark ? AppColors.warningSurfaceDark : AppColors.warningSurfaceLight,
      error: AppColors.danger,
      warning: AppColors.warning,
      success: AppColors.success,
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

  static TimetableShape _shape(BuildContext context) {
    final shape = AppShape.of(context);
    return TimetableShape(
      sm: shape.sm,
      md: shape.md,
      lg: shape.lg,
      sheet: shape.sheet,
    );
  }

  static Widget _surface(BuildContext context, TimetableSurface surface) =>
      AppCardSurface(
        alignment: surface.alignment,
        padding: surface.padding,
        color: surface.color,
        decoration: surface.decoration,
        width: surface.width,
        height: surface.height,
        constraints: surface.constraints,
        margin: surface.margin,
        clipBehavior: surface.clipBehavior,
        blur: surface.blur,
        surfaceOpacity: surface.surfaceOpacity,
        applyCardStyle: surface.applyCardStyle,
        themeArt: surface.themeArt,
        followCardOpacity: surface.followCardOpacity,
        child: surface.child,
      );
}
