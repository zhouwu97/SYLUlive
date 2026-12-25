import 'package:shenliyuan/widgets/app_bottom_sheet.dart';
import 'package:flutter/material.dart';
import 'package:timetable/timetable_sheets.dart' as shared;

import 'package:provider/provider.dart';

import '../../models/schedule/meeting.dart';
import '../../models/schedule/schedule_override.dart';
import '../../providers/course_schedule_provider.dart';
import '../../widgets/course/client_timetable_theme.dart';

class CourseCancellationSheet extends StatefulWidget {
  const CourseCancellationSheet({
    super.key,
    required this.course,
    required this.provider,
    required this.currentAcademicWeek,
    this.existingOverride,
  });

  final CourseBlock course;
  final CourseScheduleProvider provider;
  final int currentAcademicWeek;
  final ScheduleOverride? existingOverride;

  static Future<bool?> show(
    BuildContext context, {
    required CourseBlock course,
    required CourseScheduleProvider provider,
    required int currentAcademicWeek,
    ScheduleOverride? existingOverride,
  }) =>
      showAppModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        isDismissible: false,
        enableDrag: false,
        backgroundColor: Colors.transparent,
        builder: (_) => CourseCancellationSheet(
          course: course,
          provider: provider,
          currentAcademicWeek: currentAcademicWeek,
          existingOverride: existingOverride,
        ),
      );

  @override
  State<CourseCancellationSheet> createState() =>
      _CourseCancellationSheetState();
}

class _CourseCancellationSheetState extends State<CourseCancellationSheet> {
  late final _generation = widget.provider.contextGeneration;
  late final _totalTeachingWeeks = widget.provider.currentTerm.maxWeek;
  late final Meeting? _base = widget.provider.baseSchedule
      .where((course) => course.courseKey == widget.course.courseKey)
      .expand((course) => course.meetings)
      .where((meeting) => meeting.meetingKey == widget.course.meetingKey)
      .firstOrNull;

  @override
  Widget build(BuildContext context) {
    final generation = _generation;
    return ClientTimetableTheme(
      child: shared.CourseCancellationSheet(
        course: widget.course,
        currentAcademicWeek: widget.currentAcademicWeek,
        baseMeeting: _base,
        totalTeachingWeeks: _totalTeachingWeeks,
        isCurrent: () => generation == widget.provider.contextGeneration,
        onDelete: (visibleWeeks) async {
          final offset = widget.existingOverride?.weekOffset ?? 0;
          await widget.provider.createCancelOverride(
            courseKey: widget.course.courseKey!,
            meetingKey: widget.course.meetingKey!,
            affectedWeeks: visibleWeeks.map((week) => week - offset).toSet(),
            sourceSnapshotHash: _base!.computeSnapshotHash(),
            overrideId: widget.existingOverride?.id,
          );
        },
      ),
    );
  }
}

class CancelledCoursesSheet extends StatefulWidget {
  const CancelledCoursesSheet({super.key});

  static Future<void> show(
    BuildContext context, {
    required CourseScheduleProvider provider,
  }) =>
      showAppModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        isDismissible: false,
        enableDrag: false,
        backgroundColor: Colors.transparent,
        builder: (_) => ChangeNotifierProvider.value(
          value: provider,
          child: const CancelledCoursesSheet(),
        ),
      );

  @override
  State<CancelledCoursesSheet> createState() => _CancelledCoursesSheetState();
}

class _CancelledCoursesSheetState extends State<CancelledCoursesSheet> {
  late int _generation =
      context.read<CourseScheduleProvider>().contextGeneration;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CourseScheduleProvider>();
    final generation = _generation;
    return ClientTimetableTheme(
      child: shared.CancelledCoursesSheet(
        isCurrent: () => generation == provider.contextGeneration,
        loading: provider.sessionPhase == ScheduleSessionPhase.openingStore ||
            provider.sessionPhase == ScheduleSessionPhase.restoringCache,
        loadError: provider.sessionPhase == ScheduleSessionPhase.restoreFailed
            ? provider.errorMessage ?? '本机课表读取失败'
            : null,
        overrides: provider.overrides,
        baseSchedule: provider.baseSchedule,
        onRetry: () async {
          final pending = provider.retryLocalRestore();
          setState(() => _generation = provider.contextGeneration);
          await pending;
        },
        onConfirm: provider.confirmNeedsReviewOverride,
        onRestore: provider.restoreBaseMeeting,
      ),
    );
  }
}
