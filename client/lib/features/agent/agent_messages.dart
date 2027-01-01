import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../screens/edu_grade_screen.dart';
import '../../screens/erke_score_screen.dart';
import '../../screens/exam_schedule_screen.dart';
import '../../screens/toolbox_screen.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../utils/app_navigation.dart';
import '../../widgets/app_card.dart';
import '../../widgets/motion/loading_motion.dart';
import '../dorm_devices/dorm_devices_screen.dart';
import 'agent_answer.dart';
import 'agent_composer.dart' show AgentFileTile, AgentPdfTile;
import 'agent_icon.dart';
import 'agent_memory.dart';
import 'agent_motion.dart';
import 'agent_progress.dart';
import 'agent_proposal_card.dart';
import 'agent_result_card.dart';
import 'agent_store.dart';
import 'agent_surface.dart';
import 'agent_tools.dart';
import 'agent_turn.dart';
import 'figure/blocks.dart';
import 'lesson.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class AgentMessages extends StatelessWidget {
  const AgentMessages(this.turn,
      {super.key,
      this.consentKey,
      this.prompts = const [],
      required this.retry,
      required this.edit,
      this.chooseFile,
      required this.ask,
      this.onFigure,
      this.onStudy,
      required this.registry,
      required this.undo,
      required this.onResult});
  final AgentTurn turn;
  final Key? consentKey;
  final List<String> prompts;
  final VoidCallback? retry, edit, chooseFile;
  final ValueChanged<String>? ask;
  final void Function(String, int)? onFigure;
  final void Function(String, StudyIntent, int)? onStudy;
  final ProposalRegistry registry;
  final ValueChanged<Remembered> undo;
  final ValueChanged<String> onResult;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final progress =
        AgentProgress(turn, key: consentKey, answer: _answer(context));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ContentReveal(child: _question(context)),
      ContentReveal(
          index: 1,
          child: turn.error != null
              ? _Failure(turn, retry, edit, chooseFile)
              : progress),
      if (prompts.isNotEmpty)
        ContentReveal(
            index: 2,
            child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final prompt in prompts.take(3))
                    OutlinedButton(
                        onPressed: ask == null ? null : () => ask!(prompt),
                        style: OutlinedButton.styleFrom(
                            foregroundColor: t.textPrimary,
                            side: BorderSide(color: t.divider),
                            visualDensity: VisualDensity.standard,
                            minimumSize: const Size(0, 42),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 15, vertical: 6),
                            shape: const StadiumBorder(),
                            textStyle: Theme.of(context)
                                .textTheme
                                .labelLarge
                                ?.copyWith(
                                    fontSize: 14, fontWeight: FontWeight.w500)),
                        child: Text(prompt, textAlign: TextAlign.center))
                ]))),
      const SizedBox(height: 18)
    ]);
  }

  Widget _question(BuildContext context) {
    final t = AppThemeTokens.of(context);
    return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: 8,
            children: [
              if (turn.imageCount != 0)
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final photo in turn.photos)
                    ClipRRect(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        child: Image.memory(photo.bytes,
                            width: 72, height: 72, fit: BoxFit.cover)),
                  if (turn.file case final file?)
                    for (final page in file.pageImages.keys)
                      AgentPdfTile(file, page, size: 72),
                ]),
              if (turn.file case final file?)
                ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: ColoredBox(
                        color: t.surfaceMuted,
                        child: AgentFileTile(file, width: 232))),
              Container(
                  constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width * .78),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                      color: t.surfaceMuted,
                      borderRadius: BorderRadius.circular(23)),
                  child: SelectableText(turn.question,
                      style: TextStyle(
                          fontSize: 16, height: 1.45, color: t.textPrimary))),
              if (turn.lost)
                Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(
                        [
                          if (turn.lostPhotos > 0) '${turn.lostPhotos} 张照片',
                          if (turn.lostFile case final name?) name,
                          '附件未保存'
                        ].join(' · '),
                        style: TextStyle(
                            fontSize: 12.5,
                            height: 1.4,
                            color: t.textSecondary)))
            ]));
  }

  Widget _answer(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final secondary = appContentSecondaryColor(context, t.textSecondary);
    Widget action(String tip, AgentIcons icon, VoidCallback? tap) => IconButton(
        tooltip: tip,
        onPressed: tap,
        color: secondary,
        padding: EdgeInsets.zero,
        alignment: Alignment.centerLeft,
        constraints: const BoxConstraints.tightFor(width: 44, height: 44),
        icon: AgentIcon(icon,
            size: 18, color: tap == null ? t.textDisabled : secondary));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (turn.answer.isNotEmpty)
        AgentAnswer(turn.answer,
            streaming: !turn.done,
            otherSuggestions: prompts.length,
            images: turn.imageBytes,
            onAsk: turn.done ? ask : null,
            onFigure: turn.done ? onFigure : null,
            onStudy: turn.done ? onStudy : null),
      for (final proposal in turn.proposals)
        AgentProposalCard(
            key: ObjectKey(proposal),
            card: proposal as AgentProposal,
            registry: registry,
            onResult: onResult),
      if (turn.done) ...[
        for (final entry in turn.cards.entries)
          ContentReveal(
              index: 2,
              child: AgentResultCard(entry.key, entry.value, busy: turn.busy)),
        if (turn.lostProposal)
          Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                  turn.receipts.isEmpty
                      ? '当时的提案已失效，需要时请重新提问'
                      : turn.receipts.map((r) => r['content']).join('\n'),
                  style:
                      TextStyle(fontSize: 14, height: 1.5, color: secondary))),
        const SizedBox(height: 6),
        for (final name in turn.notices) _SyncNotice(name),
        for (final change in turn.remembered)
          RememberedLine(change, undo: () => undo(change)),
        if (turn.sourceNotes.isNotEmpty)
          Text(turn.sourceNotes.values.join('\n'),
              style: TextStyle(fontSize: 13, height: 1.5, color: secondary)),
        Row(children: [
          action('复制', AgentIcons.copy, () async {
            await Clipboard.setData(
                ClipboardData(text: copyAgentAnswer(turn.answer)));
            if (context.mounted) AppFeedback.success('已复制回答', context: context);
          }),
          if (turn.receipts.isEmpty && turn.file?.fullText != true)
            action('重新回答', AgentIcons.retry, retry),
        ])
      ]
    ]);
  }
}

