import 'dart:async';

import 'package:flutter/material.dart';
import 'package:timetable/timetable.dart';

import 'features/workspaces/workspace.dart';
import 'ios.dart';
import 'periods_page.dart';

DateTime _dayOnly(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day);
DateTime _firstDay(LocalTerm term) =>
    _dayOnly(timetableWeekStartForPage(term.start, 0));
int termDayIndex(LocalTerm term, DateTime day) =>
    _dayOnly(day).difference(_firstDay(term)).inDays;
int? _teachingWeek(LocalTerm term, int index) =>
    index < 0 || index >= term.weeks * 7 ? null : index ~/ 7 + 1;

typedef _DailyCourse = ({CourseBlock course, String? start, String? end});

List<_DailyCourse> _coursesOn(LocalTerm term, DateTime day, int week) {
  final periods = term.periodsOn(day);
  final result = <_DailyCourse>[];
  for (final course in term.blocks) {
    if (course.weekday != day.weekday || !course.isActiveInWeek(week)) {
      continue;
    }
    final custom = term.customClock(course);
    result.add((
      course: course,
      start:
          custom?.$1 ?? periods.starts.elementAtOrNull(course.startSection - 1),
      end: custom?.$2 ?? periods.ends.elementAtOrNull(course.endSection - 1),
    ));
  }
  return result..sort((a, b) {
    final clock = (a.start ?? '23:59').compareTo(b.start ?? '23:59');
    return clock == 0
        ? a.course.startSection.compareTo(b.course.startSection)
        : clock;
  });
}

int _schoolMinute(DateTime now) {
  final local = now.toUtc().add(const Duration(hours: 8));
  return local.hour * 60 + local.minute;
}

int _start(_DailyCourse course) =>
    course.start == null ? 1440 : clockMinutes(course.start!);
int _end(_DailyCourse course) =>
    course.end == null ? 1440 : clockMinutes(course.end!);
bool _isOngoing(_DailyCourse course, int minute) =>
    course.end != null && _start(course) <= minute && minute < _end(course);
String _remainingToday(int remaining) =>
    remaining == 0 ? '今天的课已上完' : '今天还有 $remaining 节课';

String todayScheduleStatus(LocalTerm term, DateTime now) {
  final today = schoolToday(now);
  final week = _teachingWeek(term, termDayIndex(term, today));
  if (week == null) return '';
  final courses = _coursesOn(term, today, week);
  if (courses.isEmpty) return '今天没课';
  final minute = _schoolMinute(now);
  return _remainingToday(courses.where((c) => _end(c) > minute).length);
}

class DayView extends StatefulWidget {
  const DayView({
    super.key,
    required this.store,
    required this.initialDay,
    required this.onCourseTap,
  });

  final WorkspaceStore store;
  final DateTime initialDay;
  final void Function(CourseBlock course, int week) onCourseTap;

  @override
  State<DayView> createState() => _DayViewState();
}

class _DayViewState extends State<DayView> {
  static const _adjacentDays = 7;

  LocalTerm get term => widget.store.book.active;
  late int index = termDayIndex(
    term,
    widget.initialDay,
  ).clamp(-_adjacentDays, term.weeks * 7 + _adjacentDays - 1);
  late final controller = PageController(initialPage: index + _adjacentDays);
  late final Timer clock;

  DateTime dayAt(int page) => _firstDay(term).add(Duration(days: page));

