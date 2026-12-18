import 'package:flutter/material.dart';
import '../../models/campus_timeline.dart';
import '../../providers/course_schedule_provider.dart';
import '../../services/unified_timeline_service.dart';
import '../../theme/app_theme_tokens.dart';
import 'agent_surface.dart';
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
  final AgentOverview? data;
  final ValueChanged<String>? onSelect;
  final VoidCallback? openDraft;
  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final prompts = [
      if (data != null) (Icons.schedule, '明天什么时候有空？'),
      (Icons.emoji_events_outlined, '最近有哪些竞赛可以报名？'),
      (Icons.notifications_none_rounded, '帮我查一下最新校园通知'),
    ];
    return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
              decoration: t.isDark
                  ? BoxDecoration(
                      color: t.surface.withValues(alpha: .94),
                      borderRadius: BorderRadius.circular(16))
                  : null,
              padding: EdgeInsets.symmetric(
                  horizontal: 8, vertical: t.isDark ? 8 : 0),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        data?.greeting ??
                            overview(DateTime.now(), null).greeting,
                        style: TextStyle(
                            color: t.textSecondary, fontSize: 15, height: 1.4)),
                    Text(data?.summary ?? '仅查询公共信息',
                        style: TextStyle(
                            color: t.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 25,
                            height: 1.4)),
                    if (data?.next case final next?)
                      Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: AgentGlass(
                              radius: 15,
                              child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 13, vertical: 6),
                                  child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text('下一节',
                                            style: TextStyle(
                                                fontSize: 12.5,
                                                color: t.textTertiary)),
                                        const SizedBox(width: 14),
                                        Flexible(
                                            child: Text(next,
                                                style: TextStyle(
                                                    color: t.textPrimary,
                                                    fontSize: 12.5,
                                                    fontWeight:
                                                        FontWeight.w600)))
                                      ]))))
                  ])),
          const SizedBox(height: 14),
          AgentGlass(
              child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 7),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('可以这样问',
                            style: TextStyle(
                                color: t.textSecondary, fontSize: 12)),
                        const SizedBox(height: 9),
                        for (final (icon, question) in prompts) ...[
                          if (question != prompts.first.$2)
                            Divider(height: 1, indent: 40, color: t.divider),
                          InkWell(
                              onTap: onSelect == null
                                  ? null
                                  : () => onSelect!(question),
                              child: Container(
                                  constraints:
                                      const BoxConstraints(minHeight: 46),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 2, vertical: 5),
                                  child: Row(children: [
                                    CircleAvatar(
                                        radius: 16,
                                        backgroundColor: t.surfaceMuted,
                                        child: Icon(icon,
                                            color: t.primary, size: 19)),
                                    const SizedBox(width: 10),
                                    Expanded(
                                        child: Text(question,
                                            style: TextStyle(
                                                fontSize: 15,
                                                color: t.textPrimary))),
                                    Icon(Icons.chevron_right_rounded,
                                        color: t.textTertiary, size: 20)
                                  ])))
                        ]
                      ]))),
          Container(
              decoration: MediaQuery.sizeOf(context).width < 360 ||
                      MediaQuery.textScalerOf(context).scale(12) > 14 ||
                      t.isDark
                  ? BoxDecoration(
                      color: t.surface.withValues(alpha: .94),
                      borderRadius: BorderRadius.circular(16))
                  : null,
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(children: [
                Icon(Icons.lock_outline_rounded,
                    size: 13, color: t.textSecondary),
                const SizedBox(width: 5),
                Flexible(
                    child: Text('对话只留在本机，离开页面即清除',
                        style:
                            TextStyle(color: t.textSecondary, fontSize: 11.5)))
              ])),
          if (openDraft != null)
            AgentGlass(
                child: TextButton.icon(
                    onPressed: openDraft,
                    icon: const Icon(Icons.edit_note),
                    label: const Text('继续编辑二手帖草稿')))
        ]));
  }
}
