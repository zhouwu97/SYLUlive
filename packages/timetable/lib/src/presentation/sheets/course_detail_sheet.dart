import 'package:timetable/timetable_theme.dart';
import 'package:timetable/timetable_core.dart';
import '../sheet_parts.dart';
import 'package:flutter/material.dart';

/// 课程详情与本地调整 BottomSheet（升级版）
class CourseDetailSheet extends StatelessWidget {
  final CourseBlock course;
  final int currentAcademicWeek;
  final List<ScheduleOverride> overrides;
  final Future<void> Function(String)? onConfirmOverride;
  final Future<void> Function(String)? onRestoreOverride;
  final Future<bool?> Function(BuildContext, ScheduleOverride?)? onAdjust;
  final Future<bool?> Function(BuildContext, ScheduleOverride?)? onCancel;
  final WidgetBuilder? evaluationBuilder;
  final VoidCallback? onEditCustomCourse;
  final VoidCallback? onDeleteCustomCourse;
  final VoidCallback? onEditInfo;
  final bool hasInfoEdits;

  const CourseDetailSheet({
    super.key,
    required this.course,
    required this.currentAcademicWeek,
    this.overrides = const [],
    this.onConfirmOverride,
    this.onRestoreOverride,
    this.onAdjust,
    this.onCancel,
    this.evaluationBuilder,
    this.onEditCustomCourse,
    this.onDeleteCustomCourse,
    this.onEditInfo,
    this.hasInfoEdits = false,
  });

  static const _weekdays = ['一', '二', '三', '四', '五', '六', '日'];

