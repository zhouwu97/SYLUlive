import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show PointMode, ImageByteFormat;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart'
    show HapticFeedback, MaxLengthEnforcement;
import 'package:flutter_math_fork/flutter_math.dart' as tex;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../theme/app_theme_tokens.dart';
import '../../../utils/app_feedback.dart';
import '../../../utils/share_position.dart';
import '../../../widgets/app_dialog.dart';
import '../../../widgets/glass_capsule.dart' show GlassCapsuleButton;
import '../agent_code_block.dart';
import '../agent_surface.dart' show AgentToolbar, agentTheme;
import '../answer_math.dart';
import '../lesson.dart';
import '../lesson_quiz.dart';
import 'lesson_lab.dart';
import 'blocks.dart';
import 'language.dart';
import 'svg_painter.dart';
import 'svg_shapes.dart';
import 'package:shenliyuan/theme/app_icons.dart';

part 'layout.dart';
part 'layout_content.dart';
part 'layout_containers.dart';
part 'layout_lists.dart';
part 'styles.dart';
part 'drawing.dart';
part 'figure_plot.dart';
part 'figure_structure.dart';
part 'sequence.dart';
part 'grouped_bars.dart';
part 'scatter_view.dart';
part 'line_style.dart';
part 'svg.dart';
part 'charts.dart';
part 'controls.dart';
part 'chart_view.dart';
part 'chart_painter.dart';
part 'figure_plane.dart';
part 'life.dart';
part 'figure_frame.dart';

/// 消息闭合后正文会复用既有图解，照片与追问权限仍跟随当前轮次。
class FigureHost extends InheritedWidget {
  const FigureHost(
      {super.key,
      required this.images,
      required this.onAsk,
      this.allowSuggestion,
      this.otherSuggestions = 0,
      this.onFigure,
      this.onStudy,
      required super.child});
  final List<Uint8List> images;
  final ValueChanged<String>? onAsk;
  final bool Function(int, String)? allowSuggestion;
  final int otherSuggestions;
  final void Function(String, int)? onFigure;
  final void Function(String, StudyIntent, int)? onStudy;
  static FigureHost? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FigureHost>();

  @override
  bool updateShouldNotify(FigureHost oldWidget) =>
      images != oldWidget.images ||
      otherSuggestions != oldWidget.otherSuggestions ||
      onAsk != oldWidget.onAsk ||
      onFigure != oldWidget.onFigure ||
      onStudy != oldWidget.onStudy;
}

/// 勾选状态只写入本轮的本机历史，正文和模型上下文不包含进度。
class StudyProgress extends InheritedWidget {
  const StudyProgress(this.values, this.save,
      {super.key, this.focusQuestion, this.similar, required super.child});
  final Map<String, List<int>> values;
  final VoidCallback save;
  final void Function(int offset, int? index)? focusQuestion;
  final void Function(int offset, int index)? similar;

  List<int>? _restore(String slot, int count, {String? legacy}) {
    // 旧记录只有位置，且只保存了静态题组。在原轮次内认领一次，换题后不能再读。
    final saved =
        values[slot] ?? (legacy == null ? null : values.remove(legacy));
    if (saved == null ||
        saved.any((i) => i < 0 || i >= count) ||
        saved.toSet().length != saved.length) {
      return null;
    }
    return values[slot] ??= saved;
  }

  @override
  bool updateShouldNotify(StudyProgress oldWidget) =>
      values != oldWidget.values ||
      focusQuestion != oldWidget.focusQuestion ||
      similar != oldWidget.similar;
}

class FigureView extends StatefulWidget {
  const FigureView(this.source, {super.key, this.preview = false});
  final String source;
  final bool preview;
  @override
  State<FigureView> createState() => _FigureViewState();
}

class _FigureViewState extends State<FigureView> {
  late FigureResult? result = _read();
  bool invalidChange = false;
  bool asking = false;
  Key frame = UniqueKey();
  Key controls = UniqueKey();
  final _studyKeys = <String, ({String content, String key})>{};

  FigureResult? _read() {
    final parser = FigureParser();
    try {
      final tree = (widget.preview
              ? parser.parsePrefix(widget.source)
              : parser.parse(widget.source))
          .evaluate();
      return tree.hasVisibleNodes ? tree : null;
    } on FigureLangException {
      return null;
    }
  }

