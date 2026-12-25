import 'package:shenliyuan/widgets/app_bottom_sheet.dart';
import 'package:flutter/material.dart';
import 'package:timetable/timetable_sheets.dart' as shared;

import '../../providers/edu_provider.dart';
import 'client_timetable_theme.dart';

class CoursePreviewSheet extends StatelessWidget {
  const CoursePreviewSheet({
    super.key,
    required this.courses,
    required this.year,
    required this.semester,
    this.termTitle,
    required this.eduProvider,
  });

  final List<Map<String, dynamic>> courses;
  final String year;
  final int semester;
  final String? termTitle;
  final EduProvider eduProvider;

  static Future<bool?> show(
    BuildContext context, {
    required List<Map<String, dynamic>> courses,
    required String year,
    required int semester,
    String? termTitle,
    required EduProvider eduProvider,
  }) =>
      showAppModalBottomSheet<bool>(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder: (_) => CoursePreviewSheet(
          courses: courses,
          year: year,
          semester: semester,
          termTitle: termTitle,
          eduProvider: eduProvider,
        ),
      );

  @override
  Widget build(BuildContext context) => ClientTimetableTheme(
        child: shared.CoursePreviewSheet(
          courses: courses,
          termTitle: termTitle ??
              '$year-${int.parse(year) + 1} 第${semester == 3 ? "一" : "二"}学期课表',
        ),
      );
}
