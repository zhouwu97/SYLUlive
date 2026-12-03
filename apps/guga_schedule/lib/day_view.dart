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

typedef _DailyCourse = ({CourseBlock course, String? start, String? end});

List<_DailyCourse> _coursesOn(LocalTerm term, DateTime day, int index) {
  final periods = term.periodsOn(day);
  final result = <_DailyCourse>[];
  for (final course in term.blocks) {
    if (course.weekday != day.weekday ||
        !course.isActiveInWeek(index ~/ 7 + 1)) {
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

String todayScheduleStatus(LocalTerm term, DateTime now) {
  final today = schoolToday(now);
  final index = termDayIndex(term, today);
  if (index < 0 || index >= term.weeks * 7) return '';
  final courses = _coursesOn(term, today, index);
  if (courses.isEmpty) return '今天没课';
  final minute = _schoolMinute(now);
  final remaining = courses.where((c) => _end(c) > minute).length;
  return remaining == 0 ? '今天的课已上完' : '今天还有 $remaining 节课';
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
  LocalTerm get term => widget.store.book.active;
  late int index = termDayIndex(
    term,
    widget.initialDay,
  ).clamp(0, term.weeks * 7 - 1);
  late final controller = PageController(initialPage: index);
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
        final now = DateTime.now();
        return Scaffold(
          backgroundColor: ios.page,
          appBar: AppBar(
            backgroundColor: ios.page,
            leadingWidth: 94,
            leading: IosTextButton(
              '‹ 本周',
              onPressed: () => Navigator.pop(context, day),
            ),
            title: Text(
              '${day.month}月${day.day}日 周${timetableWeekdayNames[day.weekday - 1]}',
            ),
          ),
          body: PageView.builder(
            controller: controller,
            itemCount: term.weeks * 7,
            onPageChanged: (page) => setState(() => index = page),
            itemBuilder: (context, page) => timeline(context, page, now),
          ),
        );
      },
    );
  }

  Widget timeline(BuildContext context, int page, DateTime now) {
    final day = dayAt(page), courses = _coursesOn(term, day, page);
    final today = calendarDate(day) == calendarDate(schoolToday(now));
    final minute = _schoolMinute(now);
    final remaining = courses.where((c) => _end(c) > minute).length;
    final next = today
        ? courses.indexWhere((c) => c.start != null && _start(c) > minute)
        : -1;
    final colors = Theme.of(context).colorScheme;
    return ListView(
      padding: EdgeInsets.only(
        top: 8,
        bottom: MediaQuery.paddingOf(context).bottom + 24,
      ),
      children: [
        IosHeader(today ? '今天还有 $remaining 节课' : '共 ${courses.length} 节课'),
        if (courses.isEmpty)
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
          )
        else
          IosGroup(
            children: [
              for (final (i, lesson) in courses.indexed)
                IosRow(
                  leading: lesson.start == null || lesson.end == null
                      ? const Icon(Icons.schedule_rounded)
                      : FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Column(
                            children: [Text(lesson.start!), Text(lesson.end!)],
                          ),
                        ),
                  title: lesson.course.name,
                  titleColor: today && _end(lesson) <= minute
                      ? IosColors.of(context).secondary
                      : null,
                  subtitle: [
                    if (lesson.start == null || lesson.end == null)
                      '第 ${lesson.course.startSection}–${lesson.course.endSection} 节',
                    if (lesson.course.teacher case final teacher?
                        when teacher.isNotEmpty)
                      teacher,
                    if (lesson.course.location case final room?
                        when room.isNotEmpty)
                      room,
                  ].join(' · '),
                  subtitleWidget:
                      today &&
                          lesson.end != null &&
                          (_end(lesson) <= minute ||
                              _start(lesson) <= minute ||
                              i == next)
                      ? Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: _end(lesson) <= minute
                                    ? '已结束'
                                    : i == next
                                    ? '还有 ${_start(lesson) - minute} 分钟'
                                    : '上课中 · 剩余 ${_end(lesson) - minute} 分钟',
                                style: TextStyle(
                                  color: _end(lesson) <= minute
                                      ? null
                                      : colors.primary,
                                ),
                              ),
                              if (lesson.course.teacher?.isNotEmpty ?? false)
                                TextSpan(text: ' · ${lesson.course.teacher}'),
                              if (lesson.course.location?.isNotEmpty ?? false)
                                TextSpan(text: ' · ${lesson.course.location}'),
                            ],
                          ),
                        )
                      : null,
                  onTap: () => widget.onCourseTap(lesson.course, page ~/ 7 + 1),
                ),
            ],
          ),
      ],
    );
  }
}
