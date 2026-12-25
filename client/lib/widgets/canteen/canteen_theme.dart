import 'package:flutter/material.dart';

/// 校园餐饮 Feature Token。
///
/// 餐饮视觉作为独立 Feature Token 收敛，不再依赖 RankingTokens，
/// 校园榜单改主题时不会把餐饮一起带跑。
abstract final class CanteenTheme {
  CanteenTheme._();

  // ── Light tokens ────────────────────────────────────────────
  static const Color page = Color(0xFFF2F2F7); // 页面背景
  static const Color surface = Color(0xFFFFFFFF); // 内容 surface
  static const Color surfaceMuted = Color(0xFFEDEDF1); // 浅灰底（filter chip 未选中 / 占位）
  static const Color textPrimary = Color(0xFF16181D);
  static const Color textSecondary = Color(0xFF5C5D66);
  static const Color textTertiary = Color(0xFF6C6D77);
  static const Color border = Color(0xFFE4E4EA);
  static const Color accent = Color(0xFF2A6FEB); // 按钮 / 选中
  static const Color accentStrong = Color(0xFF1F5FCC); // 浅底上的文字
  static const Color accentSoft = Color(0xFFE4EEFE); // 选中 chip 底
  static const Color star = Color(0xFFF5A623); // 评分星标

  // ── 排名排版色（纯文字，无底色 / 无 badge / 无阴影）────────────
  static const Color rank1 = Color(0xFFD68A20);
  static const Color rank2 = Color(0xFF87909A);
  static const Color rank3 = Color(0xFFA66A43);
  static const Color rankN = Color(0xFFB0B3B7);

  // ── Radius ─────────────────────────────────────────────────
  static const double radiusSm = 10; // chip / 小控件
  static const double radiusMd = 14; // 图片圆角
  static const double radiusLg = 20; // hero 底部过渡 / 大型 surface

  // ── isDark-aware accessors ─────────────────────────────────
  static Color pageBg(bool isDark) => isDark ? const Color(0xFF14161A) : page;
  static Color surfaceBg(bool isDark) =>
      isDark ? const Color(0xFF1E2126) : surface;
  static Color surfaceMutedBg(bool isDark) =>
      isDark ? const Color(0xFF2B2F36) : surfaceMuted;
  static Color textPrimaryColor(bool isDark) =>
      isDark ? const Color(0xFFF2F4F3) : textPrimary;
  static Color textSecondaryColor(bool isDark) =>
      isDark ? const Color(0xFFADAEB6) : textSecondary;
  static Color textTertiaryColor(bool isDark) =>
      isDark ? const Color(0xFF8F9099) : textTertiary;
  static Color borderColor(bool isDark) =>
      isDark ? const Color(0xFF31343A) : border;
  static Color accentColor(bool isDark) =>
      isDark ? const Color(0xFF7AB0FF) : accent;
  static Color accentStrongColor(bool isDark) =>
      isDark ? const Color(0xFF9CC3FF) : accentStrong;
  static Color accentSoftColor(bool isDark) =>
      isDark ? const Color(0xFF22314A) : accentSoft;

  static Color rankColor(int rank) => switch (rank) {
        1 => rank1,
        2 => rank2,
        3 => rank3,
        _ => rankN,
      };
}
