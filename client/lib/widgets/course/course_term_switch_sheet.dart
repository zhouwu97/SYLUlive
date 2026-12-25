import 'package:shenliyuan/widgets/app_bottom_sheet.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:timetable/timetable_sheets.dart' as shared;

import '../../models/course_term.dart';
import '../../providers/theme_provider.dart';
import 'client_timetable_theme.dart';

class CourseTermSwitchSheet extends StatelessWidget {
  const CourseTermSwitchSheet({
    super.key,
    required this.currentTerm,
    required this.enrollmentYear,
  });

  final CourseTerm currentTerm;
  final int enrollmentYear;

  static Future<CourseTerm?> show(
    BuildContext context, {
    required CourseTerm currentTerm,
    required int enrollmentYear,
  }) =>
      showAppModalBottomSheet<CourseTerm>(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder: (_) => CourseTermSwitchSheet(
          currentTerm: currentTerm,
          enrollmentYear: enrollmentYear,
        ),
      );

  @override
  Widget build(BuildContext context) => ClientTimetableTheme(
        child: shared.CourseTermSwitchSheet(
          currentTerm: currentTerm,
          terms: CourseTermCatalog.generate(enrollmentYear: enrollmentYear),
          customBackground:
              context.watch<ThemeProvider?>()?.shouldShowCustomBackground ==
                  true,
        ),
      );
}
