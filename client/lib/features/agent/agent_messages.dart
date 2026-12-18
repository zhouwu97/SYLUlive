import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../screens/edu_grade_screen.dart';
import '../../screens/erke_score_screen.dart';
import '../../screens/exam_schedule_screen.dart';
import '../../screens/toolbox_screen.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_navigation.dart';
import 'agent_answer.dart';
import 'agent_progress.dart';
import 'agent_proposal_card.dart';
import 'agent_result_card.dart';
import 'agent_surface.dart';
import 'agent_tools.dart';
import 'agent_turn.dart';

class AgentMessages extends StatelessWidget {
  const AgentMessages(this.turn,
      {super.key,
      required this.retry,
      required this.edit,
      required this.ask,
      required this.registry,
      required this.onResult});
  final AgentTurn turn;
  final VoidCallback? retry, edit;
  final ValueChanged<String>? ask;
  final ProposalRegistry registry;
  final ValueChanged<Data> onResult;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final prompts = followUps(
        turn.steps.where((s) => s.success == true).map((e) => e.name));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Align(
          alignment: Alignment.centerRight,
          child: Container(
              constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * .82),
              margin: const EdgeInsets.only(top: 20, bottom: 14),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              decoration: BoxDecoration(
                  color: t.primaryContainer,
                  borderRadius: const BorderRadius.all(Radius.circular(20))
                      .copyWith(bottomRight: const Radius.circular(6))),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (turn.photos.isNotEmpty)
                      Wrap(spacing: 6, runSpacing: 6, children: [
                        for (final p in turn.photos)
                          ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.memory(p.bytes,
                                  width: 66, height: 66, fit: BoxFit.cover))
                      ]),
                    if (turn.file case final f?)
                      Text(f.name,
                          style: TextStyle(
                              color: t.onPrimaryContainer, fontSize: 12)),
                    SelectableText(turn.question,
                        style: TextStyle(
                            color: t.onPrimaryContainer,
                            fontSize: 15,
                            height: 22 / 15))
                  ]))),
      if (turn.error case final error?)
        _Failure(error, retry, edit)
      else
        AgentProgress(turn,
            answer: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AgentAnswer(turn.answer, streaming: !turn.done),
                  if (turn.done) ...[
                    for (final entry in turn.cards.entries)
                      AgentResultCard(entry.key, entry.value, busy: turn.busy),
                    for (final proposal in turn.proposals)
                      AgentProposalCard(
                          key: ObjectKey(proposal),
                          card: proposal as AgentProposal,
                          registry: registry,
                          onResult: (result) => onResult({
                                'role': 'system',
                                'content':
                                    '用户处理了提案 ${proposal.type}，实际结果为 $result'
                              })),
                    for (final name in turn.notices) _SyncNotice(name),
                    const SizedBox(height: 15),
                    Divider(height: 1, color: t.divider),
                    Row(children: [
                      IconButton(
                          tooltip: '复制',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.copy_rounded, size: 18),
                          color: t.textSecondary,
                          onPressed: () async {
                            await Clipboard.setData(
                                ClipboardData(text: turn.answer));
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('已复制回答')));
                            }
                          }),
                      IconButton(
                          tooltip: '重新回答',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.refresh_rounded, size: 20),
                          color: t.textSecondary,
                          onPressed: retry),
                      Expanded(
                          child: Text('以 App 已同步的数据为准',
                              textAlign: TextAlign.end,
                              style: TextStyle(
                                  color: t.textSecondary, fontSize: 11.5)))
                    ]),
                    if (prompts.isNotEmpty)
                      Padding(
                          padding: const EdgeInsets.only(top: 14, bottom: 12),
                          child: Wrap(spacing: 10, runSpacing: 8, children: [
                            for (final prompt in prompts)
                              OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                      minimumSize: const Size(0, 34),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 14),
                                      backgroundColor: t.surface,
                                      foregroundColor: t.primary,
                                      side: BorderSide(color: t.divider)),
                                  onPressed:
                                      ask == null ? null : () => ask!(prompt),
                                  child: Text(prompt,
                                      style: const TextStyle(fontSize: 13)))
                          ]))
                  ]
                ])),
    ]);
  }
}

class _Failure extends StatelessWidget {
  const _Failure(this.error, this.retry, this.edit);
  final String error;
  final VoidCallback? retry, edit;
  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final stopped = error == '已停止';
    return AgentGlass(
        child: Container(
            constraints: const BoxConstraints(minHeight: 132),
            padding: const EdgeInsets.all(16),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CircleAvatar(
                  radius: 16,
                  backgroundColor: t.error.withValues(alpha: .1),
                  child: Icon(
                      stopped ? Icons.stop_rounded : Icons.cloud_off_outlined,
                      size: 19,
                      color: t.error)),
              const SizedBox(width: 10),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(stopped ? '已停止回答' : '没能连上校园助手',
                        style: TextStyle(
                            color: t.textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w600)),
                    if (!stopped)
                      Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(error,
                              style: TextStyle(
                                  color: t.textSecondary, fontSize: 12.5))),
                    const SizedBox(height: 12),
                    Wrap(spacing: 10, children: [
                      FilledButton.icon(
                          style: FilledButton.styleFrom(
                              minimumSize: const Size(84, 36),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              backgroundColor: t.primary,
                              foregroundColor: t.onPrimary),
                          onPressed: retry,
                          icon: const Icon(Icons.refresh, size: 17),
                          label: const Text('重试',
                              style: TextStyle(fontSize: 13.5))),
                      OutlinedButton(
                          style: OutlinedButton.styleFrom(
                              minimumSize: const Size(104, 36),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              foregroundColor: t.primary,
                              backgroundColor: t.surface,
                              side: BorderSide(color: t.divider)),
                          onPressed: edit,
                          child: const Text('编辑后重发',
                              style: TextStyle(fontSize: 13.5)))
                    ])
                  ]))
            ])));
  }
}

class _SyncNotice extends StatelessWidget {
  const _SyncNotice(this.name);
  final String name;
  void open(BuildContext context) {
    if (name == '课表') {
      AppNavigation.openTimetable(context);
      return;
    }
    if (name == '体测成绩') {
      ToolboxScreen.openPhysicalTest(context);
      return;
    }
    Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => switch (name) {
                  '考试安排' => const ExamScheduleScreen(),
                  '第二课堂' => const ErkeScoreScreen(),
                  _ => const EduGradeScreen()
                }));
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final color = Color.alphaBlend(
        t.textPrimary.withValues(alpha: t.isDark ? .35 : .45), t.warning);
    return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Material(
            color: t.warning.withValues(alpha: .14),
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
                onTap: () => open(context),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                    constraints: const BoxConstraints(minHeight: 40),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(children: [
                      Icon(Icons.warning_amber_rounded, color: color, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text('$name未同步，结果可能有遗漏',
                              style: TextStyle(fontSize: 13, color: color))),
                      Text('去同步',
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: color)),
                      Icon(Icons.chevron_right_rounded, color: color, size: 16)
                    ])))));
  }
}
