import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';
import 'package:timetable/timetable.dart';
import '../accent.dart';
import '../features/workspaces/workspace.dart';

const schedulePlatform = MethodChannel('guga/platform');

/// 点提醒通知或小组件回到 App 时加一，课表页据此切回「课表」标签并回到本周。
final timetableRequests = ValueNotifier<int>(0);

/// 把当前课表交给系统：桌面小组件按天读课程，系统闹钟按 reminders 提醒；
/// keepAlive 为真时 Android 起前台服务，在通知栏常驻正在上 / 下一节课；
/// iOS 在前台开始或更新锁屏实时活动，系统只允许 App 在前台时这样做。
Future<int> projectSchedule(LocalTerm term, {bool keepAlive = false}) async {
  final days = <String, List<Map<String, String>>>{};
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
      final (:starts, :ends) = term.periodsOn(d);
      final custom = term.customClock(b);
      (days[calendarDate(d)] ??= []).add({
        'name': b.name,
        'start':
            custom?.$1 ??
            (b.startSection <= starts.length
                ? starts[b.startSection - 1]
                : '第${b.startSection}节'),
        // 没有下课时间时，小组件按上课时间判断这节课是否已结束。
        'end':
            custom?.$2 ??
            (b.endSection <= ends.length ? ends[b.endSection - 1] : ''),
        'location': b.location ?? '',
        'teacher': b.teacher ?? '',
        'color': _hex(
          gugaCoursePalette[(term.colors[b.name] ?? 0) %
              gugaCoursePalette.length],
        ),
      });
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
    jsonEncode({
      // 第一周的周一和总周数，小组件据此显示「第 N 周」。
      'monday': calendarDate(monday),
      'weeks': term.weeks,
      'days': days,
      'reminders': reminders,
      'keepAlive': keepAlive,
    }),
  );
  return reminders.length;
}

String _hex(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
