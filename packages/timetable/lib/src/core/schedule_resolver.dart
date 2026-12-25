import 'course.dart';
import 'course_source.dart';
import 'meeting.dart';
import 'resolved_meeting.dart';
import 'schedule_override.dart';

/// 课表解析器异常
class ScheduleResolverException implements Exception {
  final String message;
  const ScheduleResolverException(this.message);

  @override
  String toString() => 'ScheduleResolverException: $message';
}

/// 统一课表解析器（ScheduleResolver）
///
/// 任何 UI、桌面小组件、课程详情均必须通过本 Resolver 输出。
/// 输入：BaseSchedule（教务原始） + Overrides（本地调整规则） + ManualCourses（手动课程）
/// 输出：ResolvedMeeting 列表
class ScheduleResolver {
  const ScheduleResolver();

  static final Set<int> _defaultTeachingWeeks =
      Set<int>.unmodifiable(List.generate(20, (i) => i + 1));

  static Set<int> _normalizeWeeks(Set<int> weeks, int? totalTeachingWeeks) {
    if (weeks.isNotEmpty) return weeks;
    if (totalTeachingWeeks == null || totalTeachingWeeks <= 0) {
      return _defaultTeachingWeeks;
    }
    return Set<int>.unmodifiable(
      List<int>.generate(totalTeachingWeeks, (index) => index + 1),
    );
  }

  /// 解析并生成当前学期的最终课表
  List<ResolvedMeeting> resolve({
    required List<Course> baseSchedule,
    required List<ScheduleOverride> overrides,
    List<Course> manualCourses = const <Course>[],
    String? semesterId,
    int? totalTeachingWeeks,
  }) {
    // 1. 过滤指定学期的 Overrides
    final activeOverrides = overrides.where((o) {
      if (semesterId != null && o.semesterId != semesterId) return false;
      return o.isActive;
    }).toList();

    // 2. 校验同一 meetingKey 的活跃 Override 是否存在周次重叠（Section 11 强约束）
    _validateNoDisjointViolations(activeOverrides);

    // 组织 overrides 索引: courseKey -> meetingKey -> list of overrides
    final overrideMap = <String, Map<String, List<ScheduleOverride>>>{};
    for (final ov in activeOverrides) {
      overrideMap
          .putIfAbsent(ov.courseKey, () => <String, List<ScheduleOverride>>{})
          .putIfAbsent(ov.meetingKey, () => <ScheduleOverride>[])
          .add(ov);
    }

    final resolvedList = <ResolvedMeeting>[];

    // 3. 处理教务课表（BaseSchedule）
    for (final course in baseSchedule) {
      if (semesterId != null && course.semesterId != semesterId) continue;

      for (final meeting in course.meetings) {
        final effectiveWeeks =
            _normalizeWeeks(meeting.weeks, totalTeachingWeeks);
        final meetingOverrides =
            overrideMap[course.courseKey]?[meeting.meetingKey] ?? const [];

        if (meetingOverrides.isEmpty) {
          // 没有本地调整，原样保留
          resolvedList.add(_createResolved(
            course: course,
            meeting: meeting,
            weeks: effectiveWeeks,
            isOverridden: false,
          ));
          continue;
        }

        // 修改按原始周次生效，随后应用调课的周次偏移。
        final byWeek = <int, Map<ScheduleOverrideType, ScheduleOverride>>{};
        for (final rule in meetingOverrides) {
          for (final week in rule.affectedWeeks.intersection(effectiveWeeks)) {
            (byWeek[week] ??= {})[rule.type] = rule;
          }
        }
        final groups = <(
          ScheduleOverride?,
          ScheduleOverride?,
          ScheduleOverride?
        ),
            Set<int>>{};
        for (final week in effectiveWeeks) {
          final rules = byWeek[week];
          if (rules?.containsKey(ScheduleOverrideType.cancel) ?? false) {
            continue;
          }
          final key = (
            rules?[ScheduleOverrideType.reschedule],
            rules?[ScheduleOverrideType.changeRoom],
            rules?[ScheduleOverrideType.changeTeacher],
          );
          (groups[key] ??= {}).add(week);
        }
        for (final MapEntry(key: (time, room, teacher), value: sourceWeeks)
            in groups.entries) {
          final targetWeeks = time?.targetWeeksFor(sourceWeeks) ?? sourceWeeks;
          if (time != null &&
              targetWeeks.any((w) =>
                  w < 1 ||
                  (totalTeachingWeeks != null && w > totalTeachingWeeks))) {
            throw const ScheduleResolverException('目标周次超出本学期范围');
          }
          final overrideId = time?.id ?? room?.id ?? teacher?.id;
          resolvedList.add(_createResolved(
            course: course,
            meeting: meeting,
            weeks: targetWeeks,
            isOverridden: overrideId != null,
            overrideId: overrideId,
            time: time,
            room: room?.toRoom ?? time?.toRoom,
            teacher: teacher?.toTeacher,
          ));
        }
      }
    }

    // 4. 处理手动课程（Section 23: source = manual）
    for (final course in manualCourses) {
      if (semesterId != null && course.semesterId != semesterId) continue;
      for (final meeting in course.meetings) {
        resolvedList.add(_createResolved(
          course: course,
          meeting: meeting,
          weeks: _normalizeWeeks(meeting.weeks, totalTeachingWeeks),
          isOverridden: false,
        ));
      }
    }

    // 5. 冲突检测（Section 20 & 21: 识别时间重叠的课程）
    // 合并只作用于同一课程、完全相同时间的教务原安排，绝不吞掉其他调整。
    final replacements = activeOverrides
        .where((o) =>
            o.type == ScheduleOverrideType.reschedule && o.replaceSameCourse)
        .map((o) => o.id)
        .toSet();
    final replacingMeetings =
        resolvedList.where((r) => replacements.contains(r.overrideId)).toList();
    final matched = <String, Set<int>>{};
    final manual = resolvedList
        .where((item) => item.source == CourseSource.manual)
        .toList();
    final merged = <ResolvedMeeting>[];
    for (final meeting in resolvedList) {
      var weeks = meeting.weeks;
      if (!meeting.isOverridden && meeting.source == CourseSource.edu) {
        for (final replacement in replacingMeetings) {
          if (meeting.courseKey == replacement.courseKey &&
              meeting.weekday == replacement.weekday &&
              meeting.startSection == replacement.startSection &&
              meeting.endSection == replacement.endSection) {
            weeks = weeks.difference(replacement.weeks);
          }
        }
      }
      // 保留手动课的备注、配色和完整周次。只折叠与它完全一致的教务显示周。
      if (meeting.source == CourseSource.edu && !meeting.isOverridden) {
        for (final other in manual) {
          if (meeting.courseName.trim() == other.courseName.trim() &&
              meeting.weekday == other.weekday &&
              meeting.startSection == other.startSection &&
              meeting.endSection == other.endSection &&
              (meeting.room ?? '').trim() == (other.room ?? '').trim() &&
              (meeting.teacher == null ||
                  other.teacher == null ||
                  meeting.teacher == other.teacher) &&
              (meeting.teachingClassId == null ||
                  other.teachingClassId == null ||
                  meeting.teachingClassId == other.teachingClassId)) {
            final overlap = weeks.intersection(other.weeks);
            if (overlap.isEmpty) continue;
            matched.putIfAbsent(other.meetingKey, () => {}).addAll(overlap);
            weeks = weeks.difference(overlap);
          }
        }
      }
      if (weeks.isNotEmpty) {
        merged.add(meeting.copyWith(
            weeks: weeks, matchedWeeks: matched[meeting.meetingKey]));
      }
    }
    return _detectConflicts(merged);
  }

