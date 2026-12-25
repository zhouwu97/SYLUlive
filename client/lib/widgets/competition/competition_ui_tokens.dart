import 'package:flutter/material.dart';

class CompetitionUiTokens {
  // --- Colors ---
  static Color pageBg(bool isDark) =>
      isDark ? const Color(0xFF14161A) : const Color(0xFFF2F2F7);

  static Color cardBg(bool isDark) =>
      isDark ? const Color(0xFF1E2126) : Colors.white;

  static Color accent(bool isDark) =>
      isDark ? const Color(0xFF7AB0FF) : const Color(0xFF2A6FEB);

  static Color accentSoft(bool isDark) => isDark
      ? const Color(0xFF7AB0FF).withValues(alpha: 0.12)
      : const Color(0xFFE4EEFE);

  static Color borderColor(bool isDark) =>
      isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE4E4EA);

  static Color titleColor(bool isDark) =>
      isDark ? Colors.white : const Color(0xFF16181D);

  static Color subColor(bool isDark) =>
      isDark ? Colors.grey.shade400 : const Color(0xFF5C5D66);

  static Color dangerColor(bool isDark) =>
      isDark ? const Color(0xFFFF8A80) : const Color(0xFFC93434);

  static Color warningColor(bool isDark) =>
      isDark ? const Color(0xFFF2B15A) : const Color(0xFF9A5B00);

  /// 警告类提示的浅底，与 accentSoft 同构，避免各页面各自手调透明度。
  static Color warningSoft(bool isDark) =>
      isDark ? const Color(0xFF2E2413) : const Color(0xFFFFF3DD);

  static Color upcomingColor(bool isDark) =>
      isDark ? const Color(0xFFF0AD7F) : const Color(0xFFB0580A);

  static Color pendingColor(bool isDark) =>
      isDark ? const Color(0xFF90A4AE) : const Color(0xFF6C6D77);

  static Color archivedColor(bool isDark) =>
      isDark ? const Color(0xFF78909C) : const Color(0xFFB8BFC6);

  // --- 匹配度语义色 ---
  //
  // 只服务「匹配度」这一个维度：不得与人工评级（competition_rating）的展示混用，
  // 也不得替代成功/错误这类全局状态语义（ACCESSIBILITY §Contrast）。
  // 浅色沿用设计系统登记的业务功能色（CampusTheme.green / cyan），
  // 深色用提亮变体以保证对比度；explore 复用中性的待确认色，避免暗示「好/坏」。
  static Color matchTierColor(String tier, bool isDark) {
    switch (tier.trim()) {
      case 'strong':
        return isDark ? const Color(0xFF5BD08F) : const Color(0xFF0F7A45);
      case 'suitable':
        return isDark ? const Color(0xFF65D2D2) : const Color(0xFF075F5F);
      default:
        return pendingColor(isDark);
    }
  }

  /// 匹配度徽标的浅底，与 accentSoft 同构。
  static Color matchTierSoft(String tier, bool isDark) =>
      matchTierColor(tier, isDark).withValues(alpha: 0.12);

  // --- Dimensions ---
  static const double pagePadding = 16.0;
  static const double cardRadius = 20.0;
  static const double compactCardRadius = 14.0;
  static const double controlRadius = 10.0;
  static const double chipRadius = 999.0;

  // --- Decorations ---
  static BoxDecoration cardDecoration(bool isDark) => BoxDecoration(
        color: cardBg(isDark),
        borderRadius: BorderRadius.circular(cardRadius),
      );
}
