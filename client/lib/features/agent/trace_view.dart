import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import 'agent_surface.dart';
import 'trace_diagram.dart';
import 'trace_lesson.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 推演仅使用这条回答提供的有限状态，选项和进度均留在当前组件。
class TraceView extends StatefulWidget {
  const TraceView({super.key, required this.lesson});
  final TraceLesson lesson;

  @override
  State<TraceView> createState() => _TraceViewState();
}

class _TraceViewState extends State<TraceView> {
  late TracePlayer player = TracePlayer(widget.lesson);
  final _stage = GlobalKey();
  final _actions = GlobalKey();

  @override
  void didUpdateWidget(TraceView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.lesson != widget.lesson) player = TracePlayer(widget.lesson);
  }

  void _show(VoidCallback change, {bool predicting = false}) {
    setState(change);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final showActions = predicting && player.guess != null;
      if (predicting && !showActions) return;
      Scrollable.ensureVisible(
          (showActions ? _actions : _stage).currentContext!,
          alignmentPolicy: showActions
              ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
              : ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final lesson = widget.lesson;
    final current = player.current;
    final shown = player.revealed;
    final next = player.next;
    final count = current.steps.length;
    final detail = TextStyle(
        fontSize: 15,
        height: 1.55,
        color: t.textPrimary,
        fontFamilyFallback: agentSymbolFonts);
    final label = TextStyle(fontSize: 14, height: 1.45, color: t.textSecondary);
    final heading = detail.copyWith(fontSize: 16, fontWeight: FontWeight.w600);
    final choices = next?.choices ?? const <String>[];
    return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
              header: true,
              child: Text(lesson.title,
                  style: heading.copyWith(
                      fontSize: 19,
                      height: 1.45,
                      fontWeight: FontWeight.w700))),
          if (lesson.cases.length > 1) ...[
            const SizedBox(height: 12),
            Wrap(
                spacing: 14,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(lesson.parameter, style: label),
                  _Options(
                      prefix: 'case',
                      labels: [for (final c in lesson.cases) c.name],
                      selected: player.caseIndex,
                      choose: (i) => setState(() => player.selectCase(i))),
                ]),
            const SizedBox(height: 6),
          ],
          ConstrainedBox(
              key: _stage,
              constraints: const BoxConstraints(minHeight: 46),
              child: Row(children: [
                Expanded(
                    child: Text(
                        player.done
                            ? '推演完成 · 共 $count 步'
                            : player.step == 0
                                ? '初始状态 · 共 $count 步'
                                : '第 ${player.step} / $count 步',
                        style: label)),
                if (!player.done)
                  IconButton(
                      key: const ValueKey('trace-restart'),
                      tooltip: '从头推演',
                      onPressed: () => _show(player.restart),
                      icon: Icon(AppIcons.restore,
                          color: t.textPrimary, size: 21)),
              ])),
          LinearProgressIndicator(
              value: player.step / count,
              minHeight: 3,
              borderRadius: BorderRadius.circular(3),
              color: t.textPrimary,
              backgroundColor: t.divider),
          const SizedBox(height: 18),
          TraceDiagram(
              key: ValueKey(player.caseIndex),
              kind: lesson.kind,
              data: current,
              values: player.values,
              active: shown?.active ?? const [],
              links: shown?.links ?? const []),
          if (shown != null) ...[
            const SizedBox(height: 16),
            Semantics(
                liveRegion: true,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (shown.choices.isNotEmpty) ...[
                        Text(
                            [
                              if (player.correct == true)
                                '猜对了'
                              else if (player.prediction case final i?)
                                '猜错了，你选了「${shown.choices[i]}」',
                              if (player.correct != true ||
                                  shown.answers.length > 1)
                                '正确选项为 ${shown.answers.map((i) => shown.choices[i]).join("、")}'
                              else
                                shown.choices[player.prediction!],
                            ].join(' · '),
                            style: heading.copyWith(
                                color: switch (player.correct) {
                              true => t.success,
                              false => t.error,
                              null => t.textPrimary,
                            })),
                        const SizedBox(height: 5),
                      ],
                      Text(shown.why, style: detail),
                    ])),
          ],
          if (next != null && choices.isNotEmpty) ...[
            Divider(height: 32, color: t.divider),
            Text(next.ask, style: heading),
            const SizedBox(height: 12),
            _Options(
                prefix: 'choice',
                labels: choices,
                selected: player.guess,
                choose: (i) =>
                    _show(() => player.predict(i), predicting: true)),
          ],
          const SizedBox(height: 18),
          Padding(
              key: _actions,
              padding: const EdgeInsets.only(bottom: 8),
              child: AgentActionPair(
                FilledButton(
                    key: const ValueKey('trace-back'),
                    onPressed:
                        player.step == 0 ? null : () => _show(player.back),
                    style: agentButton(context, muted: true),
                    child: const Text('上一步')),
                FilledButton(
                    key: ValueKey(player.done ? 'trace-restart' : 'trace-next'),
                    onPressed: player.needsChoice
                        ? null
                        : () => _show(
                            player.done ? player.restart : player.advance),
                    style: agentButton(context),
                    child: Text(player.done
                        ? '再来一次'
                        : choices.isEmpty
                            ? '下一步'
                            : player.needsChoice
                                ? '请先选择'
                                : '揭晓')),
              )),
        ]);
  }
}

class _Options extends StatelessWidget {
  const _Options(
      {required this.prefix,
      required this.labels,
      required this.selected,
      required this.choose});
  final String prefix;
  final List<String> labels;
  final int? selected;
  final ValueChanged<int> choose;

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    Widget item(int i) {
      final active = i == selected;
      return Semantics(
          selected: active,
          child: OutlinedButton(
              key: ValueKey('trace-$prefix-$i'),
              onPressed: () => choose(i),
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size(58, 46),
                  visualDensity: VisualDensity.standard,
                  padding:
                      const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(15)),
                  foregroundColor: active ? t.primary : t.textPrimary,
                  backgroundColor:
                      active ? t.primary.withValues(alpha: .08) : null,
                  side: BorderSide(
                      color: active ? t.primary : t.divider,
                      width: active ? 1.5 : 1),
                  textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontFamilyFallback: agentSymbolFonts,
                      fontSize: 15,
                      height: 1.4,
                      fontWeight: FontWeight.w500)),
              child: Text(labels[i], textAlign: TextAlign.center)));
    }

    return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [for (int i = 0; i < labels.length; i++) item(i)]);
  }
}
