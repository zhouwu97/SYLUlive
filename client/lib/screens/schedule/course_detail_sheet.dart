import 'package:shenliyuan/widgets/app_bottom_sheet.dart';
import 'package:flutter/material.dart';
import 'package:timetable/timetable_sheets.dart' as shared;

import 'package:provider/provider.dart';

import '../../providers/course_schedule_provider.dart';
import '../../widgets/course/client_timetable_theme.dart';
import '../../widgets/course/course_evaluation_section.dart';
import 'course_cancellation_sheet.dart';
import 'reschedule/course_adjustment_sheet.dart';

class CourseDetailSheet extends StatelessWidget {
  const CourseDetailSheet({
    super.key,
    required this.course,
    required this.currentAcademicWeek,
    this.onEditCustomCourse,
    this.onDeleteCustomCourse,
  });

  final CourseBlock course;
  final int currentAcademicWeek;
  final VoidCallback? onEditCustomCourse;
  final VoidCallback? onDeleteCustomCourse;

  static Future<bool?> show(
    BuildContext context, {
    required CourseBlock course,
    required int currentAcademicWeek,
    VoidCallback? onEditCustomCourse,
    VoidCallback? onDeleteCustomCourse,
  }) =>
      showAppModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => CourseDetailSheet(
          course: course,
          currentAcademicWeek: currentAcademicWeek,
          onEditCustomCourse: onEditCustomCourse,
          onDeleteCustomCourse: onDeleteCustomCourse,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CourseScheduleProvider>();
    return ClientTimetableTheme(
      child: shared.CourseDetailSheet(
        course: course,
        currentAcademicWeek: currentAcademicWeek,
        onEditCustomCourse: onEditCustomCourse,
        onDeleteCustomCourse: onDeleteCustomCourse,
        overrides: provider.overrides,
        onConfirmOverride: provider.confirmNeedsReviewOverride,
        onRestoreOverride: provider.restoreBaseMeeting,
        onAdjust: (context, override) => CourseAdjustmentSheet.show(
          context,
          course: course,
          provider: provider,
          currentAcademicWeek: currentAcademicWeek,
          existingOverride: override,
        ),
        onCancel: (context, override) => CourseCancellationSheet.show(
          context,
          course: course,
          provider: provider,
          currentAcademicWeek: currentAcademicWeek,
          existingOverride: override,
        ),
        evaluationBuilder: (_) => CourseEvaluationSection(
          courseName: course.name,
          teacherName: course.teacher ?? '',
        ),
      ),
    );
  }
}
