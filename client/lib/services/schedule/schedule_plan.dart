import 'package:timetable/timetable_core.dart'
    show
        Course,
        CourseBlock,
        ResolvedMeeting,
        ScheduleOverride,
        ScheduleResolver;

import '../../models/course_term.dart';

/// 一次编辑或同步的完整候选状态。渲染和持久化使用同一次解析的结果。
final class SchedulePlan {
  SchedulePlan({
    required this.term,
    required List<Course> base,
    required List<Course> manual,
    required List<ScheduleOverride> overrides,
    required Set<int> hidden,
  })  : base = List.unmodifiable(base),
        manual = List.unmodifiable(manual),
        overrides = List.unmodifiable(overrides),
        hidden = Set.unmodifiable(hidden),
        meetings = List.unmodifiable(const ScheduleResolver().resolve(
          baseSchedule: visibleCourses(base, hidden),
          overrides: overrides,
          manualCourses: manual,
          semesterId: term.id,
          totalTeachingWeeks: term.maxWeek,
        ));

  final CourseTerm term;
  final List<Course> base;
  final List<Course> manual;
  final List<ScheduleOverride> overrides;
  final Set<int> hidden;
  final List<ResolvedMeeting> meetings;
  late final List<CourseBlock> courses =
      List.unmodifiable(meetings.map(CourseBlock.fromResolvedMeeting));

  static List<Course> visibleCourses(List<Course> base, Set<int> hidden) => base
      .map((course) {
        final meetings = course.meetings
            .where((meeting) =>
                meeting.sourceCourseId == null ||
                !hidden.contains(meeting.sourceCourseId))
            .toList(growable: false);
        return meetings.isEmpty ? null : course.copyWith(meetings: meetings);
      })
      .whereType<Course>()
      .toList(growable: false);
}
