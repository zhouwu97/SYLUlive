import 'package:timetable/timetable_theme.dart';
import 'package:timetable/timetable_core.dart';
import '../course_colors.dart';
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
  final VoidCallback? onRestoreInfo;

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
    this.onRestoreInfo,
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
    VoidCallback? onRestoreInfo,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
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
        onRestoreInfo: onRestoreInfo,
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

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        child: SafeArea(
          top: false,
          child: TimetableSurface(
            followCardOpacity: false,
            surfaceOpacity: 1,
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 顶部拖拽把手
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: tokens.divider,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // 标题行与颜色条
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 4,
                      height: 26,
                      margin: const EdgeInsets.only(top: 2),
                      decoration: BoxDecoration(
                        color: getCourseColor(course.name,
                                palette: tokens.coursePalette,
                                slots: CourseColorSlots.of(context),
                                courseCode: course.courseCode,
                                location: course.location)
                            .withValues(alpha: 1),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            course.name,
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.bold,
                              color: tokens.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          _buildSourceBadge(
                              tokens, isCustom, course.isOverridden),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // 教务源变更警告（needsReview，Section 10）
                if (isNeedsReview) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: tokens.warningSurface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: tokens.warning.withValues(alpha: 0.5)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.notification_important_rounded,
                                color: tokens.warning, size: 20),
                            const SizedBox(width: 8),
                            Text(
                              '教务课表已经发生变化',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: tokens.warning,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '你之前为这节课设置过本地调整，当前学校课表与调整创建时已不一致。',
                          style: TextStyle(
                              fontSize: 12, color: tokens.textSecondary),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: tokens.primary,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 8),
                              ),
                              onPressed: onConfirmOverride == null
                                  ? null
                                  : () async {
                                      if (relatedOverride != null) {
                                        await onConfirmOverride!(
                                            relatedOverride.id);
                                        if (context.mounted) {
                                          Navigator.pop(context);
                                        }
                                      }
                                    },
                              child: const Text('重新确认',
                                  style: TextStyle(fontSize: 12)),
                            ),
                            const SizedBox(width: 10),
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: tokens.error,
                                side: BorderSide(color: tokens.error),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 8),
                              ),
                              onPressed: onRestoreOverride == null
                                  ? null
                                  : () async {
                                      if (relatedOverride != null) {
                                        await onRestoreOverride!(
                                            relatedOverride.id);
                                        if (context.mounted) {
                                          Navigator.pop(context);
                                        }
                                      }
                                    },
                              child: const Text('删除本地调整',
                                  style: TextStyle(fontSize: 12)),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],

                // 详细信息条目（没有数据的字段不展示，Section 16）
                if (course.teacher != null && course.teacher!.isNotEmpty)
                  _buildDetailRow(
                      Icons.person_outline, '教师', course.teacher!, tokens),
                if (course.location != null && course.location!.isNotEmpty)
                  _buildDetailRow(Icons.location_on_outlined, '教室',
                      course.location!, tokens),
                _buildDetailRow(
                  Icons.access_time,
                  '时间',
                  '周$wdn 第${course.startSection}-${course.endSection}节',
                  tokens,
                ),
                _buildDetailRow(
                  Icons.date_range,
                  '周次',
                  WeekFormatter.format(course.weeks, prefixWithDi: true),
                  tokens,
                ),
                if (course.courseCode.isNotEmpty &&
                    course.courseCode != 'CUSTOM')
                  _buildDetailRow(Icons.tag, '课程代码', course.courseCode, tokens),
                if (course.teachingClassId != null &&
                    course.teachingClassId!.isNotEmpty)
                  _buildDetailRow(Icons.class_outlined, '教学班',
                      course.teachingClassId!, tokens),
                if (course.note != null && course.note!.isNotEmpty)
                  _buildDetailRow(
                      Icons.note_outlined, '备注', course.note!, tokens),

                // 冲突警告指示 (Section 21)
                if (course.hasConflict) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: tokens.isDark
                          ? const Color(0xFF382312) // theme: fixed 课程冲突警告色
                          : const Color(0xFFFFEDD5), // theme: fixed 课程冲突警告色
                      borderRadius: BorderRadius.circular(8),
                    ),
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
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: tokens.isDark
                                  ? Colors.amber[300]
                                  : Colors.orange[900],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 12),

                // 操作按钮区 (Section 16 & 17 & 23)
                if (isCustom) ...[
                  // 自定义课程：编辑 / 删除
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      TextButton.icon(
                        icon: Icon(Icons.edit_outlined, color: tokens.primary),
                        label: Text('编辑课程',
                            style: TextStyle(color: tokens.primary)),
                        onPressed: () {
                          Navigator.pop(context);
                          onEditCustomCourse?.call();
                        },
                      ),
                      TextButton.icon(
                        icon: Icon(Icons.delete_outline, color: tokens.error),
                        label:
                            Text('删除课程', style: TextStyle(color: tokens.error)),
                        onPressed: () {
                          Navigator.pop(context);
                          onDeleteCustomCourse?.call();
                        },
                      ),
                    ],
                  ),
                ] else if (course.isOverridden || relatedOverride != null) ...[
                  // 已调整课程：继续调整 / 恢复原安排
                  Row(
                    children: [
                      if (onAdjust != null)
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: tokens.primary,
                              side: BorderSide(color: tokens.primary),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            icon: const Icon(Icons.edit_calendar_outlined,
                                size: 18),
                            label: const Text('继续调整'),
                            onPressed: () => _applyChange(
                                context, onAdjust!, relatedOverride),
                          ),
                        ),
                      if (onAdjust != null && onRestoreOverride != null)
                        const SizedBox(width: 12),
                      if (onRestoreOverride != null)
                        Expanded(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: tokens.tagBackground,
                              foregroundColor: tokens.textPrimary,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            icon: const Icon(Icons.restore_rounded, size: 18),
                            label: const Text('恢复原安排'),
                            onPressed: () async {
                              final overrideId =
                                  course.overrideId ?? relatedOverride?.id;
                              if (overrideId != null) {
                                try {
                                  await onRestoreOverride!(overrideId);
                                  if (context.mounted) {
                                    Navigator.pop(context, true);
                                  }
                                } catch (e) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          e
                                              .toString()
                                              .replaceAll('Exception: ', '')
                                              .replaceAll('StateError: ', ''),
                                        ),
                                      ),
                                    );
                                  }
                                }
                              }
                            },
                          ),
                        ),
                    ],
                  ),
                ] else if (onAdjust != null) ...[
                  // 时间与教室统一在同一条调整流程中完成。
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: tokens.primary,
                        foregroundColor: tokens.onPrimary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 11),
                      ),
                      icon: const Icon(Icons.edit_calendar_rounded, size: 18),
                      label: const Text('调整课程安排'),
                      onPressed: () =>
                          _applyChange(context, onAdjust!, relatedOverride),
                    ),
                  ),
                ],

                if (!isCustom && onEditInfo != null)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextButton.icon(
                        icon: const Icon(Icons.edit_outlined),
                        label: Text(
                            onRestoreInfo == null ? '修改课程信息' : '修改课程信息 · 已修改'),
                        onPressed: () {
                          Navigator.pop(context);
                          onEditInfo!();
                        },
                      ),
                      if (onRestoreInfo != null)
                        TextButton(
                          onPressed: () {
                            Navigator.pop(context);
                            onRestoreInfo!();
                          },
                          child: const Text('恢复教务原值'),
                        ),
                    ],
                  ),
                if (!isCustom && onCancel != null)
                  Align(
                    alignment: Alignment.centerRight,
                    child: SizedBox(
                      width: onEditInfo == null ? null : double.infinity,
                      child: TextButton.icon(
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('删除课程'),
                        style:
                            TextButton.styleFrom(foregroundColor: tokens.error),
                        onPressed: () =>
                            _applyChange(context, onCancel!, relatedOverride),
                      ),
                    ),
                  ),

                // 评价区（仅正式教务课程展示）
                if (!isCustom && evaluationBuilder != null) ...[
                  const SizedBox(height: 16),
                  evaluationBuilder!(context),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSourceBadge(
      TimetableColors tokens, bool isCustom, bool isOverridden) {
    String label = '教务课表';
    Color bgColor = tokens.primaryContainer;
    Color textColor = tokens.primary;

    if (isCustom) {
      label = '手动添加';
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

  Widget _buildDetailRow(
    IconData icon,
    String label,
    String value,
    TimetableColors tokens,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(icon, size: 18, color: tokens.textSecondary),
          const SizedBox(width: 10),
          SizedBox(
            width: 68,
            child: Text(
              label,
              style: TextStyle(fontSize: 13, color: tokens.textSecondary),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: tokens.textPrimary,
              ),
            ),
          ),
        ],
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
