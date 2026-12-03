import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:timetable/timetable_sheets.dart' as shared;

import '../../models/course_term.dart';
import '../../providers/theme_provider.dart';
import 'client_timetable_theme.dart';

import 'course_semester_start_picker.dart' show defaultSemesterStartMonth;

class CourseSemesterStartSheet extends StatelessWidget {
  const CourseSemesterStartSheet({
    super.key,
    required this.term,
    this.initialMonday,
  });

  final CourseTerm term;
  final DateTime? initialMonday;

  @override
  Widget build(BuildContext context) => ClientTimetableTheme(
        child: shared.CourseSemesterStartSheet(
          defaultMonth: defaultSemesterStartMonth(term),
          termTitle: term.title,
          initialMonday: initialMonday,
          customBackground:
              context.watch<ThemeProvider?>()?.shouldShowCustomBackground ==
                  true,
        ),
      );
}
