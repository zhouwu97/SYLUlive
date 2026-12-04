import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:timetable/timetable.dart';

import 'features/workspaces/workspace.dart';
import 'glass_dock.dart';
import 'ios.dart';

/// iOS 页面卡片式的添加 / 编辑课程：取消 · 标题 · 添加，字段分组，周次直接点选。
Future<void> showCourseSheet(
  BuildContext context, {
  CourseBlock? course,
  int? weekday,
  Set<int>? weeks,
  required int currentWeek,
  required int maxWeek,
  required List<String> starts,
  required List<String> ends,
  required bool Function() isCurrent,
  required Future<void> Function(CustomCourseDraft draft) onSave,
  VoidCallback? onAiImport,
  required List<ScheduleConflictInfo> Function(CustomCourseDraft draft)
  overlaps,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: IosColors.of(context).page,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
  ),
  builder: (_) => _CourseSheet(
    course: course,
    weekday: weekday,
    weeks: weeks,
    maxWeek: maxWeek,
    starts: starts,
    ends: ends,
    isCurrent: isCurrent,
    onSave: onSave,
    onAiImport: onAiImport,
    overlaps: overlaps,
  ),
);

class _CourseSheet extends StatefulWidget {
  const _CourseSheet({
    required this.course,
    required this.weekday,
    required this.weeks,
    required this.maxWeek,
    required this.starts,
    required this.ends,
    required this.isCurrent,
    required this.onSave,
    required this.onAiImport,
    required this.overlaps,
  });
  final CourseBlock? course;

  /// 新课的预选星期和周次：今天页按选中日期传入，只在那一周上即为单次补课。
  final int? weekday;
  final Set<int>? weeks;
  final int maxWeek;
  final List<String> starts, ends;
  final bool Function() isCurrent;
  final Future<void> Function(CustomCourseDraft draft) onSave;

  /// 只在添加时提供：关掉本弹层，改用 AI 识别批量补课。
  final VoidCallback? onAiImport;
  final List<ScheduleConflictInfo> Function(CustomCourseDraft draft) overlaps;

  @override
  State<_CourseSheet> createState() => _CourseSheetState();
}

class _CourseSheetState extends State<_CourseSheet> {
  late final c = widget.course;
  late final name = TextEditingController(text: c?.name ?? '');
  late final room = TextEditingController(text: c?.location ?? '');
  late final teacher = TextEditingController(text: c?.teacher ?? '');
  late final note = TextEditingController(text: c?.note ?? '');
  late int weekday = c?.weekday ?? widget.weekday ?? DateTime.now().weekday;
  late int start = c?.startSection ?? 1;
  late int end = c?.endSection ?? 2.clamp(1, widget.starts.length);
  late Set<int> weeks = c?.weeks.toSet() ?? widget.weeks ?? all;
  bool saving = false;
  String? error;

  Set<int> get all => {for (var w = 1; w <= widget.maxWeek; w++) w};

  int patternOf(Set<int> w) => setEquals(w, all)
      ? 0
      : setEquals(w, all.where((w) => w.isOdd).toSet())
      ? 1
      : setEquals(w, all.where((w) => w.isEven).toSet())
      ? 2
      : 3;

  /// 每周 / 单周 / 双周 / 自定义。
  late int pattern = patternOf(weeks);

  /// 自定义的周单独记住：切到别的再切回来还是原样；新课默认全空。
  /// 只依据初始周次计算，首次读取的时机不影响结果。
  late Set<int> custom = {
    if (patternOf(c?.weeks.toSet() ?? widget.weeks ?? all) == 3)
      ...?(c?.weeks ?? widget.weeks),
  };

  bool get ready => name.text.trim().isNotEmpty && weeks.isNotEmpty && !saving;

  @override
  void dispose() {
    for (final t in [name, room, teacher, note]) {
      t.dispose();
    }
    super.dispose();
  }

  String? text(TextEditingController t) =>
      t.text.trim().isEmpty ? null : t.text.trim();

