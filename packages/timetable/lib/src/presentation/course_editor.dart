import 'dart:math' as math;

import 'package:flutter/cupertino.dart'
    show CupertinoSlidingSegmentedControl;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../timetable_core.dart';
import '../../timetable_theme.dart';
import '../theme/app_haptics.dart';
import '../theme/sheet_handle.dart';
import 'sheet_parts.dart';
import 'week_grid.dart';
import 'week_header.dart';

/// 添加或编辑自定义课程的整页卡片：取消 · 标题 · 添加，星期和节次用滚轮选，
/// 上课周直接点格子。放在宿主的底部面板里。
class TimetableCourseEditor extends StatefulWidget {
  const TimetableCourseEditor({
    super.key,
    this.editCourse,
    required this.maxSection,
    required this.maxWeek,
    required this.isCurrent,
    required this.onSave,
    this.onSaved,
    this.overlaps,
    this.onAiImport,
    this.importTab,
    this.onDispose,
    this.scopeChangedMessage = '课表已切换，请关闭后重新打开',
  });

  final CourseBlock? editCourse;
  final int maxSection;
  final int maxWeek;
  final bool Function() isCurrent;
  final Future<void> Function(CustomCourseDraft draft) onSave;

  /// 保存成功、面板关上之后。
  final VoidCallback? onSaved;

  /// 与草稿撞时间的已有课程。
  final List<CourseBlock> Function(CustomCourseDraft draft)? overlaps;

  /// 只在添加时提供：关掉本面板，改用图片或通知识别。
  final VoidCallback? onAiImport;
  final ({Widget content, WidgetBuilder action})? importTab;

  /// 面板退场动画结束、内容移除后调用，宿主在这里释放 [importTab] 的控制器。
  final VoidCallback? onDispose;
  final String scopeChangedMessage;

  @override
  State<TimetableCourseEditor> createState() => _TimetableCourseEditorState();
}

class _TimetableCourseEditorState extends State<TimetableCourseEditor> {
  late final _course = widget.editCourse;
  late final _name = TextEditingController(text: _course?.name);
  late final _room = TextEditingController(text: _course?.location);
  late final _teacher = TextEditingController(text: _course?.teacher);
  late final _note = TextEditingController(text: _course?.note);
  late int _weekday = _course?.weekday ?? DateTime.now().weekday;
  late int _start = _course?.startSection ?? 1;
  late int _end = _course?.endSection ?? 2;
  late final Set<int> _all = {for (var w = 1; w <= widget.maxWeek; w++) w};

  /// 课程没写周次表示每周都上。
  late Set<int> _weeks =
      _course?.weeks.isNotEmpty == true ? _course!.weeks.toSet() : _all;

  /// 0 每周、1 单周、2 双周、3 自定义。
  late int _pattern = _patternOf(_weeks);

  /// 自定义的周单独记住，切到别的再切回来还是原样。
  late Set<int> _custom = _pattern == 3 ? _weeks : const {};
  bool _importing = false;
  bool _saving = false;
  String? _error;

  Set<int> _preset(int pattern) => switch (pattern) {
        0 => _all,
        1 => _all.where((w) => w.isOdd).toSet(),
        2 => _all.where((w) => w.isEven).toSet(),
        _ => _custom,
      };

  int _patternOf(Set<int> weeks) {
    for (var pattern = 0; pattern < 3; pattern++) {
      if (setEquals(weeks, _preset(pattern))) return pattern;
    }
    return 3;
  }

  bool get _ready =>
      _name.text.trim().isNotEmpty && _weeks.isNotEmpty && !_saving;

  static String? _text(TextEditingController controller) {
    final text = controller.text.trim();
    return text.isEmpty ? null : text;
  }

  CustomCourseDraft get _draft => (
        name: _name.text.trim(),
        weekday: _weekday,
        startSection: _start,
        endSection: _end,
        weeks: _weeks.toList()..sort(),
        teacher: _text(_teacher),
        location: _text(_room),
        note: _text(_note),
      );

  @override
  void dispose() {
    for (final controller in [_name, _room, _teacher, _note]) {
      controller.dispose();
    }
    widget.onDispose?.call();
    super.dispose();
  }

  Future<void> _save() async {
    if (!widget.isCurrent()) {
      setState(() => _error = widget.scopeChangedMessage);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(_draft);
      if (!mounted) return;
      if (!widget.isCurrent()) throw StateError(widget.scopeChangedMessage);
      AppHaptics.success();
      Navigator.pop(context);
      widget.onSaved?.call();
    } catch (error) {
      if (!mounted) return;
      AppHaptics.error();
      setState(() {
        _saving = false;
        _error = '保存失败，请重试：${error.toString().replaceAll('Bad state: ', '')}';
      });
    }
  }

