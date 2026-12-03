import 'package:flutter/material.dart';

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
}) {
  final idx = getCourseColorIndex(
    name,
    paletteLength: palette.length,
    courseCode: courseCode,
    location: location,
  );
  final base = palette[idx];
  return isActive
      ? base.withValues(alpha: 0.45)
      : Colors.grey.withValues(alpha: 0.4);
}
