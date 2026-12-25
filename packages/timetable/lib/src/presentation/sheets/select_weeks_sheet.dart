import '../../theme/sheet_handle.dart';
import 'package:timetable/timetable_theme.dart';
import 'package:timetable/timetable_core.dart';
import 'package:flutter/material.dart';

/// 调课第一步：选择调整周次
class SelectWeeksSheet extends StatefulWidget {
  final CourseBlock course;
  final int currentAcademicWeek;
  final int? totalTeachingWeeks;
  final Set<int>? sourceWeeks;
  final Set<int>? initialAffectedWeeks;
  final VoidCallback? onBack;
  final VoidCallback? onClose;
  final ValueChanged<Set<int>> onNext;
  final bool deleting;
  final bool saving;
  final String? saveError;

  const SelectWeeksSheet({
    super.key,
    required this.course,
    required this.currentAcademicWeek,
    this.totalTeachingWeeks,
    this.sourceWeeks,
    this.initialAffectedWeeks,
    this.onBack,
    this.onClose,
    required this.onNext,
    this.deleting = false,
    this.saving = false,
    this.saveError,
  });

  static Future<Set<int>?> show(
    BuildContext context, {
    required CourseBlock course,
    required int currentAcademicWeek,
    int? totalTeachingWeeks,
    Set<int>? sourceWeeks,
    Set<int>? initialAffectedWeeks,
  }) {
    return showTimetableSheet<Set<int>>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SelectWeeksSheet(
        course: course,
        currentAcademicWeek: currentAcademicWeek,
        totalTeachingWeeks: totalTeachingWeeks,
        sourceWeeks: sourceWeeks,
        initialAffectedWeeks: initialAffectedWeeks,
        onNext: (weeks) => Navigator.pop(ctx, weeks),
      ),
    );
  }

  @override
  State<SelectWeeksSheet> createState() => _SelectWeeksSheetState();
}

class _SelectWeeksSheetState extends State<SelectWeeksSheet> {
  bool _onlyCurrentWeek = false;
  late int _startWeek;
  late int _endWeek;
  late Set<int> _courseWeeks;
  Set<int>? _initialSelection;

  @override
  void initState() {
    super.initState();
    _courseWeeks = widget.sourceWeeks?.isNotEmpty == true
        ? widget.sourceWeeks!
        : widget.course.weeks.isNotEmpty
            ? widget.course.weeks.toSet()
            : Set<int>.from(List.generate(
                widget.totalTeachingWeeks ?? widget.currentAcademicWeek,
                (i) => i + 1,
              ));
    final sortedWeeks = _courseWeeks.toList()..sort();
    final firstWeek = sortedWeeks.first;
    final lastWeek = sortedWeeks.last;

    final initial = widget.initialAffectedWeeks
        ?.where(_courseWeeks.contains)
        .toList()
      ?..sort();
    _startWeek = initial?.isNotEmpty == true ? initial!.first : firstWeek;
    _endWeek = initial?.isNotEmpty == true ? initial!.last : lastWeek;
    _initialSelection = initial?.isNotEmpty == true ? initial!.toSet() : null;

    // 如果当前周在课程周次范围内，默认指定范围从当前周开始
    if (initial == null || initial.isEmpty) {
      if (_courseWeeks.contains(widget.currentAcademicWeek)) {
        _startWeek = widget.currentAcademicWeek;
        if (_startWeek > _endWeek) _endWeek = _startWeek;
      }
    }
    if (initial?.length == 1 && initial!.single == widget.currentAcademicWeek) {
      _onlyCurrentWeek = true;
    }
  }

  Set<int> get _userSelectedWeeks {
    if (_onlyCurrentWeek) {
      return {widget.currentAcademicWeek};
    }
    // 返回或编辑草稿时保留精确集合；用户改动范围后才按区间重新选择。
    if (_initialSelection != null) return _initialSelection!;
    final set = <int>{};
    for (var w = _startWeek; w <= _endWeek; w++) {
      set.add(w);
    }
    return set;
  }

  Set<int> get _actualAffectedWeeks =>
      _userSelectedWeeks.intersection(_courseWeeks);

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    final actual = _actualAffectedWeeks.toList()..sort();

