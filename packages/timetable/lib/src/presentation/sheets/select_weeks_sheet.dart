import 'dart:math' as math;

import '../../theme/sheet_handle.dart';
import '../week_grid.dart';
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
                const SizedBox(height: 12),
                WeekGrid(
                  maxWeek: math.max(
                      widget.totalTeachingWeeks ?? 0, _courseWeeks.reduce(math.max)),
                  weeks: _selected,
                  enabledWeeks: _courseWeeks,
                  showSummary: false,
                  onChanged: (week, on) => setState(() => _selected = on
                      ? {..._selected, week}
                      : _selected.difference({week})),
                ),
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
                        : () => widget.onNext(_selected),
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
