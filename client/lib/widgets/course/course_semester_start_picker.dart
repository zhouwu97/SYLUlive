import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:timetable/timetable_sheets.dart' as shared;

import '../../models/course_term.dart';
import '../../providers/theme_provider.dart';
import 'client_timetable_theme.dart';

import '../campus/campus_theme.dart';

DateTime defaultSemesterStartMonth(CourseTerm term) {
  final year = int.tryParse(term.year) ?? DateTime.now().year;
  return term.semester == 3 ? DateTime(year, 8) : DateTime(year + 1, 2);
}

class CourseSemesterStartPicker {
  static Future<DateTime?> show(
    BuildContext context, {
    required CourseTerm term,
    DateTime? initialMonday,
  }) {
    final pickerTheme = CampusTheme.withBrandAccent(Theme.of(context));
    return showModalBottomSheet<DateTime>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Theme(
        data: pickerTheme,
        child: ClientTimetableTheme(
          child: Builder(
            builder: (context) => shared.CourseSemesterStartPickerContent(
              defaultMonth: defaultSemesterStartMonth(term),
              termTitle: term.title,
              initialMonday: initialMonday,
              customBackground:
                  context.watch<ThemeProvider?>()?.shouldShowCustomBackground ==
                      true,
            ),
          ),
        ),
      ),
    );
  }
}