  CustomCourseDraft get draft => (
    name: name.text.trim(),
    weekday: weekday,
    startSection: start,
    endSection: end,
    weeks: weeks.toList()..sort(),
    teacher: text(teacher),
    location: text(room),
    note: text(note),
  );

  Future<void> save() async {
    if (!widget.isCurrent()) {
      setState(() => error = '课表已切换，请关闭后重新打开');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.onSave(draft);
      if (!mounted) return;
      final host = Navigator.of(context).context;
      Navigator.pop(context);
      if (host.mounted) showDockToast(host, c == null ? '课程已添加' : '课程已更新');
    } catch (e) {
      if (mounted) {
        setState(
          () =>
              error = '保存失败，请重试：${e.toString().replaceAll('Bad state: ', '')}',
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  /// 底部弹出的滚轮选择器：取消 · 标题 · 完成，点“完成”才生效。
  Future<void> wheel(
    String title,
    List<List<String>> columns,
    List<int> initial,
    void Function(List<int>) done, {
    List<String> labels = const [],
  }) async {
    final picked = [...initial];
    final ok = await showCupertinoModalPopup<bool>(
      context: context,
      builder: (ctx) => IosPickerSheet(
        title: title,
        labels: labels,
        onDone: () => Navigator.pop(ctx, true),
        child: Row(
          children: [
            for (var i = 0; i < columns.length; i++)
              Expanded(
                child: CupertinoPicker(
                  itemExtent: 36,
                  scrollController: FixedExtentScrollController(
                    initialItem: initial[i],
                  ),
                  onSelectedItemChanged: (v) => picked[i] = v,
                  children: [
                    for (final label in columns[i])
                      Center(
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 20,
                            color: Theme.of(ctx).colorScheme.onSurface,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
    if (ok == true && mounted) setState(() => done(picked));
  }

  Widget field(TextEditingController t, String hint, {bool bold = false}) =>
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: TextField(
          controller: t,
          // 新加课程时直接弹出键盘填课程名。
          autofocus: t == name && c == null,
          maxLines: t == note ? 3 : 1,
          minLines: 1,
          onChanged: (_) => setState(() {}),
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
          ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(
              color: IosColors.of(context).chevron,
              fontWeight: FontWeight.w400,
            ),
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final ios = IosColors.of(context), scheme = Theme.of(context).colorScheme;
    final sections = end > widget.starts.length ? end : widget.starts.length;
    // 导入的课可能超出当前作息的节数，超出时只显示节次。
    String clock(int s, int e) => e > widget.ends.length
        ? ''
        : '　${widget.starts[s - 1]}–${widget.ends[e - 1]}';
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .9,
        child: Column(
          children: [
            Container(
              width: 36,
              height: 5,
              margin: const EdgeInsets.only(top: 6),
              decoration: BoxDecoration(
                color: ios.separator,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            SizedBox(
              height: 48,
              child: Row(
                children: [
                  IosTextButton(
                    '取消',
                    onPressed: saving ? null : () => Navigator.pop(context),
                  ),
                  Expanded(
                    child: Text(
                      c == null ? '添加课程' : '编辑课程',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IosTextButton(
                    saving ? '保存中' : (c == null ? '添加' : '保存'),
                    key: const ValueKey('guga-course-save'),
                    bold: true,
                    onPressed: ready ? save : null,
                  ),
                ],
              ),
            ),
            Expanded(
              child: AbsorbPointer(
                absorbing: saving,
                child: ListView(
                  padding: const EdgeInsets.only(top: 8, bottom: 32),
                  children: [
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(36, 0, 36, 8),
                        child: Text(
                          error!,
                          style: TextStyle(color: scheme.error, fontSize: 13),
                        ),
                      ),
                    if (widget.onAiImport case final ai?)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: IosGroup(
                          children: [
                            IosRow(
                              key: const ValueKey('guga-ai-import'),
                              icon: Icons.auto_awesome_rounded,
                              tint: const Color(0xFFAF52DE),
                              title: 'AI 识别',
                              subtitle: '从截图、照片或通知里识别要补的课',
                              onTap: () {
                                Navigator.pop(context);
                                ai();
                              },
                            ),
                          ],
                        ),
                      ),
                    IosGroup(
                      children: [
                        field(name, '课程名称，如：高等数学', bold: true),
                        field(room, '教室（可选），如：综A101'),
                        field(teacher, '教师（可选），如：张老师'),
                      ],
                    ),
                    IosGroup(
                      header: '时间',
                      children: [
                        IosRow(
                          title: '星期',
                          value: '周${timetableWeekdayNames[weekday - 1]}',
                          chevron: true,
                          onTap: () => wheel(
                            '星期',
                            [
                              [for (final d in timetableWeekdayNames) '周$d'],
                            ],
                            [weekday - 1],
                            (v) => weekday = v.first + 1,
                          ),
                        ),
                        IosRow(
                          title: '节次',
                          value: '第 $start–$end 节${clock(start, end)}',
                          chevron: true,
                          onTap: () => wheel(
                            '节次',
                            labels: const ['开始', '结束'],
                            [
                              for (var k = 0; k < 2; k++)
                                [for (var s = 1; s <= sections; s++) '第 $s 节'],
                            ],
                            [start - 1, end - 1],
                            (v) {
                              start = v.first + 1;
                              end = v.last + 1 < start ? start : v.last + 1;
                            },
                          ),
                        ),
                      ],
                    ),
                    if (widget.overlaps(draft) case final o when o.isNotEmpty)
                      Padding(
                        key: const ValueKey('guga-course-overlap'),
                        padding: const EdgeInsets.fromLTRB(36, 8, 36, 0),
                        child: Text(
                          '${overlapText(o)}。仍可保存，课表上会显示为冲突块。',
                          style: const TextStyle(
                            fontSize: 12.5,
                            height: 1.45,
                            color: Color(0xFFFF9500),
                          ),
                        ),
                      ),
                    IosGroup(
                      header: '上课周',
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                          child: Column(
                            children: [
                              SizedBox(
                                width: double.infinity,
                                child: CupertinoSlidingSegmentedControl<int>(
                                  groupValue: pattern,
                                  backgroundColor: ios.fill,
                                  thumbColor: ios.cell,
                                  children: {
                                    for (final (i, t) in const [
                                      '每周',
                                      '单周',
                                      '双周',
                                      '自定义',
                                    ].indexed)
                                      i: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 6,
                                        ),
                                        child: Text(
                                          t,
                                          style: const TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                  },
                                  onValueChanged: (v) => setState(() {
                                    pattern = v ?? pattern;
                                    if (v == 0) weeks = all;
                                    if (v == 3) weeks = custom;
                                    if (v == 1) {
                                      weeks = all.where((w) => w.isOdd).toSet();
                                    }
                                    if (v == 2) {
                                      weeks = all
                                          .where((w) => w.isEven)
                                          .toSet();
                                    }
                                  }),
                                ),
                              ),
                              const SizedBox(height: 12),
                              GridView.count(
                                crossAxisCount: 8,
                                shrinkWrap: true,
                                padding: EdgeInsets.zero,
                                physics: const NeverScrollableScrollPhysics(),
                                mainAxisSpacing: 6,
                                crossAxisSpacing: 6,
                                childAspectRatio: 1.15,
                                children: [
                                  for (var w = 1; w <= widget.maxWeek; w++)
                                    _WeekCell(
                                      week: w,
                                      on: weeks.contains(w),
                                      onTap: () => setState(() {
                                        pattern = 3;
                                        weeks = {...weeks};
                                        if (!weeks.remove(w)) weeks.add(w);
                                        custom = weeks;
                                      }),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    IosGroup(header: '备注', children: [field(note, '可选')]),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WeekCell extends StatelessWidget {
  const _WeekCell({required this.week, required this.on, required this.onTap});
  final int week;
  final bool on;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Semantics(
      button: true,
      selected: on,
      label: '第 $week 周',
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on
                ? primary.withValues(alpha: .16)
                : IosColors.of(context).fill,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Text(
            '$week',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: on ? primary : Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}
