import 'package:flutter/material.dart';
import '../../theme/app_theme_tokens.dart';
import 'agent_surface.dart';
import 'agent_motion.dart';
import 'agent_consent.dart';
import 'agent_memory.dart';
import 'agent_skills.dart';
import 'agent_turn.dart';

String _elapsed(Duration time, {bool compact = false}) {
  final ms = time.inMilliseconds;
  return compact && ms < 100 ? '${ms}ms' : '${(ms / 1000).toStringAsFixed(1)}s';
}

IconData _icon(String name) => switch (name) {
      'get_schedule' => Icons.book_outlined,
      'get_personal_calendar' ||
      'get_campus_calendar' =>
        Icons.calendar_today_outlined,
      'find_free_slots' || 'calculate_academics' => Icons.calculate_outlined,
      'get_exams' => Icons.assignment_outlined,
      loadSkillName => Icons.menu_book_rounded,
      recallName => Icons.bookmark_border_rounded,
      'search_competitions' => Icons.emoji_events_outlined,
      'search_policies' => Icons.gavel_rounded,
      _ => Icons.search_rounded
    };

typedef _Entry = ({String? thought, AgentStep? step});

/// 每轮先思考再查询，按实际先后排成一列。
List<_Entry> _timeline(AgentTurn turn) {
  final rounds = {
    ...turn.thoughts.keys,
    for (final step in turn.steps) step.round
  }.toList()
    ..sort();
  return [
    for (final round in rounds) ...[
      if (turn.thoughts[round] case final text?) (thought: text, step: null),
      for (final step in turn.steps)
        if (step.round == round) (thought: null, step: step)
    ]
  ];
}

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
    final checked =
        turn.steps.where((s) => s.success == true && !s.guide).length;
    final failed = turn.steps.where((s) => s.failed).length;
    final details = step != null || turn.thoughts.isNotEmpty;
    final expanded = manual ?? pending;
    final style = TextStyle(fontSize: 13, color: t.textSecondary);
    final still = MediaQuery.disableAnimationsOf(context);
    // AnimatedSize 的时长为零时会在布局途中再次要求布局而报错。
    final duration = Duration(milliseconds: still ? 1 : 240);
    final content =
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (turn.memoryAsk case final ask? when !ask.isCompleted)
        MemoryConsentCard((value) => ask.complete(value))
      else if (request != null) ...[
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
                                  step == null ||
                                          step.success == true &&
                                              step.name == loadSkillName
                                      ? '正在思考'
                                      : step.success == null
                                          ? '正在${step.label}'
                                          : '正在整理结果',
                                  size: 14))
                        else ...[
                          Icon(
                              failed > 0
                                  ? Icons.error_outline_rounded
                                  : Icons.check_rounded,
                              color: failed > 0 ? t.error : t.primary,
                              size: 17),
                          const SizedBox(width: 6),
                          Flexible(
                              child: Text.rich(TextSpan(
                                  text:
                                      '${checked == 0 ? '回答过程' : '已查 $checked 项'} · ${_elapsed(turn.elapsed)}',
                                  style: style,
                                  children: [
                                if (failed > 0)
                                  TextSpan(
                                      text: ' · $failed 项失败',
                                      style: TextStyle(color: t.error))
                              ])))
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
                    for (final (:thought, :step) in _timeline(turn))
                      _StepRow(
                          thought: thought,
                          step: step,
                          live: pending &&
                              thought != null &&
                              thought == turn.thoughts[turn.round],
                          still: still),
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

/// 一步一行：做了什么、查了什么、结果，点开看全文。
class _StepRow extends StatefulWidget {
  const _StepRow(
      {required this.thought,
      required this.step,
      required this.live,
      required this.still});
  final String? thought;
  final AgentStep? step;
  final bool live, still;
  @override
  State<_StepRow> createState() => _StepRowState();
}

class _StepRowState extends State<_StepRow> {
  bool open = false;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final step = widget.step;
    final soft = TextStyle(fontSize: 13, height: 1.5, color: t.textSecondary);
    final note = step == null
        ? widget.thought!
        : [step.query, step.source].where((v) => v.isNotEmpty).join(' · ');
    final running = step != null && step.success == null;
    // 图标与首行文字居中对齐，字号放大时一起变高。
    final line = MediaQuery.textScalerOf(context).scale(14) * 1.6;
    Widget lead(Widget child) => SizedBox(
        height: line < 24 ? 24 : line,
        child: Center(widthFactor: 1, child: child));
    return AiPressable(
        onTap: running ? null : () => setState(() => open = !open),
        child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              lead(Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                      color: t.surfaceMuted,
                      borderRadius: BorderRadius.circular(7)),
                  child: Icon(
                      step == null
                          ? Icons.auto_awesome_rounded
                          : _icon(step.name),
                      size: 15,
                      color: step == null ? t.primary : t.textSecondary))),
              const SizedBox(width: 10),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text.rich(
                        TextSpan(
                            text: step?.label ?? '思考',
                            style: TextStyle(
                                fontSize: 14,
                                height: 1.6,
                                fontWeight: FontWeight.w600,
                                color: t.textPrimary),
                            children: [
                              if (!open && note.isNotEmpty)
                                TextSpan(
                                    text: ' · $note',
                                    style: soft.copyWith(
                                        fontWeight: FontWeight.normal))
                            ]),
                        maxLines: widget.live ? 3 : 1,
                        overflow: TextOverflow.ellipsis),
                    if (open)
                      Text(
                          [
                            if (note.isNotEmpty) note,
                            if (step != null && !step.guide && !step.saved)
                              '用时 ${_elapsed(step.watch.elapsed, compact: true)}'
                          ].join('\n'),
                          style: soft)
                  ])),
              const SizedBox(width: 8),
              if (step == null)
                lead(Icon(
                    open
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: t.textTertiary))
              else ...[
                ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 170),
                    child: Text(step.detail,
                        maxLines: open ? 4 : 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: soft.copyWith(height: 1.75))),
                const SizedBox(width: 6),
                lead(SizedBox.square(
                    dimension: 18,
                    child: running
                        ? Padding(
                            padding: const EdgeInsets.all(2),
                            child: CircularProgressIndicator(
                                value: widget.still ? .65 : null,
                                color: t.primary,
                                strokeWidth: 2))
                        : Icon(
                            step.failed
                                ? Icons.close_rounded
                                : step.skipped
                                    ? Icons.remove_rounded
                                    : Icons.check_rounded,
                            size: 18,
                            color: step.failed
                                ? t.error
                                : step.skipped
                                    ? t.textTertiary
                                    : t.primary)))
              ]
            ])));
  }
}
