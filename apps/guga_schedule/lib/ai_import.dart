import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:timetable/timetable.dart';

import 'features/workspaces/workspace.dart';
import 'glass_dock.dart';
import 'ios.dart';

/// 交给任意 AI 的提示词：带上作息、教学周和今天的日期，
/// AI 才能把钟点换成节次、把「下周三」换成具体日期。
String aiImportPrompt(LocalTerm t) {
  final today = schoolToday();
  return [
    '请识别我发给你的课程安排（课表截图、照片或通知文字），整理成下面格式的 JSON。只输出一个 ```json 代码块，不要任何解释。',
    '',
    '{"courses":[{"name":"高等数学","weekday":1,"start_section":1,"end_section":2,"weeks":[1,2,3,4],"date":"","teacher":"张老师","location":"一教101"}]}',
    '',
    '规则：',
    '- weekday：周一=1，周二=2，……，周日=7',
    '- start_section / end_section：第几节到第几节，从 1 开始；只有钟点时按下面的作息换算',
    '- weeks：上课的教学周，逐个列出整数，例如「1-8 周单周」写 [1,3,5,7]',
    '- 只上一次、给的是具体日期（如「12 月 10 日」「下周三」）时，date 写成 YYYY-MM-DD，weekday 和 weeks 可以不写',
    '- 同一门课的每个上课时间单独写一条',
    '- teacher、location 没有就写空字符串',
    '- 看不清的课程直接跳过，不要猜',
    '',
    '今天是 ${calendarDate(today)}，周${timetableWeekdayNames[today.weekday - 1]}。',
    '开学第一周从 ${calendarDate(timetableWeekStartForPage(t.start, 0))} 开始，本学期共 ${t.weeks} 个教学周。',
    '我的作息：',
    for (var i = 0; i < t.starts.length; i++)
      '第 ${i + 1} 节 ${t.starts[i]}-${t.ends[i]}',
  ].join('\n');
}

/// 从 AI 回复里取出课程：优先代码块，其次第一个括号到最后一个括号。
/// 结果是手动课程，追加到当前课表，不动教务导入的课。
List<CustomCourseDraft> parseAiReply(String reply, LocalTerm t) {
  final body =
      RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(reply)?[1] ?? reply;
  final from = body.indexOf(RegExp(r'[\[{]'));
  if (from < 0) {
    throw const FormatException('回复里没有课程 JSON，请让 AI 按提示词重新输出');
  }
  final to = math.max(body.lastIndexOf('}'), body.lastIndexOf(']'));
  final Object? data;
  try {
    // 回复被截断时没有收尾括号，整段交给解码器以报「不完整」。
    data = jsonDecode(body.substring(from, to < from ? null : to + 1));
  } on FormatException {
    throw const FormatException('AI 回复的 JSON 不完整，请让它重新输出完整代码块');
  }
  final rows = data is Map ? data['courses'] : data;
  if (rows is! List || rows.isEmpty) {
    throw const FormatException('没有识别到课程，请换一张更清晰的图或补充文字');
  }
  final firstMonday = timetableWeekStartForPage(t.start, 0);
  int? integer(Object? v) => int.tryParse(v?.toString() ?? '');
  String? optional(Object? v) =>
      v is String && v.trim().isNotEmpty ? v.trim() : null;
  return [
    for (final (i, row) in rows.indexed)
      () {
        if (row is! Map) {
          throw FormatException('第 ${i + 1} 条不是课程，请让 AI 重新输出');
        }
        final name = optional(row['name']);
        final label = name == null ? '第 ${i + 1} 条课程' : '「$name」';
        if (name == null) throw FormatException('$label缺少名称');
        var weekday = integer(row['weekday']);
        var weeks = [
          for (final w in row['weeks'] is List ? row['weeks'] as List : [])
            ?integer(w),
        ];
        if (DateTime.tryParse(optional(row['date']) ?? '') case final d?) {
          final days = DateTime.utc(d.year, d.month, d.day)
              .difference(
                DateTime.utc(
                  firstMonday.year,
                  firstMonday.month,
                  firstMonday.day,
                ),
              )
              .inDays;
          weekday = d.weekday;
          weeks = [days < 0 ? 0 : days ~/ 7 + 1];
        }
        final first = integer(row['start_section']),
            last = integer(row['end_section']);
        if (first == null ||
            last == null ||
            first < 1 ||
            last < first ||
            last > t.starts.length) {
          throw FormatException('$label的节次不在 1–${t.starts.length} 节内');
        }
        if (weekday == null || weekday < 1 || weekday > 7 || weeks.isEmpty) {
          throw FormatException('$label缺少星期和上课周，或具体日期');
        }
        if (weeks.any((w) => w < 1 || w > t.weeks)) {
          throw FormatException('$label的时间超出本学期 ${t.weeks} 个教学周');
        }
        return (
          name: name,
          weekday: weekday,
          startSection: first,
          endSection: last,
          weeks: (weeks.toSet().toList()..sort()),
          teacher: optional(row['teacher']),
          location: optional(row['location']),
          note: null,
        );
      }(),
  ];
}