  static ResolvedMeeting _createResolved({
    required Course course,
    required Meeting meeting,
    required Set<int> weeks,
    required bool isOverridden,
    String? overrideId,
    ScheduleOverride? time,
    String? room,
    String? teacher,
  }) {
    return ResolvedMeeting(
      semesterId: course.semesterId,
      courseKey: course.courseKey,
      meetingKey: meeting.meetingKey,
      weekday: time?.toWeekday ?? meeting.weekday,
      startSection: time?.toStartSection ?? meeting.startSection,
      endSection: time?.toEndSection ?? meeting.endSection,
      weeks: weeks,
      room: room ?? meeting.room,
      teacher: teacher ?? meeting.teacher ?? course.teacher,
      source: course.source,
      isOverridden: isOverridden,
      overrideId: overrideId,
      courseName: course.name,
      courseCode: course.courseCode,
      teachingClassId: course.teachingClassId,
      color: course.color,
      note: meeting.note,
      periodOrder: meeting.periodOrder,
      periodLabel: meeting.periodLabel,
      periodLabels: meeting.periodLabels,
      sourceCourseId: meeting.sourceCourseId,
    );
  }

  /// 同一排课的时间、教室、教师分别约束其生效周次。
  static void _validateNoDisjointViolations(List<ScheduleOverride> overrides) {
    final group = <String, List<ScheduleOverride>>{};
    for (final ov in overrides) {
      final scopedKey = '${ov.semesterId}|${ov.courseKey}|${ov.meetingKey}';
      group.putIfAbsent(scopedKey, () => []).add(ov);
    }
    for (final entry in group.entries) {
      final list = entry.value;
      if (list.length <= 1) continue;
      for (var i = 0; i < list.length; i++) {
        for (var j = i + 1; j < list.length; j++) {
          if (!list[i].type.conflictsWith(list[j].type)) continue;
          final overlap =
              list[i].affectedWeeks.intersection(list[j].affectedWeeks);
          if (overlap.isNotEmpty) {
            throw ScheduleResolverException(
              '同一上课时间块 (${entry.key}) 存在重叠的本地调整规则: '
              '调整 ${list[i].id} 与 ${list[j].id} 在周次 $overlap 相交',
            );
          }
        }
      }
    }
  }

  /// 冲突检测：标记同一天、相同节次重叠、且周次重合的课程块（记录具体冲突周次）
  static List<ResolvedMeeting> _detectConflicts(List<ResolvedMeeting> list) {
    if (list.length <= 1) return list;

    final conflictWeeksMap = <int, Set<int>>{};
    for (var i = 0; i < list.length; i++) {
      final a = list[i];
      for (var j = i + 1; j < list.length; j++) {
        final b = list[j];
        if (a.weekday != b.weekday) continue;
        // 节次区间是否有重合
        final sectionOverlap =
            a.startSection <= b.endSection && b.startSection <= a.endSection;
        if (!sectionOverlap) continue;

        // 周次集合是否有交集
        final weekOverlap = a.weeks.intersection(b.weeks);
        if (weekOverlap.isNotEmpty) {
          conflictWeeksMap.putIfAbsent(i, () => <int>{}).addAll(weekOverlap);
          conflictWeeksMap.putIfAbsent(j, () => <int>{}).addAll(weekOverlap);
        }
      }
    }

    if (conflictWeeksMap.isEmpty) return list;

    return List<ResolvedMeeting>.generate(list.length, (idx) {
      final cw = conflictWeeksMap[idx];
      if (cw != null && cw.isNotEmpty) {
        final merged = Set<int>.from(list[idx].conflictWeeks)..addAll(cw);
        return list[idx].copyWith(conflictWeeks: merged);
      }
      return list[idx];
    });
  }
}
