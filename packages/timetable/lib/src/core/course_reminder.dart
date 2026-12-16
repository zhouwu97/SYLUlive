import 'dart:math';

import 'course_block.dart';
import 'deterministic_course_id.dart';
import 'schedule_periods.dart';

List<CourseReminderEntry> courseReminderEntries(
  List<CourseBlock> courses,
  DateTime semesterStart,
  DateTime now,
  int advanceMinutes, {
  List<String> sectionStarts = scheduleSectionStarts,
  int maxWeek = 20,
}) {
  final start = DateTime(
    semesterStart.year,
    semesterStart.month,
    semesterStart.day,
  ).subtract(Duration(days: semesterStart.weekday - 1));
  final entries = <CourseReminderEntry>[];

  for (final course in courses) {
    if (course.startSection < 1 || course.startSection > sectionStarts.length) {
      continue;
    }
    final clock = sectionStarts[course.startSection - 1].split(':');
    final startHour = int.tryParse(clock.first);
    final startMinute = clock.length > 1 ? int.tryParse(clock[1]) : null;
    if (startHour == null || startMinute == null) continue;
    final weeks = course.weeks.isEmpty
        ? _fallbackWeeks(semesterStart, now, maxWeek)
        : course.weeks;
    for (final week in weeks) {
      final classDate = start.add(
        Duration(days: (week - 1) * 7 + (course.weekday - 1)),
      );
      final classStart = DateTime(
        classDate.year,
        classDate.month,
        classDate.day,
        startHour,
        startMinute,
      );
      final reminderAt = classStart.subtract(
        Duration(minutes: advanceMinutes),
      );
      if (!reminderAt.isAfter(now)) continue;

      entries.add(
        CourseReminderEntry(
          id: _notificationId(course, week),
          course: course,
          time: reminderAt,
          classStart: classStart,
          title: _titleFor(course),
          body: _bodyFor(course),
          detailText: _detailTextFor(course, classStart),
          payload: 'course:${course.id}:${reminderAt.toIso8601String()}',
        ),
      );
    }
  }

  entries.sort((a, b) => a.time.compareTo(b.time));
  return entries;
}

List<int> _fallbackWeeks(DateTime semesterStart, DateTime now, int maxWeek) {
  // 未指定周次的课程只预排接下来八周，截止学期末。
  final currentWeek = max(
    1,
    (now.difference(semesterStart).inDays / 7).floor() + 1,
  );
  final last = min(maxWeek, currentWeek + 8);
  return [for (var week = currentWeek; week <= last; week++) week];
}

int _notificationId(CourseBlock course, int week) {
  // 调整提前量后仍能用原 ID 撤销系统通知。
  final raw =
      '${course.courseCode}_${course.weekday}_${course.startSection}_$week';
  return deterministicStringHash(raw);
}

String _titleFor(CourseBlock course) {
  final name = course.name.isEmpty ? '课程' : course.name;
  return '即将上课 · $name';
}

String _bodyFor(CourseBlock course) {
  final parts = <String>[];
  final teacher = course.teacher?.trim();
  final location = course.location?.trim();
  if (teacher != null && teacher.isNotEmpty) parts.add(teacher);
  if (location != null && location.isNotEmpty) parts.add(location);
  parts.add('第${course.startSection}-${course.endSection}节');
  return parts.join(' · ');
}

String _detailTextFor(CourseBlock course, DateTime classStart) {
  final lines = <String>[];
  final teacher = course.teacher?.trim();
  final location = course.location?.trim();
  if (teacher != null && teacher.isNotEmpty) lines.add('教师：$teacher');
  if (location != null && location.isNotEmpty) lines.add('教室：$location');
  lines.add('节次：第${course.startSection}-${course.endSection}节');
  lines.add('开始时间：${_hm(classStart)}');
  return lines.join('\n');
}

String _hm(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

class CourseReminderEntry {
  final int id;
  final CourseBlock course;
  final DateTime time;
  final DateTime classStart;
  final String title;
  final String body;
  final String detailText;
  final String payload;

  const CourseReminderEntry({
    required this.id,
    required this.course,
    required this.time,
    required this.classStart,
    required this.title,
    required this.body,
    required this.detailText,
    required this.payload,
  });
}