    return SafeArea(
      top: false,
      child: TimetableSurface(
        followCardOpacity: false,
        surfaceOpacity: 1,
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 20,
        ),
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: AbsorbPointer(
            absorbing: widget.saving,
            child: SingleChildScrollView(
                child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Center(
                  child: AppSheetHandle(),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.deleting ? '删除本地课程' : '调整课程安排 (1/3)',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close,
                          color: tokens.textSecondary, size: 20),
                      onPressed: widget.onBack ?? () => Navigator.pop(context),
                    ),
                  ],
                ),
                Text(
                  widget.course.name,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: tokens.primary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '当前时间：周${widget.course.weekday} 第${widget.course.startSection}-${widget.course.endSection}节  ·  课程周次：${WeekFormatter.format(widget.course.weeks, prefixWithDi: true)}',
                  style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                ),
                const SizedBox(height: 16),
                if (widget.deleting) ...[
                  Text('仅删除本机所选周次的这次上课安排，不影响学校教务课表。可从课表菜单“已删除课程”恢复教务原安排。',
                      style:
                          TextStyle(fontSize: 13, color: tokens.textSecondary)),
                  const SizedBox(height: 16),
                ],
                const Divider(),
                const SizedBox(height: 12),
                Text(
                  '修改范围',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                // 仅本周
                RadioGroup<bool>(
                  groupValue: _onlyCurrentWeek,
                  onChanged: (value) =>
                      setState(() => _onlyCurrentWeek = value ?? false),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    RadioListTile<bool>(
                      value: true,
                      activeColor: tokens.primary,
                      contentPadding: EdgeInsets.zero,
                      title: Text('仅本周 (第${widget.currentAcademicWeek}周)',
                          style: TextStyle(
                              color: tokens.textPrimary, fontSize: 14)),
                    ),
                    // 指定范围
                    RadioListTile<bool>(
                      value: false,
                      activeColor: tokens.primary,
                      contentPadding: EdgeInsets.zero,
                      title: Text('指定周次范围',
                          style: TextStyle(
                              color: tokens.textPrimary, fontSize: 14)),
                    ),
                  ]),
                ),
                if (!_onlyCurrentWeek) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      IconButton(
                        tooltip: '返回课程详情',
                        icon:
                            Icon(Icons.arrow_back, color: tokens.textSecondary),
                        onPressed:
                            widget.onClose ?? () => Navigator.pop(context),
                      ),
                      Expanded(
                        child: _buildWeekDropdown(
                          label: '开始周',
                          value: _startWeek,
                          tokens: tokens,
                          onChanged: (val) {
                            if (val == null) return;
                            setState(() {
                              _startWeek = val;
                              _initialSelection = null;
                              if (_endWeek < _startWeek) _endWeek = _startWeek;
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: _buildWeekDropdown(
                          label: '结束周',
                          value: _endWeek,
                          tokens: tokens,
                          onChanged: (val) {
                            if (val == null) return;
                            setState(() {
                              _endWeek = val;
                              _initialSelection = null;
                              if (_startWeek > _endWeek) _startWeek = _endWeek;
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                // 实际影响提示 (Section 14)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: tokens.tagBackground,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '实际影响周次',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: tokens.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        actual.isEmpty
                            ? '所选范围内该课程不上课（实际影响 0 周）'
                            : '第 ${actual.join('、')} 周（共 ${actual.length} 周）',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: actual.isEmpty ? tokens.error : tokens.primary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.saveError != null) ...[
                  const SizedBox(height: 12),
                  Semantics(
                      liveRegion: true,
                      child: Text(widget.saveError!,
                          style: TextStyle(color: tokens.error))),
                ],
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      textStyle: Theme.of(context).textTheme.labelLarge,
                      backgroundColor:
                          widget.deleting ? tokens.error : tokens.primaryFill,
                      foregroundColor: tokens.onPrimaryFill,
                    ),
                    onPressed: actual.isEmpty || widget.saving
                        ? null
                        : () => widget.onNext(_actualAffectedWeeks),
                    child: Text(
                        widget.saving
                            ? '正在删除…'
                            : widget.deleting
                                ? '删除所选周次'
                                : '下一步：选择目标时间',
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w600)),
                  ),
                ),
              ],
            ))),
      ),
    );
  }

  Widget _buildWeekDropdown({
    required String label,
    required int value,
    required TimetableColors tokens,
    required ValueChanged<int?> onChanged,
  }) {
    final maxWeek = widget.totalTeachingWeeks ??
        (_courseWeeks.isEmpty
            ? value
            : _courseWeeks.reduce((a, b) => a > b ? a : b));
    final items = List.generate(maxWeek, (i) => i + 1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(fontSize: 12, color: tokens.textSecondary)),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: tokens.inputBackground,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: tokens.outline),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              value: value,
              isExpanded: true,
              dropdownColor: tokens.surface.withValues(alpha: 1),
              style: TextStyle(color: tokens.textPrimary, fontSize: 14),
              items: items.map((w) {
                return DropdownMenuItem<int>(
                  value: w,
                  child: Text('第 $w 周'),
                );
              }).toList(),
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );
  }
}
