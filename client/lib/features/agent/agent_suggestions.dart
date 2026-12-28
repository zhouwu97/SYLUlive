import 'package:flutter/material.dart' show VoidCallback;

import '../../platform/app_platform.dart';
import 'agent_icon.dart';

typedef WelcomePrompt = ({AgentIcons icon, String label, VoidCallback choose});

int _period(DateTime at) => switch (at.hour) {
      >= 5 && < 11 => 0,
      >= 11 && < 14 => 1,
      >= 14 && < 18 => 2,
      _ => 3,
    };

/// 只按本账号已有历史里的成功工具名计分。时间戳属于整段对话，
/// 因此只有最后一轮获得同时段加分，重试或同轮重复调用只计一次。
Map<String, int> _usage(DateTime now, Iterable<Map> chats) {
  final scores = <String, int>{};
  for (final chat in chats) {
    final at = DateTime.tryParse(chat['at']?.toString() ?? '')?.toLocal();
    final turns = chat['turns'];
    if (at == null || at.isAfter(now) || turns is! List) continue;
    final days = now.difference(at).inDays;
    if (days >= 28) continue;
    for (final (index, turn) in turns.reversed.take(6).indexed) {
      if (turn case {'steps': List steps}) {
        final used = <String>{
          for (final step in steps)
            if (step case {'ok': true, 'name': String name}
                when step['skipped'] != true)
              name,
        };
        final recency = days < 3
            ? 5
            : days < 10
                ? 3
                : 1;
        final sameTime = index == 0 && _period(at) == _period(now);
        for (final name in used) {
          scores[name] =
              ((scores[name] ?? 0) + recency + (sameTime ? 2 : 0)).clamp(0, 12);
        }
      }
    }
  }
  return scores;
}

/// 先过滤本次能用的入口。同类只占一个推荐位，其余留在更多问题里。
({List<WelcomePrompt> visible, List<WelcomePrompt> more}) welcomePrompts({
  required DateTime now,
  required int? today,
  required int? tomorrow,
  required Iterable<Map> chats,
  required Map<String, String>? tools,
  required void Function(String)? fill,
  required String erkeQuestion,
  required bool compact,
  VoidCallback? pickNotice,
  VoidCallback? openDraft,
}) {
  final usage = _usage(now, chats);
  final options =
      <({int score, int order, String group, WelcomePrompt item})>[];
  void add(String name, AgentIcons icon, String label, int score,
      {String? prompt, String? group, VoidCallback? action}) {
    if (action == null &&
        (fill == null || !(tools?.containsKey(name) ?? true))) {
      return;
    }
    options.add((
      score: score + (usage[name] ?? 0),
      order: options.length,
      group: group ?? name,
      item: (
        icon: icon,
        label: label,
        choose: action ?? () => fill!(prompt ?? label)
      ),
    ));
  }

  final hour = now.hour;
  final weekend = now.weekday >= DateTime.saturday;
  final morning = hour >= 5 && hour < 11;
  final evening = hour >= 18;
  final lunch = hour >= 11 && hour < 14;
  final dinner = hour >= 17 && hour < 20;
  if (openDraft != null) {
    add('draft', AgentIcons.pencil, '继续编辑二手帖草稿', 10, action: openDraft);
  }
  if (today != null && tomorrow != null) {
    if (today > 0 || tomorrow > 0) {
      final day = today > 0 ? '今天' : '明天';
      add('get_schedule', AgentIcons.calendar, '$day的课都在哪儿上？',
          today > 0 && morning ? 17 : 9,
          group: 'schedule', prompt: '帮我按课表列出$day的上课时间和教室。');
    }
    final planTomorrow = hour >= 17;
    add(
        'find_free_slots',
        AgentIcons.clock,
        planTomorrow ? '明天什么时候有空？' : '今天何时能自习？',
        planTomorrow || today > 0 ? 14 : 8,
        group: 'schedule',
        prompt: planTomorrow ? '明天什么时候有空？' : '今天从现在起有哪些至少 45 分钟的空档可以自习？');
  }
  add(
      'search_canteens',
      AgentIcons.search,
      lunch
          ? '午饭去哪个食堂吃？'
          : dinner
              ? '晚饭去哪个食堂吃？'
              : '哪个食堂评价好？',
      lunch || dinner ? 18 : 2,
      prompt: '帮我查查学校的食堂，按评价和位置推荐两家，注明营业状态。');
  add('search_campus_notices', AgentIcons.bell, '最近有哪些校园通知？',
      morning && !weekend ? 12 : 7,
      prompt: '帮我查一下最新校园通知');
  add('get_erke', AgentIcons.chart, '二课还差多少学分？', 8, prompt: erkeQuestion);
  add('search_competitions', AgentIcons.trophy, '哪些竞赛还能报名？', weekend ? 10 : 5,
      prompt: '最近有哪些竞赛可以报名？');
  add('get_campus_calendar', AgentIcons.calendar, '下次放假是哪天？',
      now.weekday == DateTime.friday ? 9 : 4);
  add('get_laundry_status', AgentIcons.search, '洗衣机有空闲反馈吗？',
      weekend || hour >= 17 && hour < 21 ? 12 : 3,
      group: 'dorm', prompt: '本楼哪些洗衣机最近有空闲反馈？请注明时间和机位。');
  final ios = AppPlatforms.current.isIOS;
  add('get_dryer_status', AgentIcons.star, ios ? '在哪儿扫码吹头发？' : '吹风机怎么收费？',
      evening ? 11 : 2,
      group: 'dorm',
      prompt: ios ? '在 iPhone 上怎么扫码查看吹风机价格？' : '我想扫码查吹风机的可用机位和价格。');
  add('get_water_status', AgentIcons.search, ios ? '热水机怎么用？' : '热水机在哪儿？',
      evening ? 9 : 3,
      group: 'dorm', prompt: ios ? '宿舍热水机怎么使用？' : '本楼的热水机在哪里？怎么使用？');
  if (pickNotice != null) {
    add('propose_exam_import', AgentIcons.image, '识别考试通知截图', 2,
        action: pickNotice);
  }
  options.sort((a, b) => b.score == a.score
      ? a.order.compareTo(b.order)
      : b.score.compareTo(a.score));
  final visible = <WelcomePrompt>[], more = <WelcomePrompt>[];
  final groups = <String>{};
  for (final option in options) {
    final limit = compact || option.score < 8 ? 2 : 3;
    final show = visible.length < limit && groups.add(option.group);
    (show ? visible : more).add(option.item);
  }
  return (visible: visible, more: more);
}
