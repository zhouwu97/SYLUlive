import 'dart:async';

import 'package:flutter/material.dart';
import '../../theme/app_theme_tokens.dart';
import '../../theme/app_motion.dart';
import 'agent_motion.dart';
import 'agent_consent.dart';
import 'agent_icon.dart';
import 'agent_memory.dart';
import 'agent_skills.dart';
import 'agent_turn.dart';

String _elapsed(Duration time) {
  final ms = time.inMilliseconds;
  return ms < 100 ? '$ms 毫秒' : '${(ms / 1000).toStringAsFixed(1)} 秒';
}

AgentIcons _icon(String name) => switch (name) {
      'get_schedule' || loadSkillName => AgentIcons.book,
      'get_personal_calendar' ||
      'get_campus_calendar' ||
      'propose_calendar_event' ||
      'propose_study_plan' =>
        AgentIcons.calendar,
      'find_free_slots' => AgentIcons.clock,
      'get_grades' ||
      'get_erke' ||
      'file_table' ||
      'file_stats' ||
      'calculate_academics' ||
      'check_graduation_requirements' =>
        AgentIcons.chart,
      'get_exams' || 'propose_exam_import' => AgentIcons.exam,
      'search_campus_notices' || 'propose_reminder' => AgentIcons.bell,
      'search_competitions' => AgentIcons.trophy,
      recallName => AgentIcons.bookmark,
      _ => AgentIcons.search
    };

/// 收起后的一行：做了什么、用了多久。
String _summary(AgentTurn turn) {
  final labels = {
    for (final s in turn.steps)
      if (s.success == true && !s.guide) s.label
  };
  final skipped = turn.steps.where((s) => s.skipped && !s.guide).length;
  final names = labels.isEmpty
      ? (skipped > 0 ? '未取得资料' : '思考')
      : labels.take(2).join('、');
  return '$names${labels.length > 2 ? '等 ${labels.length} 项' : ''}${skipped > 0 && labels.isNotEmpty ? ' · $skipped 项未查到' : ''} · ${_seconds(turn)} 秒';
}

int _seconds(AgentTurn turn) =>
    (turn.elapsed.inMilliseconds / 1000).round().clamp(1, 1 << 30);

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
  late final Timer clock;

  @override
  void initState() {
    super.initState();
    clock = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (widget.turn.done) return timer.cancel();
      setState(() {});
    });
  }

  @override
  void dispose() {
    clock.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final turn = widget.turn;
    final pending = !turn.done && turn.answer.isEmpty;
    final request = turn.access.pending;
    final step = turn.steps.lastOrNull;
    final failed = turn.steps.where((s) => s.failed).length;
    final incomplete = turn.steps.any((s) => s.skipped && !s.guide);
    final details = step != null || turn.thoughts.isNotEmpty;
    final waiting = turn.pendingReceipt != null;
    final expanded = manual ?? (pending && !waiting);
    final style = TextStyle(
        fontSize: 14,
        height: 1.45,
        fontWeight: FontWeight.w500,
        color: t.textSecondary);
    final still = MediaQuery.disableAnimationsOf(context);
    final duration = AppMotion.duration(context, AppMotion.overlay);
    if (turn.memoryAsk case final ask? when !ask.isCompleted) {
      return MemoryConsentCard((value) => ask.complete(value));
    }
    if (request != null) return ConsentCard(request);
    final spinning = pending && !waiting;
    final entries = expanded ? _timeline(turn) : const <_Entry>[];
    final process =
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (pending || details || waiting)
        Align(
            alignment: Alignment.centerLeft,
            child: AiPressable(
                onTap:
                    details ? () => setState(() => manual = !expanded) : null,
                child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 36),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      SizedBox(
                          width: 18,
                          child: AgentIcon(
                              spinning
                                  ? AgentIcons.star
                                  : waiting
                                      ? AgentIcons.clock
                                      : failed > 0 || incomplete
                                          ? AgentIcons.alert
                                          : AgentIcons.done,
                              size: 17,
                              color: spinning
                                  ? t.primary
                                  : waiting || incomplete
                                      ? t.warning
                                      : failed > 0
                                          ? t.error
                                          : t.textSecondary)),
                      const SizedBox(width: 7),
                      Flexible(
                          child: spinning
                              ? _Shimmer(
                                  enabled: !still,
                                  child: Text(
                                      '${turn.waitMessage ?? (step == null || step.success == true && step.name == loadSkillName ? '正在思考' : step.success == null ? '正在${step.label}' : '正在整理结果')} · ${_seconds(turn)} 秒',
                                      style: style))
                              : Text.rich(TextSpan(
                                  text: waiting ? '等你确认' : _summary(turn),
                                  style: waiting
                                      ? style.copyWith(color: t.warning)
                                      : style,
                                  children: [
                                      if (failed > 0)
                                        TextSpan(
                                            text: ' · $failed 项失败',
                                            style: TextStyle(color: t.error))
                                    ]))),
                      if (details) ...[
                        const SizedBox(width: 4),
                        AnimatedRotation(
                            duration: duration,
                            turns: expanded ? .5 : 0,
                            curve: Curves.easeOutCubic,
                            child: AgentIcon(AgentIcons.down,
                                size: 16, color: t.textSecondary))
                      ]
                    ])))),
      AnimatedSize(
          duration: duration,
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (turn.access.decision != null &&
                (turn.access.denied || pending || expanded))
              Text(turn.access.decision!, style: style),
            if (expanded) ...[
              for (final (:thought, :step) in entries)
                _StepRow(
                    thought: thought,
                    step: step,
                    live: pending &&
                        thought != null &&
                        thought == turn.thoughts[turn.round]),
              if (turn.cards.containsKey('find_free_slots'))
                Text(
                    turn.missing['find_free_slots']?.contains('考试安排') == true
                        ? '考试安排未同步，计算时未计入考试。'
                        : '空闲时间依据课表、考试安排和个人日历计算。',
                    style: style)
            ]
          ])),
    ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (pending || details || waiting || turn.access.decision != null)
        process,
      if (!pending || waiting) ...[
        if (details) const SizedBox(height: 4),
        widget.answer,
      ],
    ]);
  }
}

