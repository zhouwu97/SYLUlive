import 'dart:math' show max;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../theme/app_motion.dart';
import '../../theme/app_theme_tokens.dart';
import 'agent_surface.dart';
import 'lesson.dart';

class LessonQuiz extends StatefulWidget {
  const LessonQuiz({
    super.key,
    required this.questions,
    this.exam = false,
    this.onContinue,
    this.onQuestion,
    this.onFocus,
    this.onSimilar,
    this.nextLabel,
    this.initialMistakes,
    this.onComplete,
  });

  final List<LessonQuestion> questions;
  final bool exam;
  final void Function(int score, int total, List<int> mistakes)? onContinue;

  /// 只在模型生成的测验中提供。回练仍使用原题号，提示不传已选项。
  final void Function(int index, bool hint, int? choice)? onQuestion;
  final ValueChanged<int?>? onFocus;
  final ValueChanged<int>? onSimilar;
  final String? nextLabel;

  /// null 表示尚未完成首轮，空列表表示首轮全对。题号从 0 开始。
  final List<int>? initialMistakes;
  final ValueChanged<List<int>>? onComplete;

  @override
  State<LessonQuiz> createState() => _LessonQuizState();
}

enum _Mode { test, practice, review, result }

class _LessonQuizState extends State<LessonQuiz> {
  late _Mode _mode;
  List<int>? _mistakes;
  final _answers = <int, int>{};
  final _reviewPicks = <int, int>{};
  final _questionKeys = <int, GlobalKey>{};
  bool _reviewPractice = false;
  final _feedback = GlobalKey();
  String? _lastResult;
  int _position = 0;
  bool _expanded = true;
  bool _previousOpen = false;

  int get _total => widget.questions.length;
  bool get _paper =>
      widget.exam && (_mode == _Mode.test || _mode == _Mode.practice);
  bool get _subset =>
      _mode == _Mode.practice ||
      (_review || _mode == _Mode.result) && _reviewPractice;
  int get _count => _subset ? _mistakes!.length : _total;
  int _index(int position) => _subset ? _mistakes![position] : position;
  int get _current => _index(_position);
  bool get _review => _mode == _Mode.review;
  int get _score => _total - _mistakes!.length;
  int get _correct => _answers.entries
      .where((e) => e.value == widget.questions[e.key].correct)
      .length;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  @override
  void didUpdateWidget(LessonQuiz oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 流式回答和保存成绩都会重建父组件。相同题目需保留当前页和解析。
    final previous = oldWidget.questions;
    if (oldWidget.exam != widget.exam ||
        previous.length != _total ||
        widget.questions.indexed.any((item) {
          final (index, q) = item;
          final old = previous[index];
          return q.question != old.question ||
              q.correct != old.correct ||
              q.explanation != old.explanation ||
              !listEquals(q.answers, old.answers);
        }) ||
        (!listEquals(oldWidget.initialMistakes, widget.initialMistakes) &&
            !listEquals(_mistakes, widget.initialMistakes))) {
      _restore();
    }
  }

  void _restore() {
    _mistakes = widget.initialMistakes;
    _reviewPicks.clear();
    _reviewPractice = false;
    _answers.clear();
    _lastResult = null;
    _mode = _mistakes == null ? _Mode.test : _Mode.result;
    _position = 0;
    _expanded = true;
    _previousOpen = false;
  }

