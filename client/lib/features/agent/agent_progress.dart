import 'dart:async';
import 'package:flutter/material.dart';
import '../../theme/app_theme_tokens.dart';
import 'agent_surface.dart';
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
  Timer? timer;
  @override
  void initState() {
    super.initState();
    if (!widget.turn.done) {
      timer = Timer.periodic(
          const Duration(milliseconds: 100), (_) => setState(() {}));
    }
  }

  @override
  void didUpdateWidget(AgentProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.turn.done) timer?.cancel();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final turn = widget.turn;
    final pending = !turn.done && turn.answer.isEmpty;
    final step = turn.steps.lastOrNull;
    final status = step == null
        ? '思考'
        : step.success == null
            ? step.label
            : '整理结果';
    final expanded = manual ?? pending;
    final details = turn.steps.isNotEmpty || turn.thoughts.isNotEmpty;
    final secondary = TextStyle(fontSize: 12, color: t.textSecondary);
    final heading = Row(mainAxisSize: MainAxisSize.min, children: [
      CircleAvatar(
          radius: pending ? 13 : 12,
          backgroundColor: t.primary,
          child:
              Icon(Icons.auto_awesome_rounded, color: t.onPrimary, size: 16)),
      const SizedBox(width: 8),
      Text('校园助手',
          style: TextStyle(
              fontSize: 13.5,
              color: t.textPrimary,
              fontWeight: FontWeight.w600))
    ]);
    final elapsed = _elapsed(turn.watch);
    final header = InkWell(
        onTap: details ? () => setState(() => manual = !expanded) : null,
        borderRadius: BorderRadius.circular(16),
        child: pending
            ? Row(children: [
                heading,
                const SizedBox(width: 6),
                Expanded(
                    child: Text('· 正在$status',
                        style: secondary.copyWith(fontSize: 13))),
                Text(elapsed, style: secondary)
              ])
            : Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: 8,
                children: [
                    heading,
                    Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                            color:
                                expanded ? t.primaryContainer : t.surfaceMuted,
                            borderRadius: BorderRadius.circular(16)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.check_rounded, size: 15, color: t.primary),
                          const SizedBox(width: 4),
                          Text(
                              [
                                if (turn.steps.isNotEmpty)
                                  '已查 ${turn.steps.length} 项'
                                else if (details)
                                  '回答过程',
                                elapsed
                              ].join(' · '),
                              style: secondary),
                          if (details)
                            Icon(
                                expanded
                                    ? Icons.keyboard_arrow_up
                                    : Icons.keyboard_arrow_down,
                                color: t.textSecondary,
                                size: 16)
                        ]))
                  ]));
    final panel = AgentGlass(
        child: Padding(
            padding: EdgeInsets.all(pending ? 16 : 14),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!pending) header,
                  if (expanded && details) ...[
                    if (!pending) const SizedBox(height: 10),
                    for (final step in turn.steps)
                      Container(
                          constraints: const BoxConstraints(minHeight: 36),
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(children: [
                            if (step.success == null)
                              SizedBox.square(
                                  dimension: 19,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2.4,
                                      color: t.primary,
                                      backgroundColor: t.divider))
                            else
                              CircleAvatar(
                                  radius: 10,
                                  backgroundColor: step.success!
                                      ? t.primaryContainer
                                      : t.error.withValues(alpha: .12),
                                  child: Icon(
                                      step.success!
                                          ? Icons.check_rounded
                                          : Icons.close,
                                      size: 15,
                                      color: step.success!
                                          ? t.onPrimaryContainer
                                          : t.error)),
                            const SizedBox(width: 10),
                            Icon(_icon(step.name),
                                size: 16, color: t.textSecondary),
                            const SizedBox(width: 8),
                            Expanded(
                                child: Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 6,
                                    children: [
                                  Text(step.label,
                                      style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w500,
                                          color: t.textPrimary)),
                                  Text(
                                      step.success == null
                                          ? '进行中'
                                          : '${step.detail} · ${_elapsed(step.watch, compact: true)}',
                                      style: secondary.copyWith(
                                          color: step.success == false
                                              ? t.error
                                              : t.textSecondary)),
                                ]))
                          ])),
                    for (final thought in turn.thoughts.values)
                      Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(thought, style: secondary)),
                    if (turn.cards.containsKey('find_free_slots'))
                      Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(
                              turn.missing['find_free_slots']
                                          ?.contains('考试安排') ==
                                      true
                                  ? '考试安排未同步，计算时未计入考试。'
                                  : '空闲时间依据课表、考试安排和个人日历计算。',
                              style: secondary)),
                  ],
                  if (pending) ...[
                    if (details && expanded)
                      Divider(height: 16, color: t.divider),
                    for (final width in [.95, .86, .60])
                      Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: width,
                              child: Container(
                                  height: 12,
                                  decoration: BoxDecoration(
                                      color:
                                          t.textTertiary.withValues(alpha: .21),
                                      borderRadius: BorderRadius.circular(6)))))
                  ] else ...[
                    const SizedBox(height: 14),
                    widget.answer
                  ]
                ])));
    if (!pending) return panel;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.fromLTRB(0, 6, 4, 10), child: header),
      panel
    ]);
  }
}
