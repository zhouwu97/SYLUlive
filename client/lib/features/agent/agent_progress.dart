import 'package:flutter/material.dart';
import '../../theme/app_theme_tokens.dart';
import 'agent_surface.dart';
import 'agent_motion.dart';
import 'agent_consent.dart';
import 'agent_turn.dart';

String _elapsed(Stopwatch watch, {bool compact = false}) {
  final ms = watch.elapsedMilliseconds;
  return compact && ms < 100 ? '${ms}ms' : '${(ms / 1000).toStringAsFixed(1)}s';
}

IconData _icon(String name) => switch (name) {
      'get_schedule' => Icons.book_outlined,
      'get_personal_calendar' ||
      'get_campus_calendar' =>
        Icons.calendar_today_outlined,
      'find_free_slots' || 'calculate_academics' => Icons.calculate_outlined,
      'get_exams' => Icons.assignment_outlined,
      'search_competitions' => Icons.emoji_events_outlined,
      _ => Icons.search_rounded
    };

class AgentProgress extends StatefulWidget {
  const AgentProgress(this.turn, {super.key, required this.answer});
  final AgentTurn turn;
  final Widget answer;
  @override
  State<AgentProgress> createState() => _AgentProgressState();
}

class _AgentProgressState extends State<AgentProgress> {
  bool? manual;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final turn = widget.turn;
    final wall = AgentStyle.wall(context);
    final pending = !turn.done && turn.answer.isEmpty;
    final request = turn.access.pending;
    final step = turn.steps.lastOrNull;
    final checked = turn.steps.where((s) => s.success == true).length;
    final details = step != null || turn.thoughts.isNotEmpty;
    final expanded = manual ?? pending;
    final style = TextStyle(fontSize: 13, color: t.textSecondary);
    final still = MediaQuery.disableAnimationsOf(context);
    final duration = still ? Duration.zero : const Duration(milliseconds: 240);
    final content =
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (request != null) ...[
        Row(children: [
          SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(
                  value: still ? .65 : null,
                  strokeWidth: 2.2,
                  backgroundColor: t.divider,
                  color: t.primary)),
          const SizedBox(width: 10),
          Expanded(
              child: Text('读取${request.data.$1}${wall ? '' : ' · 等待你的允许'}',
                  style: wall
                      ? TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: t.textPrimary)
                      : style)),
          if (wall) Text('等待你的允许', style: style)
        ]),
        if (wall)
          Divider(height: 32, color: t.divider)
        else
          const SizedBox(height: 18),
        ConsentCard(request)
      ] else ...[
        if (pending || details)
          Align(
              alignment: Alignment.centerLeft,
              child: AiPressable(
                  onTap:
                      details ? () => setState(() => manual = !expanded) : null,
                  child: Container(
                      padding: EdgeInsets.symmetric(
                          horizontal: wall ? 8 : 4, vertical: 4),
                      decoration: BoxDecoration(
                          color: wall ? t.surfaceMuted : null,
                          borderRadius: BorderRadius.circular(16)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (pending)
                          Flexible(
                              child: AiShimmerLabel(
                                  step == null
                                      ? '正在思考'
                                      : step.success == null
                                          ? '正在${step.label}'
                                          : '正在整理结果',
                                  size: 14))
                        else ...[
                          Icon(Icons.check_rounded, color: t.primary, size: 17),
                          const SizedBox(width: 6),
                          Text(
                              '${checked == 0 ? '回答过程' : '已查 $checked 项'} · ${_elapsed(turn.watch)}',
                              style: style)
                        ],
                        if (details) ...[
                          const SizedBox(width: 10),
                          AnimatedRotation(
                              duration: duration,
                              turns: expanded ? .5 : 0,
                              curve: Curves.easeOutCubic,
                              child: Icon(Icons.keyboard_arrow_down_rounded,
                                  size: 16, color: t.textSecondary))
                        ]
                      ])))),
        AnimatedSize(
            duration: duration,
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (turn.access.decision != null &&
                      (turn.access.denied || pending || expanded))
                    Text(turn.access.decision!, style: style),
                  if (expanded) ...[
                    for (final step in turn.steps)
                      Container(
                          constraints: const BoxConstraints(minHeight: 36),
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(children: [
                            if (step.success == null)
                              SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                      value: still ? .65 : null,
                                      color: t.primary,
                                      strokeWidth: 2))
                            else
                              TweenAnimationBuilder<double>(
                                  duration: duration,
                                  curve: Curves.easeOutBack,
                                  tween: Tween(begin: 0, end: 1),
                                  builder: (_, v, child) =>
                                      Transform.scale(scale: v, child: child),
                                  child: Icon(
                                      step.success!
                                          ? Icons.check_rounded
                                          : Icons.close,
                                      size: 18,
                                      color:
                                          step.success! ? t.primary : t.error)),
                            const SizedBox(width: 8),
                            Icon(_icon(step.name),
                                size: 16, color: t.textSecondary),
                            const SizedBox(width: 8),
                            Expanded(
                                child: Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    spacing: 6,
                                    children: [
                                  Text(step.label,
                                      style: TextStyle(
                                          fontSize: 14, color: t.textPrimary)),
                                  Text(
                                      step.success == null
                                          ? '进行中'
                                          : '${step.detail} · ${_elapsed(step.watch, compact: true)}',
                                      style: style)
                                ]))
                          ])),
                    for (final thought in turn.thoughts.values)
                      Text(thought, style: style),
                    if (turn.cards.containsKey('find_free_slots'))
                      Text(
                          turn.missing['find_free_slots']?.contains('考试安排') ==
                                  true
                              ? '考试安排未同步，计算时未计入考试。'
                              : '空闲时间依据课表、考试安排和个人日历计算。',
                          style: style)
                  ]
                ])),
        if (!pending) ...[
          if (details) const SizedBox(height: 14),
          widget.answer
        ]
      ]
    ]);
    return wall
        ? AgentGlass(
            child: Padding(padding: const EdgeInsets.all(14), child: content))
        : content;
  }
}
