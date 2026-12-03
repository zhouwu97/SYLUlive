import 'package:flutter/material.dart';
import 'package:timetable/timetable_sheets.dart' as shared;

import 'client_timetable_theme.dart';

export 'package:timetable/timetable_sheets.dart' show CoursePreviewFields;

class CoursePreviewTile extends StatelessWidget {
  const CoursePreviewTile({
    super.key,
    required this.course,
    required this.isDark,
    this.dayLabel,
    this.note,
  });

  final Map<String, dynamic> course;
  final bool isDark;
  final String? dayLabel;
  final String? note;

  @override
  Widget build(BuildContext context) => ClientTimetableTheme(
        child: shared.CoursePreviewTile(
          course: course,
          isDark: isDark,
          dayLabel: dayLabel,
          note: note,
        ),
      );
}
