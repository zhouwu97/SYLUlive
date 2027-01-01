import 'package:flutter/material.dart';
import 'package:timetable/timetable_theme.dart';
import 'package:timetable/timetable_week.dart' as timetable;

import '../app_popup_menu.dart';
import 'package:shenliyuan/theme/app_icons.dart';

export 'package:timetable/timetable_week.dart' show CourseMenuAction;

class CourseActionMenu extends timetable.CourseActionMenu {
  const CourseActionMenu({
    super.key,
    required this.isDark,
    required super.onSelected,
  });
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableColors.of(context);
    return AppPopupMenuButton<timetable.CourseMenuAction>(
      icon: Icon(AppIcons.more, color: colors.textPrimary),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      color: colors.card,
      elevation: 8,
      onSelected: onSelected,
      itemBuilder: buildItems,
    );
  }
}
