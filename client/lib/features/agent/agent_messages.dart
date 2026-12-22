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
import 'agent_memory.dart';
import 'agent_progress.dart';
import 'agent_proposal_card.dart';
import 'agent_result_card.dart';
import 'agent_store.dart';
import 'agent_surface.dart';
import 'agent_motion.dart';
import 'agent_tools.dart';
import 'agent_turn.dart';

class AgentMessages extends StatelessWidget {
  const AgentMessages(this.turn,
      {super.key,
      required this.retry,
      required this.edit,
      required this.ask,
      required this.registry,
      required this.undo,
      required this.onResult});
  final AgentTurn turn;
  final VoidCallback? retry, edit;
  final ValueChanged<String>? ask;
  final ProposalRegistry registry;
  final ValueChanged<Remembered> undo;
  final ValueChanged<Data> onResult;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final wall = AgentStyle.wall(context);
    final prompts = followUps(
        turn.steps.where((s) => s.success == true).map((e) => e.name));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AiRise(
          child: Padding(
              padding: EdgeInsets.only(top: 14, bottom: wall ? 16 : 32),
              child:
                  Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                if (turn.photos.isNotEmpty)
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final photo in turn.photos)
                      ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.memory(photo.bytes,
                              width: 66, height: 66, fit: BoxFit.cover))
                  ]),
                if (turn.file case final file?)
                  Container(
                      width: 232,
                      padding: const EdgeInsets.all(10),
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                          color: t.card,
                          border: Border.all(width: .6, color: t.cardBorder),
                          borderRadius: BorderRadius.circular(16)),
                      child: Row(children: [
                        Container(
                            width: 28,
                            height: 36,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                                color: file.type == 'PDF' ? t.error : t.primary,
                                borderRadius: BorderRadius.circular(6)),
                            child: FittedBox(
                                child: Text(file.type,
                                    style: const TextStyle(
                                        fontSize: 10,
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold)))),
                        const SizedBox(width: 10),
                        Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              Text(file.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: t.textPrimary)),
                              Text(file.status,
                                  style: TextStyle(
                                      fontSize: 12, color: t.textSecondary))
                            ]))
                      ])),
                Container(
                    constraints: BoxConstraints(
                        maxWidth: MediaQuery.sizeOf(context).width * .82),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 11),
                    decoration: BoxDecoration(
                        color: wall ? t.primaryContainer : t.surfaceMuted,
                        borderRadius: BorderRadius.circular(21).copyWith(
                            bottomRight: Radius.circular(wall ? 6 : 21))),
                    child: SelectableText(turn.question,
                        style: TextStyle(
                            color: wall ? t.onPrimaryContainer : t.textPrimary,
                            fontSize: 15,
                            height: 22 / 15))),
                if (turn.lost)
                  Padding(
                      padding: const EdgeInsets.only(top: 4, right: 4),
                      child: Text(
                          [
                            if (turn.lostPhotos > 0) '${turn.lostPhotos} 张照片',
                            if (turn.lostFile case final name?) name,
                            '附件未保存'
                          ].join(' · '),
                          style:
                              TextStyle(fontSize: 12, color: t.textTertiary)))
              ]))),
      AiRise(
          delay: const Duration(milliseconds: 40),
          child: turn.error != null
              ? _Failure(turn.error!, retry, edit)
              : AgentProgress(turn,
                  answer: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AgentAnswer(turn.answer, streaming: !turn.done),
                        if (turn.done) ...[
                          for (final entry in turn.cards.entries)
                            AiRise(
                                delay: const Duration(milliseconds: 80),
                                child: AgentResultCard(entry.key, entry.value,
                                    busy: turn.busy)),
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
                          if (turn.lostProposal)
                            Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: Text('当时的提案已失效，需要时请重新提问',
                                    style: TextStyle(
                                        fontSize: 13, color: t.textSecondary))),
                          for (final name in turn.notices) _SyncNotice(name),
                          if (turn.remembered.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Divider(
                                height: .6, thickness: .6, color: t.divider),
                            for (final change in turn.remembered)
                              RememberedLine(change, undo: () => undo(change))
                          ],
                          const SizedBox(height: 12),
                          if (wall) Divider(height: 1, color: t.divider),
                          Row(children: [
                            AiPressable(
                                tooltip: '复制',
                                child: SizedBox.square(
                                    dimension: 36,
                                    child: Icon(Icons.copy_rounded,
                                        size: 18, color: t.textSecondary)),
                                onTap: () async {
                                  await Clipboard.setData(
                                      ClipboardData(text: turn.answer));
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(content: Text('已复制回答')));
                                  }
                                }),
                            AiPressable(
                                tooltip: '重新回答',
                                onTap: retry,
                                child: SizedBox.square(
                                    dimension: 36,
                                    child: Icon(Icons.refresh_rounded,
                                        size: 20, color: t.textSecondary))),
                            if (turn.sourceNotes.isNotEmpty)
                              Expanded(
                                  child: Text(
                                      turn.sourceNotes.values.join('\n'),
                                      textAlign: TextAlign.end,
                                      style: TextStyle(
                                          color: t.textSecondary,
                                          fontSize: 11.5)))
                          ]),
                          if (prompts.isNotEmpty)
                            AiRise(
                                delay: const Duration(milliseconds: 120),
                                child: Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: Wrap(
                                        spacing: 10,
                                        runSpacing: 8,
                                        children: [
                                          for (final prompt in prompts)
                                            AiPressable(
                                                onTap: ask == null
                                                    ? null
                                                    : () => ask!(prompt),
                                                child: Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                            horizontal: 14,
                                                            vertical: 7),
                                                    decoration: BoxDecoration(
                                                        color: t.card,
                                                        border: Border.all(
                                                            width: .7,
                                                            color:
                                                                t.cardBorder),
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(18)),
                                                    child: Text(prompt,
                                                        style: TextStyle(
                                                            fontSize: 13,
                                                            color: wall
                                                                ? t.primary
                                                                : t.textPrimary))))
                                        ])))
                        ]
                      ]))),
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
                    Wrap(spacing: 10, runSpacing: 8, children: [
                      for (final (label, action) in [
                        ('重试', retry),
                        ('编辑后重发', edit)
                      ])
                        AiPressable(
                            onTap: action,
                            child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 18, vertical: 9),
                                decoration: BoxDecoration(
                                    color: label == '重试'
                                        ? t.primary
                                        : t.surfaceMuted,
                                    borderRadius: BorderRadius.circular(20)),
                                child: Text(label,
                                    style: TextStyle(
                                        color: label == '重试'
                                            ? t.onPrimary
                                            : t.primary,
                                        fontSize: 13.5))))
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
            child: AiPressable(
                onTap: () => open(context),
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
