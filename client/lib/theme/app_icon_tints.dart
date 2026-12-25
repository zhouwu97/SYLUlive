import 'dart:ui';

/// 八个识别色，图标、版块、课程和等级共用。实色配白图标，浅底配深字。
/// 只用来区分类别，不表示能不能点，也不表示状态。
abstract final class AppIconTints {
  // theme: fixed — 功能识别色，由 AppThemeStyle.identity 随主题协调
  static const blue = Color(0xFF3A7AED);
  static const teal = Color(0xFF0E9A94);
  static const green = Color(0xFF259F56);
  static const orange = Color(0xFFE3770E);
  static const red = Color(0xFFE24947);
  static const pink = Color(0xFFD54E82);
  static const purple = Color(0xFF9A60CF);
  static const indigo = Color(0xFF7173D4);

  // 依次为浅色的底和字、深色的底和字。
  static final _tones = {
    blue: (0xFFE8F1FF, 0xFF234F99, 0xFF202E44, 0xFF98BFFE),
    teal: (0xFFDAF7F6, 0xFF075F5F, 0xFF0A3535, 0xFF65D2D2),
    green: (0xFFE2F6E6, 0xFF026430, 0xFF1B3422, 0xFF8CD19E),
    orange: (0xFFFEECE1, 0xFF7F3F00, 0xFF3F2717, 0xFFF0AD7F),
    red: (0xFFFEEBE9, 0xFF8C2D2B, 0xFF422522, 0xFFF8A49D),
    pink: (0xFFFEEAF1, 0xFF862C56, 0xFF40242F, 0xFFF2A3C1),
    purple: (0xFFF4ECFE, 0xFF643B8B, 0xFF332840, 0xFFCDAEF2),
    indigo: (0xFFEDEFFE, 0xFF494597, 0xFF2A2B44, 0xFFB3B6FD),
  };

  /// 小标签的底色和文字。不在八色里的颜色（AI 等级、版主自选色）按同样的深浅推算。
  static (Color background, Color text) tone(Color solid, bool isDark) {
    final tone = _tones[solid];
    if (tone != null) {
      return isDark
          ? (Color(tone.$3), Color(tone.$4))
          : (Color(tone.$1), Color(tone.$2));
    }
    return (
      solid.withValues(alpha: isDark ? .2 : .12),
      Color.lerp(solid,
          isDark ? const Color(0xFFFFFFFF) : const Color(0xFF000000), .5)!
    );
  }
}
