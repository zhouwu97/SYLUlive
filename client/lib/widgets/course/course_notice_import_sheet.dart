import 'package:flutter/material.dart';

import '../../providers/auth_provider.dart';
import '../../providers/course_schedule_provider.dart';
import '../../services/schedule/course_notice_import.dart';
import '../notice_import_sheet.dart';
import 'course_preview_tile.dart';

typedef CourseNoticeImportOutcome = ({
  int count,
  int firstWeek,
  bool conflicts
});

class CourseNoticeImportSheet extends StatelessWidget {
  const CourseNoticeImportSheet(
      {super.key,
      required this.auth,
      required this.schedule,
      required this.semesterStart,
      required this.isCurrent});

  final AuthProvider auth;
  final CourseScheduleProvider schedule;
  final DateTime semesterStart;
  final bool Function() isCurrent;

  @override
  Widget build(BuildContext context) =>
      NoticeImportSheet<CustomCourseDraft, CourseNoticeImportOutcome>(
        auth: auth,
        title: 'AI 导入课表',
        subtitle: schedule.currentTerm.title,
        itemLabel: '课表',
        isCurrent: isCurrent,
        recognize: (input) async {
          final result = await CourseNoticeImportService(auth.dio).recognize(
            text: input.text,
            imageBytes: input.imageBytes,
            classLabel: input.classLabel,
            referenceDate: input.referenceDate,
            authEpoch: input.authEpoch,
            userId: input.userId,
            cancelToken: input.cancelToken,
          );
          return (
            classes: result.classes,
            items: result.resolve(
              semesterStart: semesterStart,
              maxWeek: schedule.currentTerm.maxWeek,
              maxSection:
                  schedule.periodSlotCount < 12 ? 12 : schedule.periodSlotCount,
              useStandardPeriodTimes: !schedule.usesProviderPeriodLayout,
            )
          );
        },
        preview: (draft) {
          final date = draft.weeks.length == 1
              ? semesterStart.add(Duration(
                  days: (draft.weeks.single - 1) * 7 + draft.weekday - 1))
              : null;
          final weekday = '周${'一二三四五六日'[draft.weekday - 1]}';
          return CoursePreviewTile(
            course: {
              'name': draft.name,
              'start_section': draft.startSection,
              'end_section': draft.endSection,
              'location': draft.location,
              'teacher': draft.teacher,
              'weeks': draft.weeks
            },
            isDark: Theme.of(context).brightness == Brightness.dark,
            dayLabel: date == null
                ? weekday
                : '${date.year}年${date.month}月${date.day}日 $weekday',
            note: draft.note,
          );
        },
        save: (drafts) async {
          final added = await schedule.importCustomCourses(drafts,
              isCurrent: () => context.mounted && isCurrent());
          final keys = added.map((course) => course.courseKey).toSet();
          final weeks = added.isEmpty
              ? drafts.expand((draft) => draft.weeks)
              : added.expand((course) => course.weeks);
          return (
            count: added.length,
            firstWeek: weeks.reduce((a, b) => a < b ? a : b),
            conflicts: schedule.courses.any((course) =>
                keys.contains(course.courseKey) && course.hasConflict)
          );
        },
      );
}