class _Failure extends StatelessWidget {
  const _Failure(this.turn, this.retry, this.edit, this.chooseFile);
  final AgentTurn turn;
  final VoidCallback? retry, edit, chooseFile;
  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final error = turn.error!;
    final stopped = error == '已停止';
    final secondary = appContentSecondaryColor(context, t.textSecondary);
    return AgentPanel(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(stopped ? AppIcons.stopCircle : AppIcons.offline,
          size: 23, color: stopped ? secondary : t.error),
      const SizedBox(width: 12),
      Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(stopped ? '已停止回答' : '本次回答未完成',
            style: TextStyle(
                fontSize: 16,
                height: 1.4,
                fontWeight: FontWeight.w600,
                color: t.textPrimary)),
        if (!stopped) ...[
          const SizedBox(height: 6),
          Text(error,
              style: TextStyle(fontSize: 14, height: 1.5, color: secondary)),
        ],
        const SizedBox(height: 16),
        if (turn.file?.allImages == true && chooseFile != null) ...[
          Text('本轮图文未完成。重新选择时不会沿用文件或分批记录，可改选少量页图或拆分文件。',
              style: TextStyle(fontSize: 14, height: 1.5, color: secondary)),
          const SizedBox(height: 8),
          FilledButton(
              onPressed: chooseFile,
              style: agentButton(context),
              child: const Text('重新选择文件')),
        ] else if (turn.file?.fullText == true)
          Text('本轮附件不会重发。请重新选择文件和发送范围。',
              style: TextStyle(fontSize: 14, height: 1.5, color: secondary))
        else
          Wrap(spacing: 10, runSpacing: 10, children: [
            FilledButton(
                onPressed: retry,
                style: agentButton(context),
                child: const Text('重试')),
            if (!turn.quotesCard)
              FilledButton(
                  onPressed: edit,
                  style: agentButton(context, muted: true),
                  child: const Text('编辑后重发'))
          ])
      ]))
    ]));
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
                  '宿舍设备' => const DormDevicesScreen(),
                  '考试安排' => const ExamScheduleScreen(),
                  '第二课堂' || '二课分' => const ErkeScoreScreen(),
                  _ => const EduGradeScreen()
                }));
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    if (name == '宿舍设备') {
      return TextButton.icon(
          onPressed: () => open(context),
          icon: const Icon(AppIcons.external, size: 18),
          label: const Text('打开宿舍设备'));
    }
    return AiPressable(
        onTap: () => open(context),
        child: AgentNoteLine(
            icon: AppIcons.warn,
            iconColor: t.warning,
            text: name == '二课分' ? '打开二课分核对学年和活动' : '$name未同步，结果不完整',
            textColor: t.warning,
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(name == '二课分' ? '查看' : '去同步',
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: t.primary)),
              Icon(AppIcons.right, size: 18, color: t.primary)
            ])));
  }
}
