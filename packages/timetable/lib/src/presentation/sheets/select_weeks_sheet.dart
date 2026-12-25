import 'dart:math' as math;

import '../sheet_parts.dart';
import '../week_grid.dart';
import '../week_header.dart';
import 'package:flutter/foundation.dart';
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
  late final Set<int> _courseWeeks;
  late Set<int> _selected;

  @override
  void initState() {
    super.initState();
    _courseWeeks = widget.sourceWeeks?.isNotEmpty == true
        ? widget.sourceWeeks!
        : widget.course.weeks.isNotEmpty
            ? widget.course.weeks.toSet()
            : {
                for (var w = 1;
                    w <=
                        (widget.totalTeachingWeeks ??
                            widget.currentAcademicWeek);
                    w++)
                  w
              };
    final initial =
        widget.initialAffectedWeeks?.intersection(_courseWeeks) ?? const {};
    // 没有草稿时，本周有课就从本周改起，否则选全部。
    _selected = initial.isNotEmpty
        ? initial
        : _courseWeeks.contains(widget.currentAcademicWeek)
            ? _fromCurrentWeek
            : _courseWeeks;
  }

  Set<int> get _onlyCurrentWeek =>
      _courseWeeks.intersection({widget.currentAcademicWeek});

  Set<int> get _fromCurrentWeek =>
      _courseWeeks.where((w) => w >= widget.currentAcademicWeek).toSet();

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    final actual = _selected.toList()..sort();

    return SheetFrame(
      busy: widget.saving,
      error: widget.saveError,
      header: SheetHeader(
        title: widget.deleting ? '删除本地课程' : '调整课程安排',
        subtitle: widget.deleting ? null : '第 1 步，共 3 步',
        onCancel: widget.saving
            ? null
            : widget.onBack ?? () => Navigator.pop(context),
      ),
      actions: [
        SheetPrimaryButton(
          widget.saving
              ? '正在删除…'
              : widget.deleting
                  ? '删除所选周次'
                  : '下一步：选择目标时间',
          destructive: widget.deleting,
          onPressed: actual.isEmpty || widget.saving
              ? null
              : () => widget.onNext(_selected),
        ),
      ],
      children: [
        SheetCourseTitle(
          widget.course,
          child: Text(
            '周${timetableWeekdayNames[widget.course.weekday - 1]} '
            '第${widget.course.startSection}-${widget.course.endSection}节 · '
            '${WeekFormatter.format(widget.course.weeks, prefixWithDi: true)}',
            style: TextStyle(fontSize: 13, color: tokens.textSecondary),
          ),
        ),
        SheetGroup(
          title: widget.deleting ? '删除范围' : '修改范围',
          footer: widget.deleting
              ? '只删除本机上所选周次的这次课，不影响学校教务课表。可以从课表菜单「已删除课程」恢复。'
              : null,
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (label, weeks) in [
                        (
                          '仅本周 (第${widget.currentAcademicWeek}周)',
                          _onlyCurrentWeek
                        ),
                        ('本周起', _fromCurrentWeek),
                        ('全部周次', _courseWeeks),
                      ])
                        _QuickPick(
                          label: label,
                          selected:
                              weeks.isNotEmpty && setEquals(weeks, _selected),
                          onTap: () => setState(() => _selected = weeks),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  WeekGrid(
                    maxWeek: math.max(widget.totalTeachingWeeks ?? 0,
                        _courseWeeks.reduce(math.max)),
                    weeks: _selected,
                    enabledWeeks: _courseWeeks,
                    showSummary: false,
                    onChanged: (week, on) => setState(() => _selected = on
                        ? {..._selected, week}
                        : _selected.difference({week})),
                  ),
                ],
              ),
            ),
            SheetRow(
              title: '实际影响周次',
              value: actual.isEmpty
                  ? '没有选中上课的周'
                  : '${WeekFormatter.format(actual, prefixWithDi: true)}（共 ${actual.length} 周）',
              valueColor: actual.isEmpty ? tokens.error : null,
            ),
          ],
        ),
      ],
    );
  }
}

/// 一键选好常用的几周。
class _QuickPick extends StatelessWidget {
  const _QuickPick({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? tokens.primaryFill : tokens.surfaceMuted,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: selected ? tokens.onPrimaryFill : tokens.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
