import 'package:flutter/material.dart';
import '../../models/campus_timeline.dart';
import '../../providers/course_schedule_provider.dart';
import '../../services/unified_timeline_service.dart';
import '../../theme/app_theme_tokens.dart';
import 'agent_surface.dart';
import 'agent_motion.dart';
import 'agent_turn.dart';
import 'agent_tools.dart';

typedef AgentOverview = ({String greeting, String summary, String? next});

AgentOverview overview(DateTime now, List<CampusTimelineItem>? courses) {
  final greeting = switch (now.hour) {
    >= 5 && < 11 => '早上好',
    >= 11 && < 14 => '中午好',
    >= 14 && < 18 => '下午好',
    _ => '晚上好'
  };
  if (courses == null) {
    return (greeting: greeting, summary: '课表还没同步', next: null);
  }
  final future = courses.where((e) => e.startAt.isAfter(now));
  final next = future.firstOrNull;
  final tomorrow = DateUtils.addDaysToDate(now, 1);
  final today = future.where((e) => e.startAt.isBefore(tomorrow)).length;
  final count =
      future.where((e) => DateUtils.isSameDay(e.startAt, tomorrow)).length;
  return (
    greeting: greeting,
    summary: today > 0
        ? '今天还有 $today 节课'
        : count > 0
            ? '明天有 $count 节课'
            : '明天${weekday(tomorrow)}，全天没有课',
    next: next == null
        ? null
        : '${weekday(next.startAt)} ${clock(next.startAt)} ${next.title}${next.location.isEmpty ? '' : ' · ${next.location}'}'
  );
}

AgentOverview scheduleOverview(CourseScheduleProvider schedule) {
  final now = DateTime.now();
  final available = hasAgentSchedule(schedule);
  return overview(
      now,
      available
          ? const UnifiedTimelineService().build(
              range: DateTimeRange(
                  start: now, end: DateUtils.addDaysToDate(now, 168)),
              courses: schedule.courses,
              semesterStart: schedule.semesterStart)
          : null);
}

class AgentWelcome extends StatelessWidget {
  const AgentWelcome(
      {super.key, required this.data, required this.onSelect, this.openDraft});
  final AgentOverview data;
  final ValueChanged<String>? onSelect;
  final VoidCallback? openDraft;
  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final wall = AgentStyle.wall(context);
    const prompts = ['明天什么时候有空？', '最近有哪些竞赛可以报名？', '帮我查一下最新校园通知'];
    final next = data.next;
    final chip = Row(mainAxisSize: MainAxisSize.min, children: [
      Text('下一节', style: TextStyle(fontSize: 13, color: t.textSecondary)),
      const SizedBox(width: 14),
      Flexible(
          child: Text(wall ? next ?? '' : next?.split(' · ').first ?? '',
              style: TextStyle(
                  fontSize: 13,
                  color: t.textPrimary,
                  fontWeight: FontWeight.w600)))
    ]);
    final greeting = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment:
            wall ? CrossAxisAlignment.start : CrossAxisAlignment.center,
        children: [
          if (wall)
            Text(data.greeting,
                style: TextStyle(fontSize: 15, color: t.textSecondary)),
          Text(
              wall
                  ? data.summary
                  : '${data.greeting}，${data.summary.replaceFirst('，全天没有课', '没有课')}',
              textAlign: wall ? TextAlign.start : TextAlign.center,
              style: TextStyle(
                  fontSize: wall ? 25 : 23,
                  height: 1.4,
                  color: t.textPrimary,
                  fontWeight: FontWeight.bold)),
          if (next != null)
            Padding(
                padding: const EdgeInsets.only(top: 8),
                child: wall
                    ? AgentGlass(
                        radius: 15,
                        child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 13, vertical: 6),
                            child: chip))
                    : Container(
                        decoration: BoxDecoration(
                            color: t.surfaceMuted,
                            borderRadius: BorderRadius.circular(16)),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 6),
                        child: chip))
        ]);
    final rows = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (wall) ...[
            Text('可以这样问',
                style: TextStyle(color: t.textSecondary, fontSize: 12)),
            const SizedBox(height: 8)
          ],
          for (final question in prompts) ...[
            if (wall && question != prompts.first)
              Divider(height: 1, color: t.divider),
            AiPressable(
                onTap: onSelect == null ? null : () => onSelect!(question),
                child: Container(
                    constraints: BoxConstraints(minHeight: wall ? 45 : 44),
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(children: [
                      Expanded(
                          child: Text(question,
                              style: TextStyle(
                                  color: t.textPrimary, fontSize: 15.5))),
                      if (wall)
                        Icon(Icons.chevron_right_rounded,
                    size: 20,
                    color: AppThemeTokens.of(context).chevron)
                    ])))
          ],
          if (openDraft != null)
            AiPressable(
                onTap: openDraft,
                child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child:
                        Text('继续编辑二手帖草稿', style: TextStyle(color: t.primary))))
        ]);
    final top = agentHeaderHeight(context) + 14;
    if (wall) {
      return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, top, 16, 16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: greeting),
            const SizedBox(height: 14),
            AgentGlass(
                child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: rows))
          ]));
    }
    return LayoutBuilder(builder: (_, bounds) {
      final available =
          (bounds.maxHeight - top - 12).clamp(0.0, double.infinity);
      return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(24, top, 24, 12),
          child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: available),
              child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Padding(
                        padding: EdgeInsets.only(
                            top: (MediaQuery.sizeOf(context).height * .37 - top)
                                .clamp(0.0, available * .4)),
                        child: greeting),
                    Padding(
                        padding: EdgeInsets.only(
                            bottom: (bounds.maxHeight -
                                    MediaQuery.sizeOf(context).height +
                                    150)
                                .clamp(0.0, 80.0)),
                        child: rows)
                  ])));
    });
  }
}
