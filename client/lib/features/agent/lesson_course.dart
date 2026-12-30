import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../platform/contracts/preferences_store.dart';
import '../../providers/auth_provider.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/glass_capsule.dart';
import 'agent_answer.dart';
import 'agent_icon.dart';
import 'agent_surface.dart';
import 'agent_store.dart';
import 'lesson_examples.dart';
import 'lesson_quiz.dart';

const _oscillator = '''
{@state g=12}{@state phase=0}
<slider label="环路增益（十分之一）" min={5} max={16} step={1} bind:value={g}/>
<slider label="每圈相移" unit="°" min={0} max={360} step={30} bind:value={phase}/>
<plot x={[0,6]} y={[-18,18]} curves={[{fn:x=>Math.pow(g/10,x)*Math.cos(phase*x*Math.PI/180),label:"同相分量"}]}/>
<text>环路增益 {g/10}。横轴为绕行圈数，只读整数点。第 6 圈的同相分量约为 {Math.round(100*Math.pow(g/10,6)*Math.cos(phase*6*Math.PI/180))/100}。</text>
<text>{phase%360!=0?"相位条件不满足，改变相移再试。":g>10?"小信号能增长。实际电路会限幅，等幅时有效增益回到 1。":g==10?"理想等幅条件，不保证能从噪声起振。":"信号逐圈衰减。"}</text>
<button onClick={()=>g=12}>增益恢复 1.2</button>
''';

const _mixer = '''
{@state lo=1455}
<slider label="本振频率" unit="kHz" min={500} max={1600} step={5} bind:value={lo}/>
<chart type="bar" labels={["差频","和频"]} series={[{label:"频率",values:[Math.abs(lo-1000),lo+1000]}]} unit="kHz"/>
<text>固定射频 1 MHz = 1000 kHz。差频 |{lo} - 1000| = {Math.abs(lo-1000)} kHz，和频为 {lo+1000} kHz。</text>
<text>{Math.abs(lo-1000)==455?"正好落在 455 kHz 中频。":"调到 455 kHz 中频。试试比射频低的本振。"}</text>
<button onClick={()=>lo=1455}>恢复 1455 kHz</button>
''';

String _workedExample(int index) => [
      for (final (i, step) in campusLessons[index].steps.indexed)
        '**${i + 1}.** $step'
    ].join('\n\n');

String lessonText(int index, {bool showExample = true}) {
  final lesson = campusLessons[index];
  final lab = switch (lesson.lab) {
    'oscillator' => _oscillator,
    'mixer' => _mixer,
    _ => '<lab kind="${lesson.lab}"/>'
  };
  return [
    lesson.overview,
    '```figure\n$lab\n```',
    if (showExample) ...['### 例题拆解', _workedExample(index)],
    '### 公式小抄',
    for (final formula in lesson.formulas) '• $formula',
  ].join('\n\n');
}

String _score(int i, List<int> missed) {
  final n = campusLessons[i].questions.length;
  return '首轮 ${n - missed.length}/$n';
}

class LessonBody extends StatelessWidget {
  const LessonBody(this.index,
      {super.key,
      this.standalone = false,
      required this.results,
      required this.complete,
      required this.next,
      required this.plan});
  final int index;
  final bool standalone;
  final Map<int, List<int>> results;
  final ValueChanged<List<int>> complete;
  final ValueChanged<int>? next;
  final VoidCallback? plan;