  static Future<bool?> show(
    BuildContext context, {
    required CourseBlock course,
    required int currentAcademicWeek,
    List<ScheduleOverride> overrides = const [],
    Future<void> Function(String)? onConfirmOverride,
    Future<void> Function(String)? onRestoreOverride,
    Future<bool?> Function(BuildContext, ScheduleOverride?)? onAdjust,
    Future<bool?> Function(BuildContext, ScheduleOverride?)? onCancel,
    WidgetBuilder? evaluationBuilder,
    VoidCallback? onEditCustomCourse,
    VoidCallback? onDeleteCustomCourse,
    VoidCallback? onEditInfo,
    bool hasInfoEdits = false,
  }) {
    return showTimetableSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => CourseDetailSheet(
        course: course,
        currentAcademicWeek: currentAcademicWeek,
        overrides: overrides,
        onConfirmOverride: onConfirmOverride,
        onRestoreOverride: onRestoreOverride,
        onAdjust: onAdjust,
        onCancel: onCancel,
        evaluationBuilder: evaluationBuilder,
        onEditCustomCourse: onEditCustomCourse,
        onDeleteCustomCourse: onDeleteCustomCourse,
        onEditInfo: onEditInfo,
        hasInfoEdits: hasInfoEdits,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = TimetableColors.of(context);
    final isCustom = course.id < 0;
    final wdn = _weekdays[(course.weekday - 1).clamp(0, 6)];

    // 查找该课程是否关联了本地调整规则
    ScheduleOverride? relatedOverride;
    if (course.isOverridden && course.overrideId != null) {
      final matches = overrides.where((o) => o.id == course.overrideId);
      if (matches.isNotEmpty) relatedOverride = matches.first;
    } else if (course.courseKey != null && course.meetingKey != null) {
      final matches = overrides.where((o) =>
          o.courseKey == course.courseKey &&
          o.meetingKey == course.meetingKey &&
          o.status == ScheduleOverrideStatus.needsReview &&
          o.affectedWeeks.contains(currentAcademicWeek));
      if (matches.isNotEmpty) relatedOverride = matches.first;
    }

    final isNeedsReview =
        relatedOverride?.status == ScheduleOverrideStatus.needsReview;

    final overrideId = course.overrideId ?? relatedOverride?.id;
    final adjusted = course.isOverridden || relatedOverride != null;

    return SheetFrame(
      children: [
        SheetCourseTitle(
          course,
          child: _buildSourceBadge(tokens, isCustom, course.isOverridden),
        ),
        if (isNeedsReview) _buildReviewNotice(context, relatedOverride!),
        // 没有数据的字段不展示。
        SheetGroup(
          children: [
            SheetRow(
              icon: Icons.access_time_rounded,
              title: '时间',
              value: '周$wdn 第${course.startSection}-${course.endSection}节',
              valueNote: sectionClock(course.startSection, course.endSection),
            ),
            SheetRow(
              icon: Icons.date_range_rounded,
              title: '周次',
              value: WeekFormatter.format(course.weeks, prefixWithDi: true),
            ),
            if (course.location?.isNotEmpty == true)
              SheetRow(
                icon: Icons.location_on_outlined,
                title: '教室',
                value: course.location,
              ),
            if (course.teacher?.isNotEmpty == true)
              SheetRow(
                icon: Icons.person_outline_rounded,
                title: '教师',
                value: course.teacher,
              ),
            if (course.courseCode.isNotEmpty && course.courseCode != 'CUSTOM')
              SheetRow(
                icon: Icons.tag_rounded,
                title: '课程代码',
                value: course.courseCode,
              ),
            if (course.teachingClassId?.isNotEmpty == true)
              SheetRow(
                icon: Icons.class_outlined,
                title: '教学班',
                value: course.teachingClassId,
              ),
            if (course.note?.isNotEmpty == true)
              SheetRow(
                icon: Icons.notes_rounded,
                title: '备注',
                value: course.note,
              ),
          ],
        ),
        if (course.hasConflict)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Row(
              children: [
                Icon(Icons.warning_amber_rounded,
                    size: 18, color: tokens.warning),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    course.hasConflictAtWeek(currentAcademicWeek)
                        ? '当前周（第$currentAcademicWeek周）存在课程时间冲突'
                        : (course.conflictWeeks.isNotEmpty
                            ? '第${(course.conflictWeeks.toList()..sort()).join('、')}周存在课程时间冲突'
                            : '当前时间段存在课程时间冲突'),
                    style: TextStyle(fontSize: 13, color: tokens.warning),
                  ),
                ),
              ],
            ),
          ),
        if (!isCustom && onAdjust != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: SheetPrimaryButton(
              adjusted ? '继续调整' : '调整课程安排',
              onPressed: () =>
                  _applyChange(context, onAdjust!, relatedOverride),
            ),
          ),
        if (isCustom ||
            onEditInfo != null ||
            onCancel != null ||
            (adjusted && onRestoreOverride != null))
          SheetGroup(
            children: [
              if (isCustom) ...[
                SheetRow(
                  icon: Icons.edit_outlined,
                  title: '编辑课程',
                  onTap: () {
                    Navigator.pop(context);
                    onEditCustomCourse?.call();
                  },
                ),
                SheetRow(
                  icon: Icons.delete_outline_rounded,
                  title: '删除课程',
                  destructive: true,
                  onTap: () {
                    Navigator.pop(context);
                    onDeleteCustomCourse?.call();
                  },
                ),
              ] else ...[
                if (adjusted && onRestoreOverride != null)
                  SheetRow(
                    icon: Icons.restore_rounded,
                    title: '恢复原安排',
                    onTap: overrideId == null
                        ? null
                        : () => _restore(context, overrideId),
                  ),
                if (onEditInfo != null)
                  SheetRow(
                    icon: Icons.edit_outlined,
                    title: hasInfoEdits ? '修改课程信息 · 已修改' : '修改课程信息',
                    onTap: () {
                      Navigator.pop(context);
                      onEditInfo!();
                    },
                  ),
                if (onCancel != null)
                  SheetRow(
                    icon: Icons.delete_outline_rounded,
                    title: '删除课程',
                    destructive: true,
                    onTap: () =>
                        _applyChange(context, onCancel!, relatedOverride),
                  ),
              ],
            ],
          ),
        // 评价区（仅正式教务课程展示）
        if (!isCustom && evaluationBuilder != null)
          SheetGroup(
            title: '课程评价',
            children: [evaluationBuilder!(context)],
          ),
      ],
    );
  }

  Future<void> _restore(BuildContext context, String overrideId) async {
    try {
      await onRestoreOverride!(overrideId);
      if (context.mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e
              .toString()
              .replaceAll('Exception: ', '')
              .replaceAll('StateError: ', '')),
        ),
      );
    }
  }

  /// 学校课表变了，之前的本地调整需要重新确认。
  Widget _buildReviewNotice(BuildContext context, ScheduleOverride rule) {
    final tokens = TimetableColors.of(context);
    Future<void> act(Future<void> Function(String) action) async {
      await action(rule.id);
      if (context.mounted) Navigator.pop(context);
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: tokens.warningSurface,
        borderRadius: BorderRadius.circular(TimetableShape.of(context).lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '教务课表已经发生变化',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: tokens.warning,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '你之前为这节课设置过本地调整，当前学校课表与调整创建时已不一致。',
            style: TextStyle(
                fontSize: 13, height: 1.5, color: tokens.textSecondary),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                style: TextButton.styleFrom(foregroundColor: tokens.error),
                onPressed: onRestoreOverride == null
                    ? null
                    : () => act(onRestoreOverride!),
                child: const Text('删除本地调整'),
              ),
              TextButton(
                onPressed: onConfirmOverride == null
                    ? null
                    : () => act(onConfirmOverride!),
                child: const Text('重新确认'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSourceBadge(
      TimetableColors tokens, bool isCustom, bool isOverridden) {
    String label = '教务课表';
    Color bgColor = tokens.primaryContainer;
    Color textColor = tokens.primary;

    if (isCustom) {
      label = course.matchedWeeks.contains(currentAcademicWeek)
          ? '手动添加 · 已匹配教务'
          : '手动添加';
      bgColor = tokens.tagBackground;
      textColor = tokens.textSecondary;
    } else if (isOverridden) {
      label = '教务课表 + 本地调整';
      bgColor = tokens.isDark
          ? const Color(0xFF2C253B) // theme: fixed 本地调整来源识别色
          : const Color(0xFFF3EBF9); // theme: fixed 本地调整来源识别色
      textColor = tokens.isDark
          ? const Color(0xFFC084FC) // theme: fixed 本地调整来源识别色
          : const Color(0xFF7C3AED); // theme: fixed 本地调整来源识别色
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: textColor,
        ),
      ),
    );
  }

  Future<void> _applyChange(
    BuildContext context,
    Future<bool?> Function(BuildContext, ScheduleOverride?) action,
    ScheduleOverride? existingOverride,
  ) async {
    final changed = await action(context, existingOverride);
    if (changed == true && context.mounted) Navigator.pop(context, true);
  }
}
