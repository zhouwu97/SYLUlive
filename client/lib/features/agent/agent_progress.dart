import 'dart:async';

import 'package:flutter/material.dart';
import '../../theme/app_theme_tokens.dart';
import '../../theme/app_motion.dart';
import 'agent_motion.dart';
import 'agent_consent.dart';
import 'agent_icon.dart';
import 'agent_memory.dart';
import 'agent_skills.dart';
import 'agent_tools.dart' show agentToolNames, isAgentRead;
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

String _label(AgentStep step) => switch (step.name) {
      'read_file' || 'search_file' => '查阅附件',
      _ => step.label,
    };

// 只看已交付状态与工具类型，不从回答文字推测成败。写操作始终保留失败提示。
bool _reportFailure(AgentTurn turn, AgentStep step) =>
    step.failed &&
    (turn.done && (turn.error != null || turn.answer.trim().isEmpty) ||
        !isAgentRead(step.name) && agentToolNames.contains(step.name));

/// 收起后的一行：做了什么、用了多久。
String _summary(AgentTurn turn) {
  final labels = {
    for (final s in turn.steps)
      if (!s.guide && (s.success == true || _reportFailure(turn, s))) _label(s)
  };
  final skipped = turn.steps.where((s) => s.skipped && !s.guide).length;
  final names = labels.isEmpty
      ? (skipped > 0 ? '未取得资料' : '思考')
      : labels.take(2).join('、');
  return '$names${labels.length > 2 ? '等 ${labels.length} 项' : ''}${skipped > 0 && labels.isNotEmpty ? ' · $skipped 项未查到' : ''} · ${_seconds(turn)} 秒';
}

int _seconds(AgentTurn turn) =>
    (turn.elapsed.inMilliseconds / 1000).round().clamp(1, 1 << 30);

class _Entry {
  final thoughts = <String>[];
  final steps = <AgentStep>[];
  int get count => steps.length + thoughts.length;

  String get title {
    final pages = {
      for (final step in steps)
        if (step.success != false) ...step.displayPages
    }.toList()
      ..sort();
    return [
      steps.isEmpty ? '思考' : _label(steps.first),
      if (pages.isNotEmpty)
        _pages(pages)
      else if (count > 1)
        '$count 次'
      else if (steps.firstOrNull?.fileOverview == true)
        '概览',
    ].join(' · ');
  }
}

/// 同一行动保留首次出现的位置，后续轮次只更新这一行。原始记录不动。
List<_Entry> _timeline(AgentTurn turn) {
  final rounds = {
    ...turn.thoughts.keys,
    for (final step in turn.steps) step.round
  }.toList()
    ..sort();
  final groups = <String?, _Entry>{};
  for (final round in rounds) {
    if (turn.thoughts[round] case final text?) {
      groups.putIfAbsent(null, _Entry.new).thoughts.add(text);
    }
    for (final step in turn.steps.where((s) => s.round == round)) {
      groups.putIfAbsent(_label(step), _Entry.new).steps.add(step);
    }
  }
  return groups.values.toList();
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
    final failed = turn.steps.where((s) => _reportFailure(turn, s)).length;
    final incomplete = turn.steps.any((s) => s.skipped && !s.guide);
    final entries = _timeline(turn);
    final details = entries.isNotEmpty;
    final single = entries.singleOrNull;
    final waiting = turn.pendingReceipt != null;
    final expanded = manual ?? (pending && !waiting && single == null);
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
    final heading = single == null
        ? null
        : '${spinning ? turn.waitMessage ?? single.title : single.title} · ${_seconds(turn)} 秒';
    final status = single?.steps.singleOrNull;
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
                                      heading ??
                                          '${turn.waitMessage ?? (step == null || step.success == true && step.name == loadSkillName ? '正在思考' : step.success == null ? '正在${_label(step)}' : '正在整理结果')} · ${_seconds(turn)} 秒',
                                      maxLines: single == null ? null : 1,
                                      overflow: single == null
                                          ? null
                                          : TextOverflow.ellipsis,
                                      style: style))
                              : Text.rich(
                                  TextSpan(
                                      text: waiting
                                          ? '等你确认'
                                          : heading ?? _summary(turn),
                                      style: waiting
                                          ? style.copyWith(color: t.warning)
                                          : style,
                                      children: [
                                        if (failed > 0)
                                          TextSpan(
                                              text: ' · $failed 项失败',
                                              style: TextStyle(color: t.error))
                                      ]),
                                  maxLines:
                                      single == null || failed > 0 ? null : 1,
                                  overflow: single == null || failed > 0
                                      ? null
                                      : TextOverflow.ellipsis)),
                      if (status != null &&
                          (status.skipped ||
                              spinning &&
                                  status.success == null &&
                                  status.displayPages.isEmpty)) ...[
                        const SizedBox(width: 8),
                        Flexible(
                            child: Text(status.detail,
                                style: style,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis)),
                      ],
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
              if (single != null)
                _details(context, turn, single)
              else
                for (final entry in entries)
                  _StepRow(
                      key: ObjectKey(entry.steps.firstOrNull ?? turn),
                      entry: entry,
                      turn: turn),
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