  @override
  void didUpdateWidget(FigureView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.preview == oldWidget.preview &&
        widget.source == oldWidget.source) {
      return;
    }
    if (!oldWidget.preview) frame = UniqueKey();
    final appending =
        widget.preview && widget.source.startsWith(oldWidget.source);
    if (appending &&
        widget.source.indexOf(RegExp(r'[>}\n]'), oldWidget.source.length) ==
            -1) {
      return;
    }
    result = _read() ?? (appending ? result : null);
    invalidChange = false;
  }

  void _change(FigureEvent event, [Object? value]) {
    if (widget.preview) return;
    FigureResult? next;
    try {
      next = event(value);
    } on FigureLangException {
      // 无效交互保留上一帧，用户仍可换值或重置。
    }
    setState(() {
      invalidChange = next == null || !next.hasVisibleNodes;
      if (!invalidChange) result = next;
    });
  }

  Future<void> _ask(BuildContext button, String question,
      [StudyIntent? intent]) async {
    if (asking) return;
    asking = true;
    final current = result;
    final send = await showAppDialog<bool>(
      context: button,
      builder: (context) => AppAlertDialog(
        title: const Text('发送这条追问？'),
        scrollable: true,
        content: Text(question),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('发送追问')),
        ],
      ),
    );
    asking = false;
    if (!button.mounted || send != true || result != current) return;
    final host = FigureHost.of(button);
    final ask = host?.onAsk;
    if (ask == null) return;
    button.findAncestorStateOfType<_FigureFrameState>()?.close();
    if (intent != null && host?.onStudy != null) {
      host!.onStudy!(question, intent, _offset);
    } else if (intent == null && host?.onFigure != null) {
      host!.onFigure!(question, _offset);
    } else {
      ask(question);
    }
  }

  int get _offset =>
      switch (widget.key) { ValueKey<int>(:final value) => value, _ => 0 };

  // 一条回答可以有多个相同题组，滑杆也可以在同一位置换题。
  // 仅在该位置内容改变时计算一次标识。历史里不另存题目、答案或表单输入。
  String _studyKey(String position, FigureNode node) {
    final content = studyNodeContent(node);
    final previous = _studyKeys[position];
    if (content == previous?.content) return previous!.key;
    final key = studyNodeKey(position, node.type, content);
    _studyKeys[position] = (content: content, key: key);
    return key;
  }

  Widget _study(BuildContext context, FigureNode node) {
    final progress = widget.preview
        ? null
        : context.dependOnInheritedWidgetOfExactType<StudyProgress>();
    final canAsk = !widget.preview && FigureHost.of(context)?.onAsk != null;
    final position = '$_offset/${node.path}';
    final slot = _studyKey(position, node);
    final exam = node.props['mode'] == 'exam';
    final legacy = !exam && result!.state.isEmpty ? position : null;
    void record(List<int> values) {
      if (progress == null) return;
      progress.values[slot] = values;
      progress.save();
    }

    if (node.type == 'plan') {
      final tasks = (node.props['tasks'] as List).cast<String>();
      return _RevisionPlan(
          key: ValueKey(slot),
          tasks: tasks,
          initial: progress?._restore(slot, tasks.length, legacy: legacy) ??
              const [],
          record: record,
          ask: !canAsk
              ? null
              : (index) => _ask(
                  context,
                  '请带我学习清单第 ${index + 1} 项，按这一项的目标逐步讲解。\n任务标题：${jsonEncode(tasks[index])}',
                  StudyIntent.next));
    }
    final items = node.props['items'] as List<LessonQuestion>;
    // 只有可稳定定位的独立题组才用题号续问，动态图仍可显式引用当前题。
    final standalone =
        canAsk && result!.state.isEmpty && result!.nodes.length == 1;
    return LessonQuiz(
        key: ValueKey(slot),
        questions: items,
        exam: exam,
        onComplete: record,
        initialMistakes: progress?._restore(slot, items.length, legacy: legacy),
        onFocus: standalone && progress?.focusQuestion != null
            ? (index) => progress!.focusQuestion!(_offset, index)
            : null,
        onSimilar: standalone && progress?.similar != null
            ? (index) {
                context.findAncestorStateOfType<_FigureFrameState>()?.close();
                progress!.similar!(_offset, index);
              }
            : null,
        onQuestion: !canAsk
            ? null
            : (index, hint, pick) {
                final q = items[index];
                _ask(
                    context,
                    [
                      if (hint)
                        '请只给这道题一个提示，别透露答案、正确选项或完整解法。'
                      else
                        '请讲解这道题，说明判断依据和容易出错的地方。',
                      '第 ${index + 1} 题：${jsonEncode(q.question)}',
                      for (final (i, option) in q.answers.indexed)
                        '${String.fromCharCode(65 + i)}. ${jsonEncode(option)}',
                      if (!hint && pick != null)
                        '我的选择是 ${String.fromCharCode(65 + pick)}。',
                    ].join('\n'),
                    hint ? StudyIntent.hint : StudyIntent.explain);
              },
        onContinue: !canAsk
            ? null
            : (score, total, missed) => _ask(
                context,
                [
                  '随堂测试首轮答对 $score/$total。',
                  if (missed.isEmpty)
                    '请按这组题的主题继续下一课。首题：${jsonEncode(items.first.question)}'
                  else ...[
                    '请先回顾以下错题的考点，再继续下一课。',
                    for (final i in missed)
                      '第 ${i + 1} 题：${jsonEncode(items[i].question)}',
                  ],
                ].join('\n'),
                StudyIntent.next));
  }

  Widget _node(FigureNode n) => Builder(
      key: ValueKey(n.path),
      builder: (context) {
        if (n.type == 'svg') {
          try {
            return _svg(context, n);
          } on FormatException {
            return const Text(figureError);
          }
        }
        if (figureNames.contains(n.type)) return _figure(n);
        final children = n.children.map(_node).toList();
        final click = n.events['onClick'];
        final change = n.events['onChange'];
        void update(Object? value) {
          if (change != null) _change(change, value);
        }

        switch (n.type) {
          case 'lab':
            return LessonLab(n.str('kind'), key: ValueKey(n.str('kind')));
          case 'quiz':
          case 'plan':
            return _study(context, n);
          case 'chart':
            return _Chart(n.props['chart'] as FigureChartData,
                locked: widget.preview);
          case 'image':
            return _photo(context, n);
          case 'carousel':
            return _carousel(n, children);
          case 'input':
            return _FigureInput(n, update);
          case 'date':
            return _FigureDate(n, change == null ? null : update);
          case 'timer':
            return _FigureTimer(n.str('label'),
                (n.number('minutes') * 60 + n.number('seconds')).round());
          case 'button' when n.props['ask'] == true:
            final host = FigureHost.of(context);
            if (host?.allowSuggestion?.call(_offset, n.path) == false) {
              return const SizedBox.shrink();
            }
            final question = n.str('label', n.text);
            final enabled = host?.onAsk != null && n.props['disabled'] != true;
            return OutlinedButton.icon(
              onPressed: enabled ? () => _ask(context, question) : null,
              icon: const Icon(AppIcons.comment, size: 17),
              label: Text(question),
            );
        }
        return _layout(context, n, children,
                click == null ? null : () => _change(click)) ??
            _component(context, n, children, change == null ? null : update);
      });

  @override
  Widget build(BuildContext context) {
    final tree = result;
    if (tree == null) return Text(widget.preview ? '正在绘图' : figureError);
    final body = DefaultTextStyle.merge(
      style: TextStyle(
          fontSize: 14,
          height: 1.5,
          color: AppThemeTokens.of(context).textPrimary),
      child: Column(
        key: controls,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          ...tree.nodes.map(_node),
          if (invalidChange)
            Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
              Semantics(liveRegion: true, child: const Text('调整未生效，已保留上次结果')),
              TextButton(
                  onPressed: () => setState(() {
                        controls = UniqueKey();
                        result = _read();
                        invalidChange = false;
                      }),
                  child: const Text('重置图解')),
            ])
        ],
      ),
    );
    return SelectionContainer.disabled(
      child: widget.preview
          ? ExcludeFocus(
              child: IgnorePointer(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 8,
                      children: [
                  body,
                  Text('正在绘图', style: _fieldLabel(context))
                ])))
          : _FigureFrame(key: frame, result: tree, child: body),
    );
  }
}

