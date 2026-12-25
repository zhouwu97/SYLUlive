import 'package:flutter/material.dart';

/// Shared design tokens for the ranking/evaluation system.
/// Different ranking categories use different accent colours so
/// the whole system no longer relies on a single purple palette.
final class RankingTokens {
  RankingTokens._();

  // ── Base palette (shared with campus / competition) ────────────────
  static Color pageBg(bool isDark) =>
      isDark ? const Color(0xFF14161A) : const Color(0xFFF2F2F7);

  static Color cardBg(bool isDark) =>
      isDark ? const Color(0xFF1E2126) : Colors.white;

  static Color borderColor(bool isDark) =>
      isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE4E4EA);

  static Color titleColor(bool isDark) =>
      isDark ? Colors.white : const Color(0xFF16181D);

  static Color subColor(bool isDark) =>
      isDark ? Colors.grey.shade400 : const Color(0xFF5C5D66);

  static Color mutedColor(bool isDark) =>
      isDark ? const Color(0xFF8F9099) : const Color(0xFF6C6D77);

  // ── Per-category accents ───────────────────────────────────────────

  /// Canteen / dining — warm amber-orange
  static Color canteenAccent(bool isDark) =>
      isDark ? const Color(0xFFFBBF24) : const Color(0xFFF59E0B);
  static Color canteenAccentSoft(bool isDark) => isDark
      ? const Color(0xFFFBBF24).withValues(alpha: 0.12)
      : const Color(0xFFFFF4DE);

  /// Teacher / subject
  static Color teacherAccent(bool isDark) =>
      isDark ? const Color(0xFF7AB0FF) : const Color(0xFF2A6FEB);
  static Color teacherAccentSoft(bool isDark) => isDark
      ? const Color(0xFF7AB0FF).withValues(alpha: 0.12)
      : const Color(0xFFE4EEFE);

  /// Major
  static Color majorAccent(bool isDark) => teacherAccent(isDark);
  static Color majorAccentSoft(bool isDark) => teacherAccentSoft(isDark);

  /// Price / hot colour — kept for prices on market cards etc.
  static Color priceColor(bool isDark) =>
      isDark ? const Color(0xFFFFAB85) : const Color(0xFFC2410C);

  /// Success green
  static Color successColor(bool isDark) =>
      isDark ? const Color(0xFF5BD08F) : const Color(0xFF0F7A45);
  static Color successSoft(bool isDark) =>
      isDark ? const Color(0xFF142B1F) : const Color(0xFFE8F7EE);

  /// Warning
  static Color warningColor(bool isDark) =>
      isDark ? const Color(0xFFF2B15A) : const Color(0xFF9A5B00);

  /// 评分星标
  static const Color star = Color(0xFFF5A623);

  // ── Spacing / sizing ───────────────────────────────────────────────
  static const double pageH = 16.0;
  static const double cardRadius = 20.0;
  static const double chipRadius = 999.0;
  static const double cardPadding = 14.0;
  static const double cardGap = 10.0;
  static const double sectionGap = 14.0;
  static const double searchHeight = 46.0;
  static const double tabHeight = 38.0;
  static const double listItemHeight = 88.0;

  // ── Decorations ────────────────────────────────────────────────────
  static BoxDecoration cardDecoration(
    bool isDark, {
    Color? overrideColor,
    Color? borderOverride,
  }) {
    return BoxDecoration(
      color: overrideColor ?? cardBg(isDark),
      borderRadius: BorderRadius.circular(cardRadius),
      border: borderOverride == null
          ? null
          : Border.all(color: borderOverride, width: 0.5),
    );
  }
}
