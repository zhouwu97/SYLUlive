import 'package:timetable/timetable_theme.dart';
import 'package:timetable/timetable_core.dart';
import 'package:flutter/material.dart';

import '../sheet_parts.dart';
import '../week_header.dart';

/// 调课第三步：确认源周次、目标周次、合并方式及真实冲突。
class ConfirmChangeSheet extends StatelessWidget {
  final CourseBlock course;
  final Set<int> affectedWeeks;
  final int weekOffset;
  final int toWeekday;
  final int toStartSection;
  final int toEndSection;
  final String? toRoom;
  final ScheduleConflictCheckResult conflictResult;
  final VoidCallback? onConfirm;
  final VoidCallback onBackToEdit;
  final VoidCallback? onBack;
  final VoidCallback? onClose;
  final bool replaceSameCourse;
  final ValueChanged<bool>? onReplacementChanged;
  final bool saving;
  final String? saveError;
  final int? fromWeekday;
  final int? fromStartSection;
  final int? fromEndSection;

  const ConfirmChangeSheet({
    super.key,
    required this.course,
    required this.affectedWeeks,
    required this.toWeekday,
    required this.toStartSection,
    required this.toEndSection,
    this.toRoom,
    required this.conflictResult,
    required this.onConfirm,
    required this.onBackToEdit,
    this.onBack,
    this.onClose,
    this.weekOffset = 0,
    this.replaceSameCourse = false,
    this.onReplacementChanged,
    this.saving = false,
    this.saveError,
    this.fromWeekday,
    this.fromStartSection,
    this.fromEndSection,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    final sourceWeeks = affectedWeeks.toList()..sort();
    final targetWeeks = sourceWeeks.map((w) => w + weekOffset).toList();
    final matches =
        conflictResult.conflicts.where((c) => c.canReplaceSameCourse).toList();
    final conflicts = conflictResult.conflicts
        .where((c) => !replaceSameCourse || !c.canReplaceSameCourse)
        .toList();
    final hasConflict = conflicts.isNotEmpty ||
        (conflictResult.hasConflict && conflictResult.conflicts.isEmpty);

    final small =
        TextStyle(fontSize: 13, height: 1.5, color: tokens.textSecondary);

    Widget arrangement(
        String label, List<int> weeks, int weekday, int start, int end,
        {String? room, bool strong = false}) {
      final style = TextStyle(
        fontSize: 15,
        height: 1.5,
        fontWeight: strong ? FontWeight.w600 : FontWeight.w400,
        color: strong ? tokens.textPrimary : tokens.textSecondary,
      );
      final clock = sectionClock(start, end);
      return Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label,
                style: small.copyWith(
                    color: strong ? tokens.primary : tokens.textSecondary)),
            const SizedBox(height: 2),
            Text(WeekFormatter.format(weeks, prefixWithDi: true), style: style),
            Text('周${timetableWeekdayNames[weekday - 1]} 第$start-$end节',
                style: style),
            if (clock.isNotEmpty) Text(clock, style: small),
            if (room?.isNotEmpty == true) Text(room!, style: small),
          ],
        ),
      );
    }

    return SheetFrame(
      busy: saving,
      error: saveError,
      header: SheetHeader(
        title: '确认修改',
        subtitle: '第 3 步，共 3 步',
        cancelLabel: '上一步',
        onCancel: saving ? null : onBack ?? onBackToEdit,
        action: '取消',
        strongAction: false,
        onAction: saving ? null : onClose ?? () => Navigator.pop(context),
      ),
      actions: [
        SheetPrimaryButton(
          saving
              ? '正在保存…'
              : hasConflict
                  ? '保留冲突并保存'
                  : replaceSameCourse && matches.isNotEmpty
                      ? '合并并保存'
                      : '保存修改',
          onPressed: saving ? null : onConfirm,
        ),
      ],
      children: [
        SheetGroup(
          title: course.name,
          footer: '原周次的所选安排将移除，其他周次按原安排显示。',
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  arrangement(
                      '原时间',
                      sourceWeeks,
                      fromWeekday ?? course.weekday,
                      fromStartSection ?? course.startSection,
                      fromEndSection ?? course.endSection,
                      room: course.location),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Icon(Icons.arrow_forward_rounded,
                        size: 20, color: tokens.textTertiary),
                  ),
                  arrangement('新时间', targetWeeks, toWeekday, toStartSection,
                      toEndSection,
                      room: toRoom, strong: true),
                ],
              ),
            ),
          ],
        ),
        if (matches.isNotEmpty)
          SheetGroup(
            title: '目标时间已有同一课程',
            children: [
              CheckboxListTile(
                contentPadding: const EdgeInsets.fromLTRB(16, 4, 8, 6),
                value: replaceSameCourse,
                onChanged: saving || onReplacementChanged == null
                    ? null
                    : (value) => onReplacementChanged!(value ?? false),
                title: Text('合并同一课程的原安排',
                    style: TextStyle(fontSize: 16, color: tokens.textPrimary)),
                subtitle: Text('只合并时间完全相同的那次，目标位置显示一次；恢复原安排时一并还原。',
                    style: small),
              ),
            ],
          ),
        SheetGroup(
          footer: hasConflict ? '继续保存后，重叠的课程会同时保留并标注冲突。' : null,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    hasConflict
                        ? Icons.warning_amber_rounded
                        : Icons.check_circle_outline_rounded,
                    size: 20,
                    color: hasConflict ? tokens.warning : tokens.success,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          hasConflict ? '发现时间冲突' : '未发现课程冲突',
                          style: TextStyle(
                            fontSize: 16,
                            height: 1.25,
                            color:
                                hasConflict ? tokens.warning : tokens.success,
                          ),
                        ),
                        for (final conflict in conflicts)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              '${WeekFormatter.format(conflict.conflictingWeeks.toList(), prefixWithDi: true)} '
                              '周${timetableWeekdayNames[conflict.weekday - 1]} 第${conflict.startSection}-${conflict.endSection}节 '
                              '已有课程：${conflict.existingCourseName}',
                              style: small,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
