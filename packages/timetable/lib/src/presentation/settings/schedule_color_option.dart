import 'package:flutter/material.dart';

import '../../theme/oklch.dart';

/// 课程块或文字的颜色选择；[name] 是存储值，自选颜色存成 `#RRGGBB`。
@immutable
class ScheduleColorOption {
  const ScheduleColorOption._(this.name, this.label, this.color);

  /// 自选颜色；和固定选项同色时归到固定选项。
  factory ScheduleColorOption.of(Color color) {
    for (final option in values) {
      if (option.color?.toARGB32() == color.toARGB32()) return option;
    }
    return ScheduleColorOption._(hexColor(color), '自定义', color);
  }

  static const theme = ScheduleColorOption._('theme', '默认', null);

  /// 只用于文字：每个课程块用自己颜色的深色字。
  static const tinted = ScheduleColorOption._('tinted', '同色深字', null);
  static const dark =
      ScheduleColorOption._('dark', '深色', Color(0xFF1F2937));
  static const white = ScheduleColorOption._('white', '白色', Color(0xFFFFFFFF));
  static const blue = ScheduleColorOption._('blue', '蓝色', Color(0xFF2563EB));
  static const green = ScheduleColorOption._('green', '绿色', Color(0xFF15803D));
  static const purple =
      ScheduleColorOption._('purple', '紫色', Color(0xFF7E22CE));
  static const orange =
      ScheduleColorOption._('orange', '橙色', Color(0xFFC2410C));

  static const values = [
    theme,
    tinted,
    dark,
    white,
    blue,
    green,
    purple,
    orange,
  ];

  final String name;
  final String label;
  final Color? color;

  static ScheduleColorOption fromStorage(String? value) {
    for (final option in values) {
      if (option.name == value) return option;
    }
    final color = parseHexColor(value);
    return color == null ? theme : ScheduleColorOption.of(color);
  }

  @override
  bool operator ==(Object other) =>
      other is ScheduleColorOption && other.name == name;

  @override
  int get hashCode => name.hashCode;
}