String _pages(Iterable<int> pages) => '第 ${pages.join('、')} 页';

String _detail(AgentStep step) => [
      step.label,
      if (step.fileOverview) '概览',
      if (step.displayPages.isNotEmpty) _pages(step.displayPages),
      if (step.query.isNotEmpty) step.query,
      if (step.detail.isNotEmpty) step.detail,
      if (step.source.isNotEmpty) step.source,
      if (!step.guide && !step.saved) '用时 ${_elapsed(step.watch.elapsed)}'
    ].join(' · ');

Widget _details(BuildContext context, AgentTurn turn, _Entry entry) {
  final t = AppThemeTokens.of(context);
  final soft = TextStyle(fontSize: 13, height: 1.5, color: t.textSecondary);
  return Padding(
      padding: const EdgeInsets.only(left: 29, top: 2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final text in entry.thoughts) Text(text, style: soft),
        for (final (i, step) in entry.steps.indexed)
          Text(entry.count == 1 ? _detail(step) : '${i + 1}. ${_detail(step)}',
              style: _reportFailure(turn, step)
                  ? soft.copyWith(color: t.error)
                  : soft),
      ]));
}

/// 每种操作一行，点开后按原顺序查看每次调用。
class _StepRow extends StatefulWidget {
  const _StepRow({super.key, required this.entry, required this.turn});
  final _Entry entry;
  final AgentTurn turn;
  @override
  State<_StepRow> createState() => _StepRowState();
}

class _StepRowState extends State<_StepRow> {
  bool open = false;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final entry = widget.entry;
    final first = entry.steps.firstOrNull;
    final running = entry.steps.any((s) => s.success == null);
    final failed =
        entry.steps.where((s) => _reportFailure(widget.turn, s)).firstOrNull;
    final summary = failed?.detail ??
        switch (first) {
          _ when entry.count > 1 => '',
          null =>
            open ? '' : entry.thoughts.first.replaceAll(RegExp(r'\s+'), ' '),
          _ when first.displayPages.isNotEmpty && !first.failed => '',
          _ => first.failed ? '已尝试' : first.detail,
        };
    return AiPressable(
        onTap: () => setState(() => open = !open),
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
                                first == null
                                    ? AgentIcons.star
                                    : _icon(first.name),
                                size: 17,
                                color: running ? t.primary : t.textSecondary)),
                        const SizedBox(width: 11),
                        Expanded(
                            child: Text(entry.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 14.5,
                                    height: 1.5,
                                    color: t.textPrimary))),
                        if (summary.isNotEmpty) ...[
                          const SizedBox(width: 12),
                          Expanded(
                              child: Text(summary,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.end,
                                  style: TextStyle(
                                      fontSize: 13,
                                      height: 1.5,
                                      color: failed != null
                                          ? t.error
                                          : t.textSecondary)))
                        ]
                      ]),
                      if (open) _details(context, widget.turn, entry)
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