/// 添加课程里的 AI 识别：复制提示词交给任意 AI，粘贴回复，核对后追加为手动课程。
/// 全程只在本机解析，教务导入的课不受影响。
class AiImportPage extends StatefulWidget {
  const AiImportPage(this.store, {super.key});
  final WorkspaceStore store;
  @override
  State<AiImportPage> createState() => _AiImportState();
}

class _AiImportState extends State<AiImportPage> {
  late final revision = widget.store.revision;
  final reply = TextEditingController();
  List<CustomCourseDraft>? found;
  bool saving = false;
  String? error;

  LocalTerm get term => widget.store.book.active;

  @override
  void dispose() {
    reply.dispose();
    super.dispose();
  }

  void edited() => setState(() {
    found = null;
    error = null;
  });

  Future<void> copyPrompt() async {
    await Clipboard.setData(ClipboardData(text: aiImportPrompt(term)));
    if (mounted) showDockToast(context, '提示词已复制');
  }

  Future<void> paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (!mounted) return;
    if (text == null || text.trim().isEmpty) {
      showDockToast(context, '剪贴板里没有文字');
      return;
    }
    reply.text = text;
    edited();
  }

  void recognize() {
    FocusScope.of(context).unfocus();
    try {
      setState(() {
        found = parseAiReply(reply.text, term);
        error = null;
      });
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  Future<void> save() async {
    final drafts = found!;
    setState(() => saving = true);
    try {
      await widget.store.change((b) {
        for (final d in drafts) {
          b.active.saveManual(d);
        }
      }, expected: revision);
      if (!mounted) return;
      final host = Navigator.of(context).context;
      Navigator.pop(context, true);
      if (host.mounted) showDockToast(host, '已添加 ${drafts.length} 门课程');
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          error = widget.store.revision == revision
              ? '保存失败，请重试'
              : '课表已变化，请返回重新打开 AI 识别';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context), scheme = Theme.of(context).colorScheme;
    final drafts = found;
    String detail(CustomCourseDraft d) => [
      '周${timetableWeekdayNames[d.weekday - 1]} 第 ${d.startSection}–${d.endSection} 节',
      weeksLabel(d.weeks),
      ?d.location,
    ].join(' · ');
    final clashes = [
      for (final d in drafts ?? const <CustomCourseDraft>[])
        if (term.overlaps(d) case final o when o.isNotEmpty)
          '「${d.name}」${overlapText(o)}',
    ];
    return PopScope(
      canPop: !saving,
      child: Scaffold(
        backgroundColor: ios.page,
        appBar: AppBar(
          title: const Text('AI 识别课程'),
          backgroundColor: ios.page,
          scrolledUnderElevation: 0,
        ),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 16),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            IosGroup(
              header: '第一步',
              footer: '把提示词和课表截图、照片或通知一起发给豆包、Kimi、DeepSeek 等任意 AI。',
              children: [
                IosRow(
                  icon: Icons.content_copy_rounded,
                  tint: const Color(0xFFAF52DE),
                  title: '复制提示词',
                  subtitle: '已带上今天的日期、作息和 ${term.weeks} 个教学周',
                  onTap: copyPrompt,
                ),
              ],
            ),
            IosGroup(
              header: '第二步',
              footer: '识别出的课会追加为手动课程，教务导入的课不受影响。回复只在本机解析，不会上传。',
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: TextField(
                    key: const ValueKey('guga-ai-reply'),
                    controller: reply,
                    minLines: 5,
                    maxLines: 10,
                    onChanged: (_) => edited(),
                    style: const TextStyle(fontSize: 14, height: 1.4),
                    decoration: InputDecoration.collapsed(
                      hintText: '粘贴 AI 的完整回复',
                      hintStyle: TextStyle(color: ios.secondary),
                    ),
                  ),
                ),
                IosRow(
                  icon: Icons.content_paste_rounded,
                  tint: const Color(0xFF34C759),
                  title: '从剪贴板粘贴',
                  onTap: paste,
                ),
              ],
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(36, 12, 36, 0),
                child: Text(error!, style: TextStyle(color: scheme.error)),
              ),
            if (drafts != null)
              IosGroup(
                header: '识别结果 · ${drafts.length} 门',
                footer: clashes.isEmpty
                    ? null
                    : '${clashes.join('\n')}\n冲突的课仍会添加，课表上显示为橙色冲突块，点开可以调整或删除。',
                children: [
                  for (final d in drafts)
                    IosRow(
                      title: d.name,
                      subtitle: detail(d),
                      trailing: term.overlaps(d).isEmpty
                          ? null
                          : const Text(
                              '冲突',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFFFF9500),
                              ),
                            ),
                    ),
                ],
              ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: ListenableBuilder(
              listenable: reply,
              builder: (context, _) => FilledButton(
                key: const ValueKey('guga-ai-action'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: saving || reply.text.trim().isEmpty
                    ? null
                    : drafts == null
                    ? recognize
                    : save,
                child: Text(
                  saving
                      ? '添加中…'
                      : drafts == null
                      ? '识别'
                      : '添加 ${drafts.length} 门课程',
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
