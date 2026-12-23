part of '../course_schedule_screen.dart';

const _wd = timetableWeekdayNames;

const _starts = scheduleSectionStarts;
const _ends = scheduleSectionEnds;

String? _buildScheduleShareText(CourseScheduleProvider sc, DateTime weekStart) {
  final academicWeek = sc.getAcademicWeek(weekStart);
  final activeCourses = sc.courses.where((c) {
    if (c.weekday < 1 || c.weekday > 7) return false;
    return academicWeek == null ||
        c.weeks.isEmpty ||
        c.weeks.contains(academicWeek);
  }).toList()
    ..sort((a, b) {
      final dayCompare = a.weekday.compareTo(b.weekday);
      if (dayCompare != 0) return dayCompare;
      return a.startSection.compareTo(b.startSection);
    });

  if (activeCourses.isEmpty) return null;

  final weekEnd = weekStart.add(const Duration(days: 6));
  final buffer = StringBuffer()
    ..writeln('沈理校园课表')
    ..writeln(
      academicWeek == null
          ? '${_ymd(weekStart)}-${_ymd(weekEnd)}'
          : '第 $academicWeek 周 ${_ymd(weekStart)}-${_ymd(weekEnd)}',
    );

  var currentWeekday = 0;
  for (final course in activeCourses) {
    if (course.weekday != currentWeekday) {
      currentWeekday = course.weekday;
      buffer
        ..writeln()
        ..writeln('周${_wd[course.weekday - 1]}');
    }

    final startIndex = _sectionIndex(course.startSection);
    final endIndex = _sectionIndex(course.endSection);
    final parts = <String>[
      coursePeriodLabel(course) ?? '${_starts[startIndex]}-${_ends[endIndex]}',
      course.name.isEmpty ? '课程' : course.name,
    ];
    final teacher = course.teacher?.trim();
    final location = course.location?.trim();
    if (teacher != null && teacher.isNotEmpty) parts.add('教师：$teacher');
    if (location != null && location.isNotEmpty) parts.add('教室：$location');
    if (course.weeks.isNotEmpty) {
      parts.add('周次：${_formatWeeks(course.weeks)}');
    }
    buffer.writeln(parts.join('  '));
  }

  return buffer.toString().trimRight();
}

int _sectionIndex(int section) {
  if (section <= 1) return 0;
  if (section >= _starts.length) return _starts.length - 1;
  return section - 1;
}

String _courseSectionLabel(CourseBlock course) {
  return coursePeriodLabel(course) ??
      '第${course.startSection}-${course.endSection}节';
}

String _ymd(DateTime d) => '${d.year}/${d.month}/${d.day}';

String _formatWeeks(List<int> weeks) {
  if (weeks.isEmpty) return '全周';
  final sorted = [...weeks]..sort();
  final ranges = <String>[];
  var start = sorted.first;
  var previous = sorted.first;

  for (final week in sorted.skip(1)) {
    if (week == previous + 1) {
      previous = week;
      continue;
    }
    ranges.add(_formatWeekRange(start, previous));
    start = week;
    previous = week;
  }
  ranges.add(_formatWeekRange(start, previous));
  return ranges.join(',');
}

String _formatWeekRange(int start, int end) =>
    start == end ? '$start' : '$start-$end';

extension _ScheduleShare on _CourseScheduleScreenState {
  Future<void> _shareSchedule(CourseScheduleProvider sc) async {
    final text = _buildScheduleShareText(sc, _weekStart);
    if (text == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('当前周暂无可分享的课程')));
      return;
    }
    await Share.share(text,
        subject: '沈理校园课表', sharePositionOrigin: sharePosition(context));
  }
}
