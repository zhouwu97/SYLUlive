import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// 宿主可按课程名固定调色板槽位（如咕嘎按出现顺序分配，避免重色）；
/// 没有提供或名称未收录时按课程名哈希取色。
class CourseColorSlots extends InheritedWidget {
  const CourseColorSlots(
      {super.key, required this.slots, required super.child});
  final Map<String, int> slots;

  static Map<String, int> of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CourseColorSlots>()?.slots ??
      const {};

  @override
  bool updateShouldNotify(CourseColorSlots oldWidget) =>
      !mapEquals(slots, oldWidget.slots);
}

/// 根据课程名哈希计算颜色索引（不同课程不同颜色，非随机）
/// 空名称使用课程代码和地点区分。
int getCourseColorIndex(String name,
    {required int paletteLength, String? courseCode, String? location}) {
  String input = name;
  if (name.isEmpty) {
    input = '${courseCode ?? ''}_${location ?? ''}';
  }
  if (input.isEmpty) return 0;
  int hash = 0;
  for (int i = 0; i < input.length; i++) {
    hash += input.codeUnitAt(i);
  }
  return hash % paletteLength;
}

/// 获取课程卡片颜色
Color getCourseColor(
  String name, {
  required List<Color> palette,
  bool isActive = true,
  String? courseCode,
  String? location,
  Map<String, int> slots = const {},
}) {
  final idx = slots[name] ??
      getCourseColorIndex(
        name,
        paletteLength: palette.length,
        courseCode: courseCode,
        location: location,
      );
  final base = palette[idx % palette.length];
  return isActive
      ? base.withValues(alpha: 0.45)
      : Colors.grey.withValues(alpha: 0.4);
}
