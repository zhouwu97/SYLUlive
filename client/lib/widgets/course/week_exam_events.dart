import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:timetable/timetable_core.dart';
import 'package:timetable/timetable_week.dart';

import '../../models/exam_schedule.dart';
import '../../theme/app_palette.dart';
import '../motion/pressable_scale.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 只在显示时把考试对齐到节次，考试仍按原日期和钟点保存，不会变成课程。
///
/// 和课程撞了节次时盖在课程上，标签注明「撞课」。
List<TimetableWeekEvent> weekExamEvents(
  List<ExamModel> exams,
  List<CourseBlock> courses, {
  required DateTime semesterStart,
  required int slotCount,
  required VoidCallback onTap,
  double fontScale = 1,
}) {
  int minutes(String clock) {
    final parts = clock.split(':');
    return int.parse(parts[0]) * 60 + int.parse(parts[1]);
  }

  final monday =
      DateTime.utc(semesterStart.year, semesterStart.month, semesterStart.day)
          .subtract(Duration(days: semesterStart.weekday - 1));
  final events = <TimetableWeekEvent>[];
  for (final exam in exams) {
    final start = exam.startTime, end = exam.endTime;
    final day = DateTime.utc(start.year, start.month, start.day);
    final days = day.difference(monday).inDays;
    if (days < 0) continue;
    final week = days ~/ 7 + 1;
    final from = start.hour * 60 + start.minute;
    final to = from + end.difference(start).inMinutes;
    // 恰好在上课时结束或下课时开始，均不占该节。
    final count = min(slotCount, scheduleSectionStarts.length);
    final slots = [
      for (var i = 0; i < count; i++)
        if (from < minutes(scheduleSectionEnds[i]) &&
            to > minutes(scheduleSectionStarts[i]))
          i + 1,
    ];
    if (slots.isEmpty) {
      // 整场落在课间或晚课之后，放到紧接着的一节，卡片上仍写真实时间。
      final next = scheduleSectionStarts
          .take(count)
          .toList()
          .indexWhere((clock) => minutes(clock) >= from);
      slots.add(next < 0 ? count : next + 1);
    }
    final clashes = courses.any((c) =>
        c.weekday == day.weekday &&
        (c.weeks.isEmpty || c.weeks.contains(week)) &&
        c.startSection <= slots.last &&
        c.endSection >= slots.first);
    events.add(TimetableWeekEvent(
      week: week,
      weekday: day.weekday,
      summary: _ExamCard(exam, onTap: onTap, summary: true),
      slot: (
        first: slots.first,
        last: slots.last,
        child: _ExamCard(exam,
            onTap: onTap, fontScale: fontScale, clashes: clashes),
      ),
    ));
  }
  return events;
}

class _ExamCard extends StatelessWidget {
  const _ExamCard(
    this.exam, {
    required this.onTap,
    this.summary = false,
    this.clashes = false,
    this.fontScale = 1,
  });

  final ExamModel exam;
  final VoidCallback onTap;
  final bool summary;
  final bool clashes;
  final double fontScale;

  static String _clock(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    // 考试固定用琥珀色，和任何课程配色都能分开。
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark
        ? const Color(0xffffe3ad) // theme: fixed 考试识别色
        : const Color(0xff633505); // theme: fixed 考试识别色
    final accent = dark
        ? const Color(0xffffbf59) // theme: fixed 考试识别色
        : const Color(0xff9a4900); // theme: fixed 考试识别色
    final start = _clock(exam.startTime), end = _clock(exam.endTime);
    final date = '周${'一二三四五六日'[exam.startTime.weekday - 1]} '
        '${exam.startTime.month}/${exam.startTime.day}';
    final badge = DecoratedBox(
      decoration: BoxDecoration(
        color: accent,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        child: Text(
          clashes ? '考试·撞课' : '考试',
          style: TextStyle(
            color: dark
                ? const Color(0xff452400) // theme: fixed 考试识别色
                : Colors.white,
            fontSize: summary ? 12 : 10,
            fontWeight: FontWeight.w600,
            height: 1.25,
          ),
        ),
      ),
    );
    return Padding(
      padding:
          summary ? const EdgeInsets.fromLTRB(12, 0, 12, 6) : EdgeInsets.zero,
      child: Semantics(
        label: '考试，${exam.name}，$date，$start–$end，${exam.location}',
        button: true,
        onTap: onTap,
        excludeSemantics: true,
        child: PressableScale(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              decoration: BoxDecoration(
                color: dark
                    ? const Color(0xff482f16) // theme: fixed 考试识别色
                    : const Color(0xffffefcc), // theme: fixed 考试识别色
                border: Border.all(
                    color: const Color(0xffe8890c)), // theme: fixed 考试识别色
                borderRadius: BorderRadius.circular(AppShape.of(context).sm),
              ),
              padding: summary
                  ? const EdgeInsets.symmetric(horizontal: 10, vertical: 6)
                  : const EdgeInsets.all(3),
              child: summary
                  ? _summary(badge, ink, accent, '$date  $start–$end')
                  : _slot(badge, ink, accent, start, end),
            ),
          ),
        ),
      ),
    );
  }

  Widget _summary(Widget badge, Color ink, Color accent, String time) =>
      Row(children: [
        badge,
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                [exam.name, if (exam.location.isNotEmpty) exam.location]
                    .join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: ink, fontWeight: FontWeight.w600),
              ),
              Text(time, style: TextStyle(fontSize: 12, color: accent)),
            ],
          ),
        ),
        Icon(AppIcons.right, size: 18, color: accent),
      ]);

  Widget _slot(
          Widget badge, Color ink, Color accent, String start, String end) =>
      LayoutBuilder(builder: (context, box) {
        final compact = box.maxHeight < 85;
        return FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: box.maxWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(fit: BoxFit.scaleDown, child: badge),
                const SizedBox(height: 3),
                Text(
                  exam.name,
                  maxLines: box.maxHeight < 60
                      ? 1
                      : compact
                          ? 2
                          : 4,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: ink,
                    fontSize: (compact ? 11 : 13) * fontScale,
                    height: 1.15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 3),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    box.maxWidth >= 68 ? '$start–$end' : '$start\n$end',
                    style: TextStyle(
                      color: accent,
                      fontSize: 11 * fontScale,
                      height: 1.15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (!compact && exam.location.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    exam.location,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: ink,
                      fontSize: 11 * fontScale,
                      height: 1.15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      });
}