  void _show(_Mode mode, [int position = 0]) {
    setState(() {
      if (_mode != mode) _answers.clear();
      _mode = mode;
      _position = position;
      _expanded = true;
      _previousOpen = false;
    });
    widget.onFocus?.call(mode == _Mode.result || _paper ? null : _current);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(context,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
          duration: AppMotion.duration(context, AppMotion.fast),
          curve: AppMotion.standard);
    });
  }

  void _next() {
    if (_review) {
      _show(_mode, _position + 1);
    } else if (_answers.length == _count) {
      _show(_Mode.result);
    } else {
      var next = _position;
      do {
        next = (next + 1) % _count;
      } while (_answers.containsKey(_index(next)));
      _show(_mode, next);
    }
  }

  void _revealFeedback() {
    // 整题放得下就把下一题也露出来。解析过长时停在判定处，保留答题上下文。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final feedback = _feedback.currentContext;
      if (feedback == null) return;
      final viewport = Scrollable.maybeOf(feedback)?.position.viewportDimension;
      if (viewport == null) return;
      final target = context.size!.height <= viewport ? context : feedback;
      Scrollable.ensureVisible(target,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          duration: AppMotion.duration(target, AppMotion.fast),
          curve: AppMotion.standard);
    });
  }

  void _choose(int index, int choice) {
    if (!_paper && _answers.containsKey(index)) return;
    widget.onFocus?.call(index);
    setState(() => _answers[index] = choice);
    if (_paper) return;
    _revealFeedback();
    if (_answers.length == _count) _grade();
  }

  void _submit() {
    if (!_paper || _answers.length != _count) return;
    _grade();
    _show(_Mode.result);
  }

  void _grade() {
    // 整卷可逐题核对刚提交的选择，持久化和续课始终使用首轮错题。
    final first = _mistakes == null;
    if (widget.exam || first) {
      _reviewPractice = _mode == _Mode.practice;
      _reviewPicks
        ..clear()
        ..addAll(_answers);
    }
    if (_mode == _Mode.practice) {
      _lastResult = '本轮回练答对 $_correct / $_count 题';
      return;
    }
    if (first) {
      _mistakes = List.unmodifiable([
        for (var i = 0; i < _total; i++)
          if (_answers[i] != widget.questions[i].correct) i,
      ]);
    } else {
      _lastResult = '本次重测答对 $_correct / $_total 题';
    }
    if (first || !widget.exam) widget.onComplete?.call(_mistakes!);
  }

  @override
  Widget build(BuildContext context) {
    if (_total == 0) return const SizedBox.shrink();
    final t = AppThemeTokens.of(context);
    final label = switch (_mode) {
      _Mode.practice => '回练错题',
      _Mode.review => '复习解析',
      _ => widget.exam ? '整卷测验' : '随堂测试',
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(label,
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      height: 1.45,
                      color: t.textPrimary)),
            ),
          ),
          if (_mode != _Mode.result && !_paper)
            PopupMenuButton<int>(
              tooltip: '选择题目',
              color: t.card,
              surfaceTintColor: Colors.transparent,
              icon: Icon(Icons.format_list_numbered_rounded,
                  color: t.textPrimary),
              initialValue: _position,
              onSelected: (position) => _show(_mode, position),
              itemBuilder: (_) => [
                for (var i = 0; i < _count; i++)
                  PopupMenuItem(value: i, child: Text(_itemLabel(_index(i)))),
              ],
            ),
        ]),
        if (_mode == _Mode.result)
          ..._result(t)
        else if (_paper)
          ..._exam(t)
        else
          ..._question(t),
      ],
    );
  }

  bool _gradedCorrect(int index) => _reviewPicks.containsKey(index)
      ? _reviewPicks[index] == widget.questions[index].correct
      : !_mistakes!.contains(index);

  bool? _outcome(int index) {
    if (_review || _mode == _Mode.result) return _gradedCorrect(index);
    final pick = _answers[index];
    return pick == null ? null : pick == widget.questions[index].correct;
  }

  String _itemLabel(int index) {
    final state = switch (_outcome(index)) {
      true => '答对',
      false => '答错',
      null => '待作答',
    };
    return '第 ${index + 1} 题 · $state';
  }

  ButtonStyle get _primaryButton => agentButton(context).copyWith(
        minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
      );

  ButtonStyle _secondaryButton(AppThemeTokens t) => OutlinedButton.styleFrom(
        foregroundColor: t.textPrimary,
        side: BorderSide(color: t.divider),
        shape: const StadiumBorder(),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.padded,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        minimumSize: const Size(0, 40),
        textStyle: Theme.of(context)
            .textTheme
            .labelLarge
            ?.copyWith(fontSize: 14, height: 1.4, fontWeight: FontWeight.w500),
      );

  bool get _latest => widget.exam && _lastResult != null;

  List<Widget> _progress(AppThemeTokens t) {
    final answered = _review ? _position + 1 : _answers.length;
    final muted = TextStyle(color: t.textSecondary, fontSize: 14, height: 1.5);
    return [
      const SizedBox(height: 6),
      Wrap(
          spacing: 12,
          runSpacing: 4,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text('${_review ? '复习' : '已答'} $answered / $_count 题',
                style: muted),
            if (_paper)
              Text('交卷前可改选', style: muted)
            else if (!_latest)
              Text(_review ? '首次答对 $_score 题' : '答对 $_correct 题', style: muted),
          ]),
      const SizedBox(height: 10),
      LinearProgressIndicator(
        value: answered / _count,
        semanticsLabel: _review ? '复习进度' : '作答进度',
        minHeight: 3,
        borderRadius: BorderRadius.circular(2),
        color: t.primaryFill,
        backgroundColor: t.divider,
      ),
    ];
  }

  List<Widget> _prompt(AppThemeTokens t, int index, bool? outcome) {
    final q = widget.questions[index];
    return [
      const SizedBox(height: 22),
      Semantics(
        liveRegion: !_paper,
        header: true,
        child: Text('${index + 1}. ${q.question}',
            style: TextStyle(
                fontSize: 17,
                height: 1.6,
                fontWeight: FontWeight.w600,
                color: t.textPrimary)),
      ),
      const SizedBox(height: 16),
      for (var i = 0; i < q.answers.length; i++) ...[
        if (i > 0) const SizedBox(height: 10),
        _option(t, index, i, outcome),
      ],
    ];
  }

  List<Widget> _ask(AppThemeTokens t, int index, {required bool hint}) {
    final ask = widget.onQuestion;
    if (ask == null || !TickerMode.valuesOf(context).enabled) return const [];
    final choice = hint ? null : (_review ? _reviewPicks : _answers)[index];
    return [
      const SizedBox(height: 12),
      Align(
        alignment: Alignment.centerRight,
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          if (!hint && _outcome(index) == false && widget.onSimilar != null)
            OutlinedButton(
              style: _secondaryButton(t),
              onPressed: () => widget.onSimilar!(index),
              child: const Text('换一道'),
            ),
          OutlinedButton.icon(
            style: _secondaryButton(t),
            icon: Icon(
                hint
                    ? Icons.lightbulb_outline_rounded
                    : Icons.chat_bubble_outline_rounded,
                size: 17),
            label: Text(hint ? '给我提示' : '追问本题'),
            onPressed: () => ask(index, hint, choice),
          ),
        ]),
      ),
    ];
  }

  // 联题可能共用条件。只回看本组未同屏的前题题干，不带选项、选择和解析。
  List<Widget> _previousPrompts(AppThemeTokens t, List<int> visible) {
    final last = visible.fold(0, max);
    final shown = visible.toSet();
    final hidden = [
      for (var i = 0; i < last; i++)
        if (!shown.contains(i)) '${i + 1}. ${widget.questions[i].question}',
    ];
    if (hidden.isEmpty) return const [];
    return [
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: Semantics(
          expanded: _previousOpen,
          child: TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: t.textSecondary),
            onPressed: () => setState(() => _previousOpen = !_previousOpen),
            icon: Icon(_previousOpen ? Icons.expand_less : Icons.expand_more),
            label: Text(_previousOpen ? '收起前题题干' : '查看前题题干'),
          ),
        ),
      ),
      if (_previousOpen)
        Text(hidden.join('\n\n'),
            style:
                TextStyle(color: t.textSecondary, fontSize: 15, height: 1.6)),
    ];
  }

  List<Widget> _exam(AppThemeTokens t) {
    final indices = List.generate(_count, _index);
    final missing = indices.where((i) => !_answers.containsKey(i)).firstOrNull;
    return [
      ..._progress(t),
      if (_subset) ..._previousPrompts(t, indices),
      for (final index in indices) ...[
        if (index != indices.first) Divider(height: 24, color: t.divider),
        Column(
          key: _questionKeys.putIfAbsent(index, GlobalKey.new),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ..._prompt(t, index, null),
            ..._ask(t, index, hint: true),
          ],
        ),
      ],
      if (missing != null)
        TextButton(
          style: TextButton.styleFrom(foregroundColor: t.textPrimary),
          onPressed: () => Scrollable.ensureVisible(
              _questionKeys[missing]!.currentContext!,
              duration: AppMotion.duration(context, AppMotion.fast),
              curve: AppMotion.standard),
          child: Text('还有 ${_count - _answers.length} 题未答，前往第 ${missing + 1} 题',
              textAlign: TextAlign.center),
        ),
      SizedBox(height: missing == null ? 22 : 8),
      FilledButton(
        style: _primaryButton,
        onPressed: missing == null ? _submit : null,
        child: const Text('交卷查看成绩', textAlign: TextAlign.center),
      ),
      if (_mistakes != null) ...[
        const SizedBox(height: 12),
        OutlinedButton(
            style: _secondaryButton(t),
            onPressed: () => _show(_Mode.result),
            child: Text(_answers.isEmpty ? '返回成绩' : '放弃本轮，返回成绩')),
      ],
    ];
  }

  List<Widget> _question(AppThemeTokens t) {
    final index = _current;
    final q = widget.questions[index];
    final outcome = _outcome(index);
    final complete = _answers.length == _count;
    final first = _review && !_latest;
    return [
      ..._progress(t),
      if (_mode == _Mode.practice || _review) ..._previousPrompts(t, [index]),
      ..._prompt(t, index, outcome),
      if (outcome != null) ...[
        const SizedBox(height: 16),
        LayoutBuilder(
            key: _feedback,
            builder: (context, box) {
              final split = box.maxWidth <
                  MediaQuery.textScalerOf(context).scale(15) * 11.5;
              return Wrap(
                spacing: 12,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      outcome
                          ? (first ? '首次答对' : '回答正确')
                          : '${first ? '首次答错' : '回答有误'}${split ? '\n' : '，'}正确答案是 ${_letter(q.correct)}',
                      style: TextStyle(
                          color: outcome ? t.success : t.error,
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                          height: 1.5),
                    ),
                  ),
                  OutlinedButton.icon(
                    style: _secondaryButton(t),
                    onPressed: () {
                      setState(() => _expanded = !_expanded);
                      if (_expanded) _revealFeedback();
                    },
                    iconAlignment: IconAlignment.end,
                    icon: Icon(
                        _expanded
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        size: 18),
                    label: Text(_expanded ? '收起解析' : '展开解析'),
                  ),
                ],
              );
            }),
        if (_expanded) ...[
          const SizedBox(height: 10),
          Text(q.explanation,
              style:
                  TextStyle(fontSize: 16, height: 1.75, color: t.textPrimary)),
        ],
      ],
      ..._ask(t, index, hint: outcome == null),
      if (outcome != null) ...[
        if (!_review || _position + 1 < _count) ...[
          const SizedBox(height: 22),
          FilledButton(
            style: _primaryButton,
            onPressed: _next,
            child: Text(complete ? '查看成绩' : '下一题'),
          ),
        ],
      ],
      if (_review || (_mistakes != null && !complete)) ...[
        const SizedBox(height: 12),
        OutlinedButton(
            style: _secondaryButton(t),
            onPressed: () => _show(_Mode.result),
            child: const Text('返回成绩')),
      ],
      if (outcome != null) const SizedBox(height: 16),
    ];
  }

  String _letter(int index) => String.fromCharCode(65 + index);

  Widget _option(AppThemeTokens t, int index, int i, bool? outcome) {
    final q = widget.questions[index];
    final selected = (_review ? _reviewPicks : _answers)[index] == i;
    final correct = outcome != null && i == q.correct;
    final mark = correct
        ? t.success
        : selected
            ? (_paper ? t.primaryFill : t.error)
            : null;
    final letter = _letter(i);
    final fontSize = MediaQuery.textScalerOf(context).scale(16);
    final shape = RoundedRectangleBorder(
      side: BorderSide(color: mark?.withValues(alpha: .28) ?? t.divider),
      borderRadius: BorderRadius.circular(14),
    );
    final action = outcome == null ? () => _choose(index, i) : null;
    final state = correct
        ? '，正确答案'
        : selected
            ? (_paper ? '，已选' : '，回答有误')
            : '';
    return Semantics(
      key: ValueKey('lesson-option-$i'),
      button: true,
      enabled: action != null,
      selected: selected,
      onTap: action,
      excludeSemantics: true,
      label: '$letter，${q.answers[i]}$state',
      child: Material(
        color: mark?.withValues(alpha: .07) ?? Colors.transparent,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          onTap: action,
          child: Container(
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.all(14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: fontSize,
                child: Text(letter,
                    style: TextStyle(
                        color: mark ?? t.textSecondary,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        height: 1.5)),
              ),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(q.answers[i],
                      style: TextStyle(
                          fontSize: 16, height: 1.5, color: t.textPrimary))),
              if (mark != null) ...[
                const SizedBox(width: 8),
                SizedBox(
                  height: fontSize * 1.5,
                  child: Icon(
                      _paper
                          ? Icons.radio_button_checked
                          : correct
                              ? Icons.check_rounded
                              : Icons.close_rounded,
                      size: 22,
                      color: mark),
                ),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  List<Widget> _result(AppThemeTokens t) {
    final mistakes = _mistakes!;
    return [
      const SizedBox(height: 22),
      Semantics(
        liveRegion: true,
        child: Text('首次答对 $_score / $_total 题',
            style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 18,
                height: 1.5,
                color: t.textPrimary)),
      ),
      if (_lastResult != null) ...[
        const SizedBox(height: 8),
        Text(_lastResult!,
            style: TextStyle(fontSize: 16, height: 1.6, color: t.textPrimary)),
      ],
      const SizedBox(height: 10),
      Text(
          mistakes.isEmpty
              ? '全部答对'
              : '首轮答错了第 ${mistakes.map((i) => i + 1).join('、')} 题',
          style: TextStyle(fontSize: 15, height: 1.6, color: t.textSecondary)),
      if (widget.exam) ...[
        const SizedBox(height: 18),
        Text(_latest ? '本轮逐题核对' : '逐题核对',
            style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: t.textPrimary)),
        const SizedBox(height: 8),
        Wrap(spacing: 10, runSpacing: 8, children: [
          for (var i = 0; i < _count; i++)
            OutlinedButton(
              style: _secondaryButton(t).copyWith(
                  foregroundColor: WidgetStatePropertyAll(
                      _gradedCorrect(_index(i)) ? t.success : t.error)),
              onPressed: () => _show(_Mode.review, i),
              child: Text(_itemLabel(_index(i))),
            ),
        ]),
      ],
      const SizedBox(height: 18),
      Wrap(spacing: 10, runSpacing: 8, children: [
        if (mistakes.isNotEmpty)
          OutlinedButton(
              style: _secondaryButton(t),
              onPressed: () => _show(_Mode.practice),
              child: const Text('回练错题')),
        OutlinedButton(
            style: _secondaryButton(t),
            onPressed: () => _show(_Mode.review),
            child: const Text('复习解析')),
        OutlinedButton(
            style: _secondaryButton(t),
            onPressed: () => _show(_Mode.test),
            child: const Text('重新测试')),
      ]),
      if (widget.onContinue != null) ...[
        const SizedBox(height: 18),
        FilledButton(
          style: _primaryButton,
          onPressed: () => widget.onContinue!(_score, _total, mistakes),
          child:
              Text(widget.nextLabel ?? '带成绩继续下一课', textAlign: TextAlign.center),
        ),
      ],
    ];
  }
}
