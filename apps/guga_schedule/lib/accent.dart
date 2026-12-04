import 'package:flutter/material.dart';
import 'package:timetable/campus_theme.dart';

/// 课程块调色板：前 5 色与沈理相同，后 7 色补齐色相；
/// 顺序让依次分配的相邻课程色相拉开。
const gugaCoursePalette = <Color>[
  Color(0xFF448AFF),
  Color(0xFFFF9800),
  Color(0xFF9C27B0),
  Color(0xFF00C853),
  Color(0xFFFF5252),
  Color(0xFF26A69A),
  Color(0xFF5C6BC0),
  Color(0xFFE6A100),
  Color(0xFFEC407A),
  Color(0xFF29B6F6),
  Color(0xFF8D6E63),
  Color(0xFF7CB342),
];

/// 咕嘎的界面主色：学期标签、今天列、底栏选中项、添加按钮与弹层选中项。
/// 课程块颜色不受影响。
enum GugaAccent {
  blue(
    '晴空蓝',
    Color(0xFF2F7CF6),
    Color(0xFF1F5FCC),
    Color(0xFF7AB0FF),
    Color(0xFF0B1F3F),
    Color(0xFF9CC3FF),
  ),
  purple(
    '葡萄紫',
    Color(0xFF7A5AF0),
    Color(0xFF5B3FCB),
    Color(0xFFB4A0FF),
    Color(0xFF23154F),
    Color(0xFFC9BAFF),
  ),
  ink(
    '墨黑',
    Color(0xFF1F2328),
    Color(0xFF1F2328),
    Color(0xFFE6E8E8),
    Color(0xFF111315),
    Color(0xFFF2F4F3),
  );

  const GugaAccent(
    this.label,
    this.light,
    this.lightText,
    this.dark,
    this.onDark,
    this.darkText,
  );
  final String label;
  final Color light, lightText, dark, onDark, darkText;

  static GugaAccent parse(Object? name) =>
      values.where((a) => a.name == name).firstOrNull ?? blue;

  /// [coursePalette] 为空用咕嘎默认课程配色（跟随壁纸时由课表外观算出）。
  ThemeData theme(Brightness brightness, {List<Color>? coursePalette}) {
    final isDark = brightness == Brightness.dark;
    final base = AppPalette.defaults(brightness);
    final primary = isDark ? dark : light;
    final text = isDark ? darkText : lightText;
    Color tint(double a) =>
        Color.alphaBlend(primary.withValues(alpha: a), base.background);
    return AppTheme.build(
      brightness: brightness,
      useSystemFont: true,
      palette: base.copyWith(
        primary: primary,
        onPrimary: isDark ? onDark : Colors.white,
        primaryContainer: tint(isDark ? .16 : .12),
        onPrimaryContainer: text,
        tagBackground: tint(isDark ? .14 : .10),
        tagText: text,
        navSelected: primary,
        coursePalette: coursePalette ?? gugaCoursePalette,
      ),
    );
  }
}
