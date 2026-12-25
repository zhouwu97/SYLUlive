import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import 'competition_ui_tokens.dart';
import '../app_page_background.dart';

class CompetitionModuleTheme {
  const CompetitionModuleTheme._();

  static ThemeData of(BuildContext context) {
    final base = Theme.of(context);
    final isDark = base.brightness == Brightness.dark;
    final accent = CompetitionUiTokens.accent(isDark);
    final foreground = CompetitionUiTokens.titleColor(isDark);
    final colorScheme = base.colorScheme.copyWith(
      primary: accent,
      secondary: accent,
      surface: CompetitionUiTokens.cardBg(isDark),
      onSurface: foreground,
    );
    return base.copyWith(
      colorScheme: colorScheme,
      scaffoldBackgroundColor: AppPageBackground.color(context, CompetitionUiTokens.pageBg(isDark)),
      appBarTheme: base.appBarTheme.copyWith(
        backgroundColor: AppPageBackground.color(context, CompetitionUiTokens.pageBg(isDark)),
        foregroundColor: foreground,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
      ),
      progressIndicatorTheme:
          base.progressIndicatorTheme.copyWith(color: accent),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.brandFill(isDark),
          foregroundColor: Colors.white,
          disabledBackgroundColor: accent.withValues(alpha: 0.28),
          minimumSize: const Size(48, 44),
        ),
      ),
      floatingActionButtonTheme: base.floatingActionButtonTheme.copyWith(
        backgroundColor: AppColors.brandFill(isDark),
        foregroundColor: Colors.white,
        elevation: 1,
      ),
    );
  }
}
