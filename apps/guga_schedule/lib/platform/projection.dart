import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:timetable/timetable.dart';
import '../features/workspaces/workspace.dart';

const schedulePlatform = MethodChannel('guga/platform');

Future<int> projectSchedule(LocalTerm term) async {
  final days = <String, List<String>>{};
  final blocks = term.blocks
    ..sort((a, b) => a.startSection.compareTo(b.startSection));
  final monday = DateTime.utc(
    term.start.year,
    term.start.month,
    term.start.day,
  ).subtract(Duration(days: term.start.weekday - 1));
  for (final b in blocks) {
    for (final week in b.weeks) {
      final d = monday.add(Duration(days: (week - 1) * 7 + b.weekday - 1));
      final starts = term.periodsOn(d).starts;
      final time =
          term.customClock(b)?.$1 ??
          (b.startSection <= starts.length
              ? starts[b.startSection - 1]
              : '第${b.startSection}节');
      (days[calendarDate(d)] ??= []).add(
        '$time  ${b.name}  ${b.location ?? ""}',
      );
    }
  }
  final now = DateTime.now().toUtc().add(const Duration(hours: 8));
  // 共享计算器接受学校墙上时钟。生成绝对时间戳后才能交给系统闹钟。
  final wall = DateTime(
    now.year,
    now.month,
    now.day,
    now.hour,
    now.minute,
    now.second,
  );
  final planned = <CourseReminderEntry>[];
  if (term.reminders) {
    for (final block in blocks) {
      final custom = term.customClock(block);
      final variants = [
        term.starts,
        if (custom == null) ...term.datedPeriods.map((t) => t.periods.starts),
      ];
      for (final starts in variants) {
        final clocks = custom == null
            ? starts
            : List.generate(block.startSection, (_) => custom.$1);
        final entries = courseReminderEntries(
          [block],
          term.start,
          wall,
          term.advance,
          sectionStarts: clocks,
          maxWeek: term.weeks,
        );
        planned.addAll(
          entries.where(
            (e) =>
                custom != null ||
                identical(term.periodsOn(e.classStart).starts, starts),
          ),
        );
      }
    }
    planned.sort((a, b) => a.time.compareTo(b.time));
  }
  final reminders = [
    for (final entry in planned.take(Platform.isIOS ? 64 : 400))
      {
        'time': DateTime.utc(
          entry.time.year,
          entry.time.month,
          entry.time.day,
          entry.time.hour,
          entry.time.minute,
        ).subtract(const Duration(hours: 8)).millisecondsSinceEpoch,
        'title': entry.title,
        'body': entry.body,
      },
  ];
  await schedulePlatform.invokeMethod(
    'project',
    jsonEncode({'name': term.title, 'days': days, 'reminders': reminders}),
  );
  return reminders.length;
}