class _RevisionPlan extends StatefulWidget {
  const _RevisionPlan(
      {super.key,
      required this.tasks,
      required this.initial,
      required this.record,
      required this.ask});
  final List<String> tasks;
  final List<int> initial;
  final ValueChanged<List<int>> record;
  final ValueChanged<int>? ask;
  @override
  State<_RevisionPlan> createState() => _RevisionPlanState();
}

class _RevisionPlanState extends State<_RevisionPlan> {
  late final done = widget.initial.toSet();
  @override
  Widget build(BuildContext context) {
    final tasks = widget.tasks;
    final count = done.length;
    final t = AppThemeTokens.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('冲刺清单 · 已完成 $count/${tasks.length}',
          style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      LinearProgressIndicator(
          value: count / tasks.length,
          color: t.primaryFill,
          backgroundColor: t.divider),
      const SizedBox(height: 8),
      for (final (i, task) in tasks.indexed)
        Row(children: [
          Expanded(
              child: CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            activeColor: t.primaryFill,
            checkColor: t.onPrimaryFill,
            title: Text(task),
            value: done.contains(i),
            onChanged: (v) {
              setState(() {
                if (v == true) {
                  done.add(i);
                } else {
                  done.remove(i);
                }
              });
              widget.record(done.toList()..sort());
            },
          )),
          if (widget.ask != null && TickerMode.valuesOf(context).enabled)
            IconButton(
                tooltip: '学习第 ${i + 1} 项',
                icon: const Icon(AppIcons.play),
                onPressed: () => widget.ask!(i)),
        ]),
    ]);
  }
}
