import 'package:flutter/material.dart';

/// 全局颜色 token 与语义系统。
abstract final class AppColors {
  // Brand Tokens
  static const brandPrimary = Color(0xFF2A6FEB);
  static const brandPrimaryStrong = Color(0xFF1F5FCC);
  static const brandSurfaceLight = Color(0xFFE4EEFE);
  static const brandSurfaceDark = Color(0xFF22314A);

  // Status Tokens
  static const success = Color(0xFF169B5B);
  static const successSurfaceLight = Color(0xFFE8F7EE);
  static const successSurfaceDark = Color(0xFF142B1F);

  static const warning = Color(0xFFF59E0B);
  static const warningSurfaceLight = Color(0xFFFFF3DD);
  static const warningSurfaceDark = Color(0xFF2E2413);

  static const danger = Color(0xFFE54848);
  static const dangerSurfaceLight = Color(0xFFFFEAEA);
  static const dangerSurfaceDark = Color(0xFF2D1818);

  /// 状态文字和小图标。上面的 success／warning／danger 只用于进度条、圆点等色块，
  /// 当小字用对比度不够。
  static Color successText(bool isDark) =>
      isDark ? const Color(0xFF5BD08F) : const Color(0xFF0F7A45);
  static Color warningText(bool isDark) =>
      isDark ? const Color(0xFFF2B15A) : const Color(0xFF9A5B00);
  static Color dangerText(bool isDark) =>
      isDark ? const Color(0xFFFF8A80) : const Color(0xFFC93434);

  /// 默认外观实心按钮的底色，配白字。能取到 AppThemeTokens 的地方用 primaryFill。
  static Color brandFill(bool isDark) =>
      isDark ? const Color(0xFF2F6FE8) : brandPrimary;

  /// 未读红点和数字角标。
  static const unread = Color(0xFFE5484D);

  /// 发布、通过等绿色实心按钮的底色，配白字。
  static const successFill = Color(0xFF0F7A45);

  /// 删除、解绑等实心按钮的底色，配白字。
  static const dangerFill = Color(0xFFC93434);

  static const info = Color(0xFF426C85);
  static const infoSurfaceLight = Color(0xFFEAF2F6);
  static const infoSurfaceDark = Color(0xFF18242C);

  // Surface Tokens
  static const surfacePrimaryLight = Color(0xFFF2F2F7);
  static const surfaceSecondaryLight = Colors.white;
  static const surfaceMutedLight = Color(0xFFEDEDF1);
  static const surfaceFocusedLight = Color(0xFFE8EDF6);
  static const surfacePrimaryDark = Color(0xFF14161A);
  static const surfaceSecondaryDark = Color(0xFF1E2126);
  static const surfaceMutedDark = Color(0xFF2B2F36);
  static const surfaceFocusedDark = Color(0xFF323843);

  // Text Tokens
  static const textPrimaryLight = Color(0xFF16181D);
  static const textSecondaryLight = Color(0xFF5C5D66);
  static const textMutedLight = Color(0xFF6C6D77);
  static const textTertiaryLight = Color(0xFF6C6D77);
  static const textPrimaryDark = Color(0xFFF2F4F3);
  static const textSecondaryDark = Color(0xFFADAEB6);
  static const textTertiaryDark = Color(0xFF8F9099);

  // Border Tokens
  static const borderNormalLight = Color(0xFFDCDCE3);
  static const borderSubtleLight = Color(0xFFE4E4EA);
  static const borderNormalDark = Color(0xFF3A3E46);
  static const borderSubtleDark = Color(0xFF31343A);

  // 首页 Feed 轻量状态表面：用于版块 badge 与弱化的精华 badge。
  static const feedSectionSurfaceLight = Color(0xFFE4EEFE);
  static const feedFeaturedSurfaceLight = Color(0xFFFFF3DD);
  static const feedFeaturedTextLight = Color(0xFF9A5B00);
  static const feedFeaturedSurfaceDark = Color(0xFF3A2A18);
  static const feedFeaturedTextDark = Color(0xFFF2B15A);

