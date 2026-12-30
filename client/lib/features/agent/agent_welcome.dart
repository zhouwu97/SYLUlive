import 'package:flutter/material.dart';
import '../../models/campus_timeline.dart';
import '../../providers/course_schedule_provider.dart';
import '../../services/unified_timeline_service.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_action_sheet.dart';
import 'agent_icon.dart';
import 'agent_motion.dart';
import 'agent_suggestions.dart';
import 'agent_tools.dart';
import 'agent_turn.dart';
import 'figure/figure_view.dart';
import '../../widgets/app_bottom_sheet.dart';

Future<bool?> previewAgentChart(BuildContext context, {required bool canAsk}) =>
    showAppModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      glass: false,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(
                    child: Text('体验图解',
                        style: Theme.of(ctx).textTheme.titleLarge)),
                IconButton(
                    tooltip: '关闭示例',
                    onPressed: () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close_rounded))
              ]),
              const Text('这是本机示例，不读取个人资料，也不消耗提问次数。点柱子看读数，或切换到表格。'),
              const SizedBox(height: 12),
              const FigureView('''<card title="二课学分 · 示例数据">
<chart type="bar" labels={["志愿服务","文体活动","思想成长"]} series={[{label:"已修",values:[1,3,2]},{label:"要求",values:[3,3,2]}]} unit="学分"/>
</card>'''),
              if (canAsk) ...[
                const Text('想查看自己的学分？填入问题后可修改，发送时按现有授权查询。'),
                const SizedBox(height: 12),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('填入二课问题')),
              ],
            ],
          ),
        ),
      ),
    );

const erkeChartQuestion = '二课各项学分还差多少？用柱状图对比已修学分和要求。';

typedef AgentLesson = ({String when, String title, String location});
typedef AgentOverview = ({
  String greeting,
  String summary,
  AgentLesson? next,
  DateTime now,
  int? today,
  int? tomorrow,
});

AgentOverview overview(DateTime now, List<CampusTimelineItem>? courses) {
  final greeting = switch (now.hour) {
    >= 5 && < 11 => '早上好',
    >= 11 && < 14 => '中午好',
    >= 14 && < 18 => '下午好',
    _ => '晚上好'
  };
  if (courses == null) {
    return (
      greeting: greeting,
      summary: '课表还没同步',
      next: null,
      now: now,
      today: null,
      tomorrow: null
    );
  }
  final future = courses.where((e) => e.startAt.isAfter(now));
  final next = future.firstOrNull;
  final tomorrow = DateUtils.addDaysToDate(now, 1);
  final today = future.where((e) => e.startAt.isBefore(tomorrow)).length;
  final count =
      future.where((e) => DateUtils.isSameDay(e.startAt, tomorrow)).length;
  return (
    now: now,
    today: today,
    tomorrow: count,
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
      now: now,
      today: null,
      tomorrow: null,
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
      this.tools,
      this.recentChats = const [],
      this.preview,
      this.study,
      this.visual = true,
      this.openDraft,
      this.pickNotice,
      this.temporary = false,
      this.showPrompts = true});
  final AgentOverview data;
  final ValueChanged<String>? onSelect;
  final Map<String, String>? tools;
  final Iterable<Map> recentChats;
  final VoidCallback? preview;
  final VoidCallback? study;
  final bool visual;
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
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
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
                        ])))));
    final next = data.next;
    final small = TextStyle(fontSize: 13, height: 1.5, color: t.textSecondary);
    Widget prompts(double space) {
      if (temporary) {
        return Column(children: [
          for (final (icon, text) in const [
            (AgentIcons.clock, '不存进对话列表'),
            (AgentIcons.bookmark, '不使用也不新增记忆'),
            (AgentIcons.search, '只查询，不会替你添加任何内容')
          ])
            row(icon, text, null, plain: true)
        ]);
      }
      final choices = welcomePrompts(
          now: data.now,
          today: data.today,
          tomorrow: data.tomorrow,
          chats: recentChats,
          tools: tools,
          fill: onSelect,
          compact:
              space < 520 || MediaQuery.textScalerOf(context).scale(16) > 20,
          erkeQuestion: visual ? erkeChartQuestion : '二课各项学分还差多少？',
          pickNotice: pickNotice,
          openDraft: openDraft);
      if (choices.visible.isEmpty) return const SizedBox.shrink();
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (choices.more.isNotEmpty)
          Row(children: [
            Expanded(child: Text('可以这样问', style: small)),
            TextButton(
              onPressed: () async {
                final chosen = await showAppActionSheet<WelcomePrompt>(
                    context: context,
                    title: '更多问题',
                    actions: [
                      for (final item in choices.more)
                        AppSheetAction(item, item.label),
                    ]);
                if (context.mounted) chosen?.choose();
              },
              child: const Text('更多问题'),
            ),
          ]),
        for (final item in choices.visible)
          row(item.icon, item.label, item.choose),
      ]);
    }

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
      Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
        if (study != null)
          TextButton.icon(
              onPressed: study,
              icon: const Icon(Icons.school_outlined),
              label: const Text('互动复习')),
        if (preview != null)
          TextButton.icon(
            onPressed: preview,
            icon: const Icon(Icons.bar_chart_rounded),
            label: Text(visual ? '体验图解' : '可视化已关闭 · 去设置'),
          ),
      ]),
    ]);
    return LayoutBuilder(builder: (context, box) {
      final inset = MediaQuery.paddingOf(context);
      final space =
          (box.maxHeight - inset.vertical).clamp(0.0, double.infinity);
      if (space < 150) return const SizedBox.shrink();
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
                    // Scaffold 已从正文的 MediaQuery 中扣除键盘高度。
                    if (View.of(context).viewInsets.bottom > 0)
                      const SizedBox(height: 16)
                    else
                      Visibility(
                          visible: showPrompts,
                          maintainState: true,
                          maintainAnimation: true,
                          maintainSize: true,
                          child: Padding(
                              padding: const EdgeInsets.only(top: 20),
                              child: prompts(space)))
                  ])));
    });
  }
}
