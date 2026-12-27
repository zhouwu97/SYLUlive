import 'package:flutter/material.dart';
import '../../models/campus_timeline.dart';
import '../../providers/course_schedule_provider.dart';
import '../../services/unified_timeline_service.dart';
import '../../theme/app_theme_tokens.dart';
import 'agent_icon.dart';
import 'agent_motion.dart';
import 'agent_tools.dart';
import 'agent_turn.dart';

typedef AgentLesson = ({String when, String title, String location});
typedef AgentOverview = ({String greeting, String summary, AgentLesson? next});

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
            : '明天${weekday(tomorrow)}没有课',
    next: next == null
        ? null
        : (
            when: '${weekday(next.startAt)} ${clock(next.startAt)}',
            title: next.title,
            location: next.location
          )
  );
}

AgentOverview scheduleOverview(CourseScheduleProvider schedule) {
  final now = DateTime.now();
  final available = hasAgentSchedule(schedule);
  if (available && schedule.usesProviderPeriodLayout) {
    return (
      greeting: overview(now, null).greeting,
      summary: '请按教务节次查看课表',
      next: null
    );
  }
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
      {super.key,
      required this.data,
      required this.onSelect,
      this.openDraft,
      this.pickNotice,
      this.temporary = false,
      this.showPrompts = true});
  final AgentOverview data;
  final ValueChanged<String>? onSelect;
  final VoidCallback? openDraft;

  /// 选一张考试通知截图，接口不支持导入时不显示。
  final VoidCallback? pickNotice;
  final bool temporary;

  /// 菜单打开时收起推荐问题，避免压在菜单底下。
  final bool showPrompts;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    Widget row(AgentIcons icon, String text, VoidCallback? tap,
            {bool plain = false}) =>
        AiPressable(
            onTap: tap,
            child: Opacity(
                opacity: tap == null && !plain ? .5 : 1,
                child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 45),
                    child: Row(children: [
                      AgentIcon(icon,
                          color: t.textPrimary.withValues(alpha: .8)),
                      const SizedBox(width: 15),
                      Expanded(
                          child: Text(text,
                              style: TextStyle(
                                  fontSize: 16.5,
                                  height: 1.35,
                                  color: t.textPrimary)))
                    ]))));
    final ask = onSelect;
    final next = data.next;
    final small = TextStyle(fontSize: 13, height: 1.5, color: t.textSecondary);
    final list = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (temporary)
            for (final (icon, text) in const [
              (AgentIcons.clock, '不存进对话列表'),
              (AgentIcons.bookmark, '不使用也不新增记忆'),
              (AgentIcons.search, '只查询，不会替你添加任何内容')
            ])
              row(icon, text, null, plain: true)
          else ...[
            for (final (icon, text, prompt) in const [
              (AgentIcons.clock, '明天什么时候有空', '明天什么时候有空？'),
              (AgentIcons.bell, '最新的校园通知', '帮我查一下最新校园通知'),
              (AgentIcons.trophy, '能报名的竞赛', '最近有哪些竞赛可以报名？')
            ])
              row(icon, text, ask == null ? null : () => ask(prompt)),
            if (pickNotice != null)
              row(AgentIcons.image, '识别考试通知截图', pickNotice),
            if (openDraft != null)
              row(AgentIcons.pencil, '继续编辑二手帖草稿', openDraft)
          ]
        ]);
    final hero = Column(mainAxisSize: MainAxisSize.min, children: [
      Text(temporary ? '这次聊天不留记录' : '${data.greeting}，${data.summary}',
          textAlign: TextAlign.center,
          style: TextStyle(
              fontSize: 24,
              height: 1.35,
              fontWeight: FontWeight.w600,
              color: t.textPrimary)),
      const SizedBox(height: 14),
      if (temporary)
        Text('仍会调用模型，使用内置 AI 时计入今日次数。',
            textAlign: TextAlign.center, style: small)
      else if (next != null)
        Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
            decoration: BoxDecoration(
                color: t.textPrimary.withValues(alpha: .07),
                borderRadius: BorderRadius.circular(16)),
            child: Text.rich(
                TextSpan(text: '下一节  ', children: [
                  TextSpan(
                      text: [next.when, next.title, next.location]
                          .where((s) => s.isNotEmpty)
                          .join(' '),
                      style: TextStyle(
                          fontWeight: FontWeight.w600, color: t.textPrimary))
                ]),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: small)),
    ]);
    return LayoutBuilder(builder: (context, box) {
      final inset = MediaQuery.paddingOf(context);
      final space =
          (box.maxHeight - inset.vertical).clamp(0.0, double.infinity);
      return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(24, inset.top, 24, inset.bottom),
          child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: space),
              child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 16),
                    hero,
                    // 键盘占去大半屏时只留问候。
                    if (space < 380)
                      const SizedBox(height: 16)
                    else
                      Visibility(
                          visible: showPrompts,
                          maintainState: true,
                          maintainAnimation: true,
                          maintainSize: true,
                          child: Padding(
                              padding: const EdgeInsets.only(top: 20),
                              child: list))
                  ])));
    });
  }
}