  Future<void> _wheel(
    String title,
    List<List<String>> columns,
    List<int> initial,
    void Function(List<int> value) done,
  ) async {
    final picked =
        await showSheetWheel(context, title, columns: columns, initial: initial);
    if (picked != null && mounted) setState(() => done(picked));
  }

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    final title = _course == null ? '添加课程' : '编辑课程';
    return PopScope(
      canPop: !_saving,
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .9 -
              MediaQuery.viewInsetsOf(context).bottom * .9,
          child: Column(
            children: [
              const AppSheetHandle(margin: EdgeInsets.only(top: 10)),
              SheetHeader(
                title: title,
                onCancel: _saving ? null : () => Navigator.pop(context),
                action: _importing
                    ? null
                    : _saving
                        ? '保存中'
                        : _course == null
                            ? '添加'
                            : '保存',
                onAction: _ready ? _save : null,
              ),
              Expanded(
                child: AbsorbPointer(
                  absorbing: _saving,
                  child: ListView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.fromLTRB(
                        16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
                    children: [
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(_error!,
                                style: TextStyle(
                                    fontSize: 13, color: tokens.error)),
                          ),
                        ),
                      if (_course == null && widget.importTab != null) ...[
                        _segments(
                          tokens,
                          const ['手动添加', '粘贴 JSON'],
                          _importing ? 1 : 0,
                          (value) => setState(() => _importing = value == 1),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (_importing) ...[
                        widget.importTab!.content,
                        const SizedBox(height: 16),
                        widget.importTab!.action(context),
                      ] else
                        ..._form(tokens),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _form(TimetableColors tokens) {
    final overlaps = widget.overlaps?.call(_draft) ?? const [];
    return [
      if (_course == null && widget.onAiImport != null)
        SheetGroup(children: [
          SheetRow(
            title: '从图片或通知识别',
            subtitle: '截图、照片、补课通知都可以',
            onTap: () {
              Navigator.pop(context);
              widget.onAiImport!();
            },
          ),
        ]),
      SheetGroup(children: [
        _field(tokens, _name, '课程名称，如：高等数学', strong: true),
        _field(tokens, _room, '教室（可选），如：综A101'),
        _field(tokens, _teacher, '教师（可选），如：张老师'),
      ]),
      SheetGroup(
        title: '时间',
        children: [
          SheetRow(
            title: '星期',
            value: '周${timetableWeekdayNames[_weekday - 1]}',
            onTap: () => _wheel(
              '星期',
              [
                [for (final day in timetableWeekdayNames) '周$day'],
              ],
              [_weekday - 1],
              (value) => _weekday = value.first + 1,
            ),
          ),
          SheetRow(
            title: '节次',
            value: '第 ${_start == _end ? _start : '$_start–$_end'} 节  ${sectionClock(_start, _end)}',
            onTap: () async {
              final picked = await showSectionWheel(context,
                  maxSection: widget.maxSection, start: _start, end: _end);
              if (picked != null && mounted) {
                setState(() {
                  _start = picked.start;
                  _end = picked.end;
                });
              }
            },
          ),
        ],
      ),
      AnimatedSize(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: overlaps.isEmpty
            ? const SizedBox(width: double.infinity)
            : Padding(
                key: const ValueKey('course-editor-overlap'),
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Text(
                  '和${overlaps.map((c) => '「${c.name}」').toSet().join('、')}'
                  '时间重叠，仍可保存，课表上会显示为冲突。',
                  style: TextStyle(
                      fontSize: 13, height: 1.45, color: tokens.warning),
                ),
              ),
      ),
      SheetGroup(
        title: '上课周',
        footer: '点一格切换，按住横向滑动可以连着选',
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            child: Column(
              children: [
                _segments(
                  tokens,
                  const ['每周', '单周', '双周', '自定义'],
                  _pattern,
                  (value) => setState(() {
                    _pattern = value;
                    _weeks = _preset(value);
                  }),
                ),
                const SizedBox(height: 12),
                WeekGrid(
                  maxWeek: math.max(widget.maxWeek,
                      _weeks.isEmpty ? 1 : _weeks.reduce(math.max)),
                  weeks: _weeks,
                  onChanged: (week, on) => setState(() {
                    _pattern = 3;
                    _weeks = on ? {..._weeks, week} : _weeks.difference({week});
                    _custom = _weeks;
                  }),
                ),
              ],
            ),
          ),
        ],
      ),
      SheetGroup(title: '备注', children: [
        _field(tokens, _note, '可选', maxLines: 3),
      ]),
    ];
  }

  Widget _segments(TimetableColors tokens, List<String> labels, int selected,
          ValueChanged<int> onChanged) =>
      SizedBox(
        width: double.infinity,
        child: CupertinoSlidingSegmentedControl<int>(
          groupValue: selected,
          backgroundColor: tokens.surfaceMuted,
          thumbColor: tokens.isDark ? tokens.outline : tokens.card,
          onValueChanged: (value) {
            if (value == null || value == selected) return;
            AppHaptics.tick();
            onChanged(value);
          },
          children: {
            for (final (index, label) in labels.indexed)
              index: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
          },
        ),
      );

  Widget _field(
    TimetableColors tokens,
    TextEditingController controller,
    String hint, {
    bool strong = false,
    int maxLines = 1,
  }) =>
      TextField(
        controller: controller,
        minLines: 1,
        maxLines: maxLines,
        textInputAction:
            maxLines == 1 ? TextInputAction.next : TextInputAction.newline,
        // 有没有课名决定右上角能不能点。
        onChanged: strong ? (_) => setState(() {}) : null,
        style: TextStyle(
          fontSize: 16,
          fontWeight: strong ? FontWeight.w600 : FontWeight.w400,
          color: tokens.textPrimary,
        ),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(
              fontWeight: FontWeight.w400, color: tokens.textTertiary),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        ),
      );
}
