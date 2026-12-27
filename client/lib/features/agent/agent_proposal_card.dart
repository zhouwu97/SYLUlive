import 'dart:async';

import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_card.dart';
import 'agent_icon.dart';
import 'agent_surface.dart';
import 'agent_tools.dart';
import 'agent_turn.dart' show clock;

class AgentProposalCard extends StatefulWidget {
  const AgentProposalCard(
      {super.key,
      required this.card,
      required this.registry,
      required this.onResult});
  final AgentProposal card;
  final ProposalRegistry registry;
  final ValueChanged<String> onResult;
  @override
  State<AgentProposalCard> createState() => _ProposalCardState();
}

class _ProposalCardState extends State<AgentProposalCard> {
  Timer? timer;
  String? status;
  bool showAllSources = false;
  bool get busy => widget.card.applying;
  @override
  void initState() {
    super.initState();
    status = widget.card.result;
    if (status != null || busy) return;
    final remaining = widget.card.expiresAt.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      status = '已过期';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) finish('已过期');
      });
    } else {
      timer = Timer(remaining, () => finish('已过期'));
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  void finish(String result) {
    timer?.cancel();
    // 确认成功的回执已由注册表写入。取消、失效和结果未知时禁止换参再提。
    if (widget.card.result == null) widget.card.blockFurtherWrites = true;
    widget.card.result = result;
    setState(() {
      status = result;
      widget.card.applying = false;
    });
    widget.onResult(result);
  }

  Future<void> confirm() async {
    if (busy || status != null) return;
    timer?.cancel();
    final card = widget.card;
    setState(() => card.applying = true);
    String result;
    try {
      await widget.registry.confirm(card);
      result = card.result!;
    } on StateError {
      result = '提案已失效，请重新生成';
    } on AiEndpointException catch (e) {
      result = e.message;
    } catch (_) {
      result = '未收到执行结果，请到对应页面核对';
    }
    if (mounted) {
      finish(result);
    } else {
      card.applying = false;
      card.result = result;
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = widget.card.plan;
    final sources = widget.card.sources;
    final selected = plan?.tasks.where((t) => t.selected).length;
    final t = AppThemeTokens.of(context);
    final secondary = appContentSecondaryColor(context, t.textSecondary);
    final small = TextStyle(fontSize: 13, height: 1.45, color: secondary);
    final done = status != null;
    final days = <DateTime, List<AgentStudyTask>>{};
    for (final task in plan?.tasks ?? const <AgentStudyTask>[]) {
      (days[DateUtils.dateOnly(task.range.start)] ??= []).add(task);
    }
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: AgentPanel(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
              Row(children: [
                AgentIcon(
                    switch (widget.card.type) {
                      'propose_reminder' => AgentIcons.bell,
                      'propose_exam_import' => AgentIcons.exam,
                      'propose_marketplace_draft' => AgentIcons.pencil,
                      _ => AgentIcons.calendar
                    },
                    size: 18,
                    color: t.textPrimary),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(widget.card.display['title'],
                        style: TextStyle(
                            fontSize: 14.5,
                            height: 1.4,
                            fontWeight: FontWeight.w600,
                            color: t.textPrimary))),
                Text('${plan?.tasks.length ?? _details.length} 项', style: small)
              ]),
              AppCardDivider(height: 21, thickness: .6, color: t.divider),
              for (final (i, item) in _details.indexed)
                Padding(
                    padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.first,
                              style: TextStyle(
                                  fontSize: plan == null ? 16 : 17,
                                  height: 1.4,
                                  fontWeight: FontWeight.w600,
                                  color: t.textPrimary)),
                          if (item.length > 1)
                            Text(item.skip(1).join('\n'),
                                style:
                                    small.copyWith(fontSize: 13.5, height: 1.6))
                        ])),
              for (final day in days.entries) ...[
                Padding(
                    padding: const EdgeInsets.only(top: 14, bottom: 2),
                    child: Text(proposalDay(day.key),
                        style: small.copyWith(fontWeight: FontWeight.w500))),
                for (final (i, task) in day.value.indexed) ...[
                  if (i > 0)
                    AppCardDivider(
                        height: 1,
                        thickness: .6,
                        indent: 36,
                        color: t.textPrimary.withValues(alpha: .08)),
                  _studyRow(plan!, task, done || busy, small)
                ]
              ],
              if (sources.isNotEmpty) ...[
                const SizedBox(height: 10),
                for (final source in showAllSources ? sources : sources.take(2))
                  Text('依据：$source', style: small),
                if (sources.length > 2)
                  Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                          onPressed: () =>
                              setState(() => showAllSources = !showAllSources),
                          child: Text(showAllSources
                              ? '收起来源'
                              : '查看全部 ${sources.length} 项来源'))),
                if (!done) Text('请核对内容，只确认你本人要求的操作。', style: small),
              ],
              if (plan != null && !done && selected == 0)
                Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                        plan.tasks.every((task) => !task.inSlot)
                            ? '没有可保存的任务，请取消并重新安排时间'
                            : '请至少选择一项任务',
                        style: small.copyWith(color: t.warning))),
              const SizedBox(height: 14),
              if (done)
                Text(status!,
                    style: TextStyle(
                        fontSize: 14,
                        height: 1.45,
                        fontWeight: FontWeight.w500,
                        color: t.textPrimary))
              else ...[
                Row(spacing: 8, children: [
                  Expanded(
                      flex: 2,
                      child: FilledButton(
                          onPressed: busy ? null : () => finish('已取消'),
                          style: agentButton(context, muted: true),
                          child: const Text('取消'))),
                  Expanded(
                      flex: 5,
                      child: FilledButton(
                          onPressed: busy || selected == 0 ? null : confirm,
                          style: agentButton(context),
                          child: Text(
                              busy
                                  ? '正在处理…'
                                  : selected == null
                                      ? '确认'
                                      : '确认添加 $selected 项',
                              textAlign: TextAlign.center)))
                ]),
                const SizedBox(height: 10),
                Text(plan == null ? '5 分钟内有效' : '5 分钟内有效，确认时会再核对课表、考试和日程',
                    textAlign: TextAlign.center,
                    style: small.copyWith(fontSize: 12))
              ]
            ])));
  }

  /// 首行作标题。一次导入多场考试时，每场各有自己的标题。
  List<List<String>> get _details {
    final text = widget.card.display['details'] as String;
    return [
      for (final part in widget.card.type == 'propose_exam_import'
          ? text.split('\n\n')
          : [text])
        part.split('\n')
    ];
  }

  Widget _studyRow(AgentStudyPlan plan, AgentStudyTask task, bool disabled,
      TextStyle small) {
    final t = AppThemeTokens.of(context);
    final issue = plan.conflict(task);
    final note = task.outcome ?? issue;
    final toggle = disabled || issue != null
        ? null
        : (bool? value) => setState(() => task.selected = value!);
    return MergeSemantics(
        child: InkWell(
            onTap: toggle == null ? null : () => toggle(!task.selected),
            child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(children: [
                  SizedBox.square(
                      dimension: 24,
                      child: Transform.scale(
                          scale: 1.25,
                          child: Checkbox(
                              shape: const CircleBorder(),
                              side: BorderSide(
                                  width: 1.4,
                                  color: issue == null
                                      ? t.textTertiary
                                      : t.textDisabled),
                              value: task.selected,
                              activeColor: t.primaryFill,
                              checkColor: t.onPrimaryFill,
                              onChanged: toggle))),
                  const SizedBox(width: 12),
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text(task.title,
                            style: TextStyle(
                                fontSize: 16,
                                height: 1.4,
                                fontWeight: FontWeight.w500,
                                color: issue == null
                                    ? t.textPrimary
                                    : t.textTertiary)),
                        Text(
                            [
                              '${clock(task.range.start)}–${clock(task.range.end)}',
                              if (note != null) note
                            ].join(' · '),
                            style: small)
                      ]))
                ]))));
  }
}