  @override
  Widget build(BuildContext context) {
    final missed = results[index - 1];
    final last = index + 1 == campusLessons.length;
    final t = AppThemeTokens.of(context);
    final l = campusLessons[index];
    final muted = TextStyle(fontSize: 14, height: 1.5, color: t.textSecondary);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!standalone)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text('高频电路 · 本机自编', style: muted),
              if (plan != null)
                OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                        foregroundColor: t.textPrimary,
                        minimumSize: const Size(0, 44),
                        visualDensity: VisualDensity.standard,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        side: BorderSide(color: t.divider)),
                    onPressed: plan,
                    icon: const AgentIcon(AgentIcons.menu, size: 18),
                    label: const Text('复习清单')),
            ],
          ),
        ),
      if (missed != null) ...[
        if (missed.isEmpty)
          Text('上节课 ${_score(index - 1, missed)}，全部答对。', style: muted)
        else
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(
                '上节课 ${_score(index - 1, missed)} · 回顾 ${missed.length} 个易错点'),
            children: [
              for (final m in missed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                      '${m + 1}. ${campusLessons[index - 1].questions[m].question}'),
                  subtitle: Padding(
                      padding: const EdgeInsets.only(top: 6, bottom: 10),
                      child: Text(
                          campusLessons[index - 1].questions[m].explanation,
                          style: muted)),
                ),
            ],
          ),
        const SizedBox(height: 20),
      ],
      Text(
          '第 ${index + 1} / ${campusLessons.length} 课 · ${l.level} · 约 ${l.minutes} 分钟',
          style: muted),
      const SizedBox(height: 8),
      _LessonHeading(l.title),
      const SizedBox(height: 12),
      AgentAnswer(lessonText(index, showExample: index >= 4), streaming: false),
      if (index < 4) ...[
        const SizedBox(height: 20),
        ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          childrenPadding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
          backgroundColor: t.surfaceMuted,
          collapsedBackgroundColor: t.surfaceMuted,
          shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(16))),
          collapsedShape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(16))),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          title: Text('分步例题',
              style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: t.textPrimary)),
          subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('用实验初始值复习计算过程', style: muted)),
          children: [AgentAnswer(_workedExample(index), streaming: false)],
        ),
      ],
      const SizedBox(height: 28),
      LessonQuiz(
        key: ValueKey(index),
        questions: campusLessons[index].questions,
        initialMistakes: results[index],
        onComplete: complete,
        nextLabel: last ? '查看六课复盘' : '带成绩进入第 ${index + 2} 课',
        onContinue: next == null
            ? null
            : (_, __, ___) {
                if (last) {
                  plan?.call();
                } else {
                  next!(index + 1);
                }
              },
      ),
    ]);
  }
}

/// 手动勾选按本机身份保存，测验成绩由当前页面或助手对话管理。
class LessonCourse extends StatefulWidget {
  const LessonCourse({super.key, this.results, this.temporary = false});
  final Map<int, List<int>>? results;
  final bool temporary;
  @override
  State<LessonCourse> createState() => _LessonCourseState();
}

enum _Checks { loading, ready, saving, readError, writeError }

(int?, int?) _identity(AuthProvider? auth) => (
      auth?.isLoggedIn == true ? auth?.user?.id : null,
      auth?.accountSessionEpoch
    );

class _LessonCourseState extends State<LessonCourse> {
  late final results = {...?widget.results};
  late final (int?, int?) owner;
  late final AppPreferencesStore prefs;
  final manual = <int, bool>{};
  _Checks checks = _Checks.ready;
  String get storageKey => AgentStore.lessonChecksKey(owner.$1);
  Set<int> get done => {
        for (var i = 0; i < campusLessons.length; i++)
          if (manual[i] ?? results.containsKey(i)) i
      };
  int? chapter;

  @override
  void initState() {
    super.initState();
    owner = _identity(context.read<AuthProvider?>());
    if (!widget.temporary) restore();
  }

  Future<void> restore() async {
    setState(() => checks = _Checks.loading);
    try {
      final store = await AppPreferencesStore.getInstance();
      final saved = store.getStringList(storageKey) ?? const <String>[];
      if (!mounted) return;
      prefs = store;
      // 正课号表示勾选，负课号表示手动取消。未操作的课随首轮成绩自动勾选。
      for (var i = 0; i < campusLessons.length; i++) {
        if (saved.contains('-${i + 1}')) {
          manual[i] = false;
        } else if (saved.contains('${i + 1}')) {
          manual[i] = true;
        }
      }
      setState(() => checks = _Checks.ready);
    } catch (_) {
      if (mounted) setState(() => checks = _Checks.readError);
    }
  }