  @override
  void initState() {
    super.initState();
    clock = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    clock.cancel();
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context);
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final day = dayAt(index);
        final week = _teachingWeek(term, index);
        final now = DateTime.now();
        return Scaffold(
          backgroundColor: ios.page,
          appBar: AppBar(
            backgroundColor: ios.page,
            toolbarHeight: 24 + MediaQuery.textScalerOf(context).scale(40),
            leadingWidth: 94,
            leading: IosTextButton(
              '‹ 本周',
              onPressed: () => Navigator.pop(context, day),
            ),
            title: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${day.month}月${day.day}日 周${timetableWeekdayNames[day.weekday - 1]}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  week == null ? '不在教学周内' : '第 $week 周',
                  style: TextStyle(fontSize: 13, color: ios.secondary),
                ),
              ],
            ),
          ),
          body: PageView.builder(
            controller: controller,
            itemCount: term.weeks * 7 + 2 * _adjacentDays,
            onPageChanged: (page) =>
                setState(() => index = page - _adjacentDays),
            itemBuilder: (context, page) =>
                timeline(context, page - _adjacentDays, now),
          ),
        );
      },
    );
  }

  Widget timeline(BuildContext context, int dayIndex, DateTime now) {
    final day = dayAt(dayIndex), week = _teachingWeek(term, dayIndex);
    final courses = week == null
        ? const <_DailyCourse>[]
        : _coursesOn(term, day, week);
    final today = calendarDate(day) == calendarDate(schoolToday(now));
    final minute = today ? _schoolMinute(now) : null;
    final current = minute == null
        ? -1
        : courses.indexWhere((c) => _isOngoing(c, minute));
    final next = minute == null
        ? -1
        : courses.indexWhere((c) => c.start != null && _start(c) > minute);
    final highlighted = current >= 0 ? current : next;
    return ListView(
      padding: EdgeInsets.only(
        top: 8,
        bottom: MediaQuery.paddingOf(context).bottom + 24,
      ),
      children: [
        if (week != null && courses.isNotEmpty) ...[
          IosHeader(
            minute == null
                ? '共 ${courses.length} 节课'
                : _remainingToday(
                    courses.where((c) => _end(c) > minute).length,
                  ),
          ),
          IosGroup(
            children: [
              for (final (i, lesson) in courses.indexed)
                _courseRow(
                  context,
                  lesson,
                  week,
                  minute: minute,
                  next: i == next,
                  highlighted: i == highlighted,
                ),
            ],
          ),
        ] else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 72),
            child: Column(
              children: [
                Icon(
                  Icons.event_available_outlined,
                  size: 40,
                  color: IosColors.of(context).secondary,
                ),
                const SizedBox(height: 12),
                const Text('这天没课'),
              ],
            ),
          ),
      ],
    );
  }

  Widget _courseRow(
    BuildContext context,
    _DailyCourse lesson,
    int week, {
    required int? minute,
    required bool next,
    required bool highlighted,
  }) {
    final course = lesson.course;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final customColor = ScheduleColorOption.fromStorage(
      term.appearance['color'] as String?,
    ).color;
    final courseColor =
        customColor ??
        getCourseColor(
          course.name,
          palette: TimetableColors.of(context).coursePalette,
          slots: CourseColorSlots.of(context),
          courseCode: course.courseCode,
          location: course.location,
        ).withValues(alpha: 1);
    final ended = minute != null && _end(lesson) <= minute;
    String? status;
    if (minute != null) {
      if (ended) {
        status = '已结束';
      } else if (_isOngoing(lesson, minute)) {
        status = '上课中 · 剩余 ${_end(lesson) - minute} 分钟';
      } else if (next) {
        status = '${_start(lesson) - minute} 分钟后上课';
      }
    }
    final (start, end) = (lesson.start, lesson.end);
    final details = [
      if (start == null || end == null)
        '第 ${course.startSection}–${course.endSection} 节',
      if (course.teacher case final teacher? when teacher.isNotEmpty) teacher,
      if (course.location case final room? when room.isNotEmpty) room,
    ].join(' · ');
    final shade = theme.brightness == Brightness.dark ? .18 : .09;
    return Opacity(
      opacity: ended ? .64 : 1,
      child: ColoredBox(
        color: highlighted
            ? colors.primary.withValues(alpha: shade)
            : Colors.transparent,
        child: Stack(
          children: [
            PositionedDirectional(
              start: 7,
              top: 10,
              bottom: 10,
              width: 4,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: courseColor,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            IosRow(
              leading: start == null || end == null
                  ? const Icon(Icons.schedule_rounded)
                  : FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(children: [Text(start), Text(end)]),
                    ),
              title: course.name,
              subtitleWidget: status == null && details.isEmpty
                  ? null
                  : Text.rich(
                      TextSpan(
                        style: TextStyle(color: colors.onSurfaceVariant),
                        children: [
                          if (status != null)
                            TextSpan(
                              text: status,
                              style: TextStyle(
                                color: ended ? null : colors.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          if (status != null && details.isNotEmpty)
                            const TextSpan(text: '\n'),
                          if (details.isNotEmpty) TextSpan(text: details),
                        ],
                      ),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
              onTap: () => widget.onCourseTap(course, week),
            ),
          ],
        ),
      ),
    );
  }
}