  // Composer & Control Tokens
  static const composerSurfaceLight = Color(0xFFFFFFFF);
  static const composerSurfaceDark = Color(0xFF1E2126);
  static const composerInputLight = Color(0xFFEDEDF1);
  static const composerInputFocusedLight = Color(0xFFE8EDF6);
  static const composerInputDark = Color(0xFF2B2F36);
  static const composerInputFocusedDark = Color(0xFF323843);
  static const composerDividerLight = Color(0xFFE4E4EA);
  static const composerDividerDark = Color(0xFF31343A);

  // Search Bar
  static const searchBarFillLight = Color(0xFFE4E4EA);
  static const searchBarFillDark = Color(0xFF2B2F36);

  // Chat Message Bubbles
  static const messageIncomingLight = Color(0xFFEDEDF1);
  static const messageIncomingBorderLight = Color(0xFFE4E4EA);
  static const messageIncomingDark = Color(0xFF2B2F36);
  static const messageIncomingBorderDark = Color(0xFF3A3E46);
  // Chat Message Bubbles & Send Button （与主按钮同色，配白字）
  static const messageOutgoingLight = Color(0xFF2A6FEB);
  static const messageOutgoingDark = Color(0xFF2F6FE8);
  static const messageOutgoingTextLight = Color(0xFFFFFFFF);
  static const messageOutgoingTextDark = Color(0xFFFFFFFF);

  // Icons & Disabled States
  static const iconNeutralLight = Color(0xFF5E5F67);
  static const iconNeutralDark = Color(0xFFB1B8B4);
  static const iconMutedLight = Color(0xFF6C6D77);
  static const iconMutedDark = Color(0xFF707874);
  static const disabledControlLight = Color(0xFFEDEDF1);
  static const disabledControlDark = Color(0xFF2B2F36);
  static const disabledControlTextLight = Color(0xFFB8B8C0);
  static const disabledControlTextDark = Color(0xFF5C5E66);

  // ==================================================================
  //  分数与成绩语义 Helper 函数
  // ==================================================================

  /// 分数前景色语义：90 分以上绿色，不及格红色，其余用正文色。
  static Color scoreColor(num score, {required bool isDark}) {
    if (score >= 90) return successText(isDark);
    if (score >= 60) return isDark ? textPrimaryDark : textPrimaryLight;
    return dangerText(isDark);
  }

  /// 分数背景色语义
  static Color scoreSurface(num score, {required bool isDark}) {
    if (score >= 90) {
      return isDark ? successSurfaceDark : successSurfaceLight;
    }
    if (score >= 60) {
      return isDark ? surfaceMutedDark : surfaceMutedLight;
    }
    return isDark ? dangerSurfaceDark : dangerSurfaceLight;
  }

  /// 评级文字前景色语义 (优秀/良好/及格/不及格)
  static Color gradeStatusColor(String grade, {required bool isDark}) {
    final trimmed = grade.trim();
    if (trimmed == '优秀') return successText(isDark);
    if (trimmed == '良好' || trimmed == '及格' || trimmed == '正常') {
      return isDark ? textPrimaryDark : textPrimaryLight;
    }
    if (trimmed == '不及格' ||
        trimmed.contains('未通过') ||
        trimmed.contains('不合格')) {
      return dangerText(isDark);
    }
    return isDark ? textSecondaryDark : textSecondaryLight;
  }

  /// 评级背景色语义
  static Color gradeStatusSurface(String grade, {required bool isDark}) {
    final trimmed = grade.trim();
    if (trimmed == '优秀') {
      return isDark ? successSurfaceDark : successSurfaceLight;
    }
    if (trimmed == '良好' || trimmed == '及格' || trimmed == '正常') {
      return isDark ? surfaceMutedDark : surfaceMutedLight;
    }
    if (trimmed == '不及格' ||
        trimmed.contains('未通过') ||
        trimmed.contains('不合格')) {
      return isDark ? dangerSurfaceDark : dangerSurfaceLight;
    }
    return isDark ? surfaceMutedDark : surfaceMutedLight;
  }
}