  Future<void> save() async {
    setState(() => checks = _Checks.saving);
    bool saved;
    try {
      saved = await prefs.setStringList(storageKey, [
        for (final e in manual.entries) '${e.value ? e.key + 1 : -(e.key + 1)}',
      ]);
    } catch (_) {
      saved = false;
    }
    if (mounted) {
      setState(() => checks = saved ? _Checks.ready : _Checks.writeError);
    }
  }

  void mark(int i, bool value) {
    setState(() => manual[i] = value);
    if (!widget.temporary) save();
  }

  void open(int i) {
    if (widget.results != null) {
      Navigator.pop(context, i);
      return;
    }
    // 图解的 PopScope 先处理全屏返回，退出章节时才消耗这一层本地历史。
    if (chapter == null) {
      ModalRoute.of(context)!
          .addLocalHistoryEntry(LocalHistoryEntry(onRemove: () {
        if (mounted) setState(() => chapter = null);
      }));
    }
    setState(() => chapter = i);
  }

  Future<void> copy() async {
    final completed = done;
    final outline = [
      '高频电路 · 自编复习提纲',
      for (final (i, l) in campusLessons.indexed) ...[
        '${completed.contains(i) ? "[x]" : "[ ]"} ${i + 1}. ${l.title}（${l.minutes} 分钟）',
        ...l.formulas,
        if (results[i] case final missed?) ...[
          _score(i, missed),
          for (final n in missed) '复习 ${n + 1} · ${l.questions[n].explanation}',
        ],
      ],
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: outline));
    if (mounted) AppFeedback.success('已复制六课提纲和复盘', context: context);
  }

  @override
  Widget build(BuildContext context) => AgentPageTheme(builder: _page);

  Widget _page(BuildContext context) {
    if (context.select<AuthProvider?, (int?, int?)>(_identity) != owner) {
      return const Scaffold(
        appBar: AgentToolbar(title: '互动复习'),
        body: SafeArea(child: Center(child: Text('账号已切换，请重新打开复习清单。'))),
      );
    }
    final c = chapter;
    final t = AppThemeTokens.of(context);
    return Scaffold(
      appBar: AgentToolbar(
        title: c == null ? '互动复习' : '高频电路',
        subtitle: c == null ? null : '本机自编',
        height: c == null ? 60 : AgentToolbar.twoLineHeight(context),
        trailing: GlassCapsuleButton(
          onPressed: checks == _Checks.loading ? null : copy,
          tooltip: '复制提纲',
          icon: AgentIcon(AgentIcons.copy,
              color:
                  checks == _Checks.loading ? t.textDisabled : t.textPrimary),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: SingleChildScrollView(
              key:
                  c == null ? const PageStorageKey('lesson-plan') : ValueKey(c),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
              child: c != null
                  ? LessonBody(c,
                      key: ValueKey(c),
                      standalone: true,
                      results: results,
                      complete: (m) => setState(() => results[c] = m),
                      next: open,
                      plan: () => Navigator.maybePop(context))
                  : _plan(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _plan(BuildContext context) {
    final completed = done;
    final loading = checks == _Checks.loading;
    final canMark = checks == _Checks.ready || checks == _Checks.writeError;
    final minutes = campusLessons.indexed
        .where((e) => !completed.contains(e.$1))
        .fold(0, (n, e) => n + e.$2.minutes);
    final t = AppThemeTokens.of(context);
    final hint = TextStyle(fontSize: 14, height: 1.55, color: t.textSecondary);
    final heading = TextStyle(
        fontSize: 17,
        height: 1.45,
        fontWeight: FontWeight.w600,
        color: t.textPrimary);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const _LessonHeading('高频电路'),
      const SizedBox(height: 8),
      Text('本机自编，离线可学。每课含实验和 8 道题。', style: hint),
      const SizedBox(height: 20),
      if (checks == _Checks.readError)
        TextButton(onPressed: restore, child: const Text('未能读取勾选记录，点此重试'))
      else if (checks == _Checks.writeError)
        TextButton(onPressed: save, child: const Text('勾选未保存，点此重试')),
      if (loading)
        Text('正在读取勾选记录', style: hint)
      else
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 4,
          children: [
            Text('已完成 ${completed.length}/${campusLessons.length} 课',
                style: hint.copyWith(
                    color: t.textPrimary, fontWeight: FontWeight.w600)),
            Text(minutes == 0 ? '全部完成' : '剩余约 $minutes 分钟', style: hint),
          ],
        ),
      const SizedBox(height: 10),
      LinearProgressIndicator(
          value: loading ? null : completed.length / campusLessons.length,
          semanticsLabel: '复习进度',
          minHeight: 4,
          borderRadius: BorderRadius.circular(2),
          color: t.primaryFill,
          backgroundColor: t.divider),
      for (final (i, l) in campusLessons.indexed) ...[
        if (i == 0 || i == 1 || i == 4)
          Padding(
            padding: const EdgeInsets.only(top: 26, bottom: 6),
            child: Semantics(
                header: true,
                child: Text(
                    switch (i) { 0 => '先打基础', 1 => '重点计算', _ => '综合应用' },
                    style: heading)),
          )
        else
          Divider(indent: 52, height: 1, color: t.divider),
        Row(children: [
          Checkbox(
              value: completed.contains(i),
              semanticLabel: '完成第 ${i + 1} 课',
              visualDensity: VisualDensity.standard,
              materialTapTargetSize: MaterialTapTargetSize.padded,
              shape: const CircleBorder(),
              side: BorderSide(color: t.textSecondary, width: 1.5),
              activeColor: t.primaryFill,
              checkColor: t.onPrimaryFill,
              onChanged: canMark ? (v) => mark(i, v!) : null),
          Expanded(
            child: InkWell(
              onTap: () => open(i),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 13, 0, 13),
                child: Row(children: [
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text('${i + 1}. ${l.title}',
                            style: TextStyle(
                                fontSize: 16,
                                height: 1.45,
                                color: t.textPrimary,
                                fontWeight: FontWeight.w500)),
                        const SizedBox(height: 4),
                        Text(
                            '${l.level} · ${l.minutes} 分钟${results[i] == null ? "" : " · ${_score(i, results[i]!)}"}',
                            style: hint),
                      ])),
                  const SizedBox(width: 12),
                  AgentIcon(AgentIcons.right, size: 20, color: t.textSecondary),
                ]),
              ),
            ),
          ),
        ]),
      ],
      const SizedBox(height: 16),
      Text(
          widget.temporary
              ? '临时对话不保存勾选和成绩。'
              : '勾选保存在本机，手动选择优先于测验进度。${widget.results == null ? "退出页面后清除成绩。" : "首轮成绩随对话保留。"}',
          style: hint),
      if (results.isNotEmpty) ...[
        Divider(height: 48, color: t.divider),
        const _LessonHeading('首轮复盘'),
        const SizedBox(height: 12),
        if (results.values.every((m) => m.isEmpty)) const Text('已完成的测验全部答对。'),
        for (final e in results.entries)
          for (final i in e.value)
            ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(top: 6, bottom: 16),
                expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                title: Text('第 ${e.key + 1} 课 · 第 ${i + 1} 题', style: heading),
                subtitle: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(campusLessons[e.key].questions[i].question,
                        style: hint)),
                children: [
                  Text(campusLessons[e.key].questions[i].explanation,
                      style: TextStyle(
                          fontSize: 16, height: 1.65, color: t.textPrimary))
                ]),
      ],
      const SizedBox(height: 24),
      FilledButton.icon(
          style: agentButton(context),
          onPressed: loading ? null : copy,
          icon: const AgentIcon(AgentIcons.copy, size: 19),
          label: const Text('复制提纲和复盘', textAlign: TextAlign.center)),
    ]);
  }
}

class _LessonHeading extends StatelessWidget {
  const _LessonHeading(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Semantics(
      header: true,
      child: Text(title,
          style: TextStyle(
              color: AppThemeTokens.of(context).textPrimary,
              fontSize: 22,
              fontWeight: FontWeight.w700,
              height: 1.35)));
}
