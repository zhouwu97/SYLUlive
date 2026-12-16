import 'package:timetable/timetable_week.dart' as timetable;

export 'package:timetable/timetable_week.dart' show CourseMenuAction;

class CourseActionMenu extends timetable.CourseActionMenu {
  const CourseActionMenu({
    super.key,
    required this.isDark,
    required super.onSelected,
  });
  final bool isDark;
}
