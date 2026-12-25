import 'dart:math' as math;

import 'package:flutter/cupertino.dart'
    show CupertinoPicker, CupertinoSlidingSegmentedControl;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../timetable_core.dart';
import '../../timetable_theme.dart';
import '../theme/app_haptics.dart';
import '../theme/sheet_handle.dart';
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
    FocusScope.of(context).unfocus();
    final picked = await showTimetableSheet<List<int>>(
      context: context,
      isScrollControlled: true,
      builder: (_) =>
          _WheelSheet(title: title, columns: columns, initial: initial),
    );
    if (picked != null && mounted) setState(() => done(picked));
  }

  String get _clock => _end > scheduleSectionEnds.length
      ? ''
      : '${scheduleSectionStarts[_start - 1]}–${scheduleSectionEnds[_end - 1]}';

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
              _SheetHeader(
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
        _Group(children: [
          _Row(
            title: '从图片或通知识别',
            subtitle: '截图、照片、补课通知都可以',
            onTap: () {
              Navigator.pop(context);
              widget.onAiImport!();
            },
          ),
        ]),
      _Group(children: [
        _field(tokens, _name, '课程名称，如：高等数学', strong: true),
        _field(tokens, _room, '教室（可选），如：综A101'),
        _field(tokens, _teacher, '教师（可选），如：张老师'),
      ]),
      _Group(
        title: '时间',
        children: [
          _Row(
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
          _Row(
            title: '节次',
            value: '第 ${_start == _end ? _start : '$_start–$_end'} 节  $_clock',
            onTap: () {
              final sections = [
                for (var s = 1; s <= math.max(widget.maxSection, _end); s++)
                  '第 $s 节'
              ];
              _wheel(
                '开始和结束节次',
                [sections, sections],
                [_start - 1, _end - 1],
                (value) {
                  _start = value.first + 1;
                  _end = math.max(_start, value.last + 1);
                },
              );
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
      _Group(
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
      _Group(title: '备注', children: [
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

/// 面板顶栏：取消 · 标题 · 确认。
class _SheetHeader extends StatelessWidget {
  const _SheetHeader({
    required this.title,
    required this.onCancel,
    required this.action,
    required this.onAction,
  });

  final String title;
  final VoidCallback? onCancel;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    Widget button(String label, VoidCallback? onPressed,
            {bool strong = false}) =>
        TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            minimumSize: const Size(72, 44),
            foregroundColor: strong ? tokens.primary : tokens.textSecondary,
            disabledForegroundColor: tokens.textDisabled,
            textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                fontSize: 16,
                fontWeight: strong ? FontWeight.w600 : FontWeight.w400),
          ),
          child: Text(label),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      child: Row(
        children: [
          button('取消', onCancel),
          Expanded(
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
          ),
          if (action case final action?)
            button(action, onAction, strong: true)
          else
            const SizedBox(width: 72),
        ],
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({this.title, this.footer, required this.children});

  final String? title;
  final String? footer;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    final small = TextStyle(fontSize: 13, color: tokens.textSecondary);
    final radius = BorderRadius.circular(TimetableShape.of(context).lg);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 7),
              child: Text(title!, style: small),
            ),
          Material(
            color: tokens.card,
            borderRadius: radius,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (index, child) in children.indexed) ...[
                  if (index > 0)
                    Divider(
                        height: 1,
                        thickness: .5,
                        indent: 16,
                        color: tokens.divider),
                  child,
                ],
              ],
            ),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 7, 16, 0),
              child: Text(footer!, style: small),
            ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.title,
    this.subtitle,
    this.value,
    required this.onTap,
  });

  final String title;
  final String? subtitle;
  final String? value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 13, 12, 13),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style:
                          TextStyle(fontSize: 16, color: tokens.textPrimary)),
                  if (subtitle != null)
                    Text(subtitle!,
                        style: TextStyle(
                            fontSize: 13,
                            height: 1.5,
                            color: tokens.textSecondary)),
                ],
              ),
            ),
            if (value != null)
              Flexible(
                flex: 3,
                child: Text(
                  value!,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    fontSize: 15,
                    color: tokens.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            const SizedBox(width: 3),
            Icon(Icons.chevron_right_rounded, size: 21, color: tokens.chevron),
          ],
        ),
      ),
    );
  }
}

/// 滚轮选择：取消 · 标题 · 完成，点「完成」才生效，每过一格轻震一下。
class _WheelSheet extends StatefulWidget {
  const _WheelSheet({
    required this.title,
    required this.columns,
    required this.initial,
  });

  final String title;
  final List<List<String>> columns;
  final List<int> initial;

  @override
  State<_WheelSheet> createState() => _WheelSheetState();
}

class _WheelSheetState extends State<_WheelSheet> {
  late final _wheels = [
    for (final index in widget.initial)
      FixedExtentScrollController(initialItem: index),
  ];

  @override
  void dispose() {
    for (final wheel in _wheels) {
      wheel.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    return Material(
      color: tokens.surface,
      borderRadius: BorderRadius.vertical(
          top: Radius.circular(TimetableShape.of(context).sheet)),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppSheetHandle(margin: EdgeInsets.only(top: 10)),
            _SheetHeader(
              title: widget.title,
              onCancel: () => Navigator.pop(context),
              action: '完成',
              onAction: () => Navigator.pop(
                  context, [for (final wheel in _wheels) wheel.selectedItem]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: SizedBox(
                height: 210,
                child: Stack(
                  children: [
                    Center(
                      child: Container(
                        height: 42,
                        decoration: BoxDecoration(
                          color: tokens.surfaceMuted,
                          borderRadius: BorderRadius.circular(
                              TimetableShape.of(context).md),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        for (final (index, labels) in widget.columns.indexed)
                          Expanded(
                            child: CupertinoPicker(
                              scrollController: _wheels[index],
                              itemExtent: 42,
                              diameterRatio: 1.5,
                              squeeze: 1.1,
                              selectionOverlay: null,
                              backgroundColor: Colors.transparent,
                              // iOS 的滚轮自带震动。
                              onSelectedItemChanged: (_) {
                                if (defaultTargetPlatform !=
                                    TargetPlatform.iOS) {
                                  AppHaptics.tick();
                                }
                              },
                              children: [
                                for (final label in labels)
                                  Center(
                                    child: Text(
                                      label,
                                      style: TextStyle(
                                        fontFamily: Theme.of(context)
                                            .textTheme
                                            .bodyMedium
                                            ?.fontFamily,
                                        fontSize: 19,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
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
