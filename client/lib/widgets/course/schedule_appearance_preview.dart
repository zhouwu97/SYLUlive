import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:timetable/timetable_core.dart';
import 'package:timetable/timetable_settings.dart';
import 'package:timetable/timetable_theme.dart';
import 'package:timetable/timetable_week.dart' hide CourseActionMenu;

import '../../providers/course_schedule_provider.dart';
import '../../theme/app_theme_style.dart';

/// 「课表外观」上方的真实课表；没有课或没设开学日时返回 null。
Widget? scheduleAppearancePreview(
    BuildContext context, ScheduleAppearance appearance) {
  final schedule = context.watch<CourseScheduleProvider?>();
  if (schedule == null ||
      schedule.courses.isEmpty ||
      schedule.semesterStart == null) {
    return null;
  }
  return _SchedulePreview(schedule: schedule, appearance: appearance);
}

class _SchedulePreview extends StatefulWidget {
  const _SchedulePreview({required this.schedule, required this.appearance});

  final CourseScheduleProvider schedule;
  final ScheduleAppearance appearance;

  @override
  State<_SchedulePreview> createState() => _SchedulePreviewState();
}

class _SchedulePreviewState extends State<_SchedulePreview> {
  late final int _week = _initialWeek();
  late final _controller = PageController(initialPage: _week - 1);

  /// 停在本周；本周没课（假期、考试周）就挑课最多的一周。
  int _initialWeek() {
    final schedule = widget.schedule;
    int count(int week) =>
        schedule.courses.where((c) => c.isActiveInWeek(week)).length;
    final last = schedule.currentTerm.maxWeek;
    final now =
        teachingWeekFor(DateTime.now(), semesterStart: schedule.semesterStart!);
    if (now != null && now >= 1 && now <= last && count(now) > 0) return now;
    var best = 1;
    for (var week = 2; week <= last; week++) {
      if (count(week) > count(best)) best = week;
    }
    return best;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final schedule = widget.schedule;
    final appearance = widget.appearance;
    final start = schedule.semesterStart!;
    return LayoutBuilder(
      builder: (context, constraints) {
        // 按课表页的宽度排版再整体缩小，字号和行高的比例才和实际一致。
        final width = MediaQuery.sizeOf(context)
            .width
            .clamp(constraints.maxWidth, constraints.maxWidth + 40);
        return FittedBox(
          child: SizedBox(
            width: width,
            height: constraints.maxHeight * width / constraints.maxWidth,
            child: TimetableWeekView(
              header: const SizedBox.shrink(),
              courses: schedule.courses,
              weekStart: timetableWeekStartForPage(start, _week - 1),
              academicWeek: _week,
              semesterStart: start,
              maxWeek: schedule.currentTerm.maxWeek,
              slotCount: schedule.periodSlotCount,
              controller: _controller,
              canDragWeek: true,
              onWeekSettled: () {},
              onCourseTap: (_) {},
              fontScale: appearance.fontScale,
              slotHeight: appearance.slotHeight,
              cardOpacity: appearance.opacity,
              textColor: appearance.textColor.color,
              courseColor: appearance.courseColor.color,
              tintedText: appearance.textColor == ScheduleColorOption.tinted,
              readableText: scheduleReadableText(
                TimetableColors.of(context),
                textColor: appearance.textColor,
                courseColor: appearance.courseColor,
              ),
              titleStyle: AppThemeStyle.of(context).title,
            ),
          ),
        );
      },
    );
  }
}