/// 一步一行：做了什么、查了什么、结果，点开看全文。
class _StepRow extends StatefulWidget {
  const _StepRow(
      {required this.thought, required this.step, required this.live});
  final String? thought;
  final AgentStep? step;
  final bool live;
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
    final full = open || widget.live;
    return AiPressable(
        onTap: running ? null : () => setState(() => open = !open),
        child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 38),
            child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(children: [
                        SizedBox(
                            width: 18,
                            child: AgentIcon(
                                step == null
                                    ? AgentIcons.star
                                    : _icon(step.name),
                                size: 17,
                                color: running ? t.primary : t.textSecondary)),
                        const SizedBox(width: 11),
                        Text(step?.label ?? '思考',
                            style: TextStyle(
                                fontSize: 14.5,
                                height: 1.5,
                                color: t.textPrimary)),
                        const SizedBox(width: 12),
                        Expanded(
                            child: Text(
                                step?.detail ??
                                    (full
                                        ? ''
                                        : note.replaceAll(RegExp(r'\s+'), ' ')),
                                maxLines: open ? 4 : 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.end,
                                style: step?.failed == true
                                    ? soft.copyWith(color: t.error)
                                    : soft))
                      ]),
                      if (full)
                        Padding(
                            padding: const EdgeInsets.only(left: 29, top: 2),
                            child: Text(
                                [
                                  if (note.isNotEmpty) note,
                                  if (step != null &&
                                      !step.guide &&
                                      !step.saved)
                                    '用时 ${_elapsed(step.watch.elapsed)}'
                                ].join('\n'),
                                maxLines: open ? null : 3,
                                overflow: open ? null : TextOverflow.ellipsis,
                                style: soft))
                    ]))));
  }
}

/// 等待时一道高光从左扫到右。
class _Shimmer extends StatefulWidget {
  const _Shimmer({required this.enabled, required this.child});
  final bool enabled;
  final Widget child;
  @override
  State<_Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<_Shimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController sweep;

  @override
  void initState() {
    super.initState();
    sweep = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1600));
    if (widget.enabled) sweep.repeat();
  }

  @override
  void dispose() {
    sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final t = AppThemeTokens.of(context);
    return AnimatedBuilder(
        animation: sweep,
        child: widget.child,
        builder: (_, child) => ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (rect) => LinearGradient(
                    begin: Alignment(sweep.value * 4 - 2.5, 0),
                    end: Alignment(sweep.value * 4 - 1.5, 0),
                    colors: [t.textSecondary, t.textPrimary, t.textSecondary])
                .createShader(rect),
            child: child));
  }
}
