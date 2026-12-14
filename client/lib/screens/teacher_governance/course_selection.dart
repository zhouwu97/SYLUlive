part of '../admin_teacher_governance_screen.dart';

class _CourseSelection extends StatelessWidget {
  const _CourseSelection(
      {required this.source,
      required this.target,
      required this.busy,
      required this.swap,
      required this.pick,
      required this.onNext});
  final GovernanceCourseItem? source, target;
  final bool busy;
  final VoidCallback swap, onNext;
  final void Function(bool isSource, GovernanceCourseItem? course) pick;
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 提示条
          AppCardSurface(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: AppColors.brandPrimary
                  .withValues(alpha: isDark ? 0.15 : 0.08),
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(
                color: AppColors.brandPrimary.withValues(alpha: 0.3),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.info_outline,
                    size: 18, color: AppColors.brandPrimary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '说明：课程合并将统一课程标准名称与归属。源课程下的不同教师将独立迁移至目标课程名下（不强制合并不同教师）。如确有重名教师，可在下一步明确合并对应。',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color:
                          isDark ? Colors.white70 : AppColors.textPrimaryLight,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 被合并课程 (loser)
          _buildCourseSelectCard(
            context,
            title: '被合并课程（归并源，将被重定向）',
            badgeText: '归并源',
            badgeBg: Colors.red.withValues(alpha: 0.15),
            badgeColor: Colors.red,
            course: source,
            onPick: () => _openCoursePickerModal(context, isSource: true),
            onClear: () => pick(true, null),
            isDark: isDark,
          ),

          // 交换方向按钮
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Center(
              child: OutlinedButton.icon(
                style: appGlassButtonStyle(
                    context,
                    OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 8),
                    )),
                onPressed: (source != null && target != null) ? swap : null,
                icon: const Icon(Icons.swap_vert_rounded, size: 18),
                label: const Text('交换合并方向'),
              ),
            ),
          ),

          // 目标保留课程 (keeper)
          _buildCourseSelectCard(
            context,
            title: '目标保留课程（保留实体，数据汇入）',
            badgeText: '保留实体',
            badgeBg: Colors.green.withValues(alpha: 0.15),
            badgeColor: Colors.green,
            course: target,
            onPick: () => _openCoursePickerModal(context, isSource: false),
            onClear: () => pick(false, null),
            isDark: isDark,
          ),

          const SizedBox(height: 24),

          // 下一步按钮
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton(
              style: appGlassButtonStyle(
                  context,
                  FilledButton.styleFrom(
                    backgroundColor: AppColors.brandPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                  ),
                  fallbackBackground: Theme.of(context).colorScheme.primary),
              onPressed: (source != null &&
                      target != null &&
                      source!.id != target!.id &&
                      !busy)
                  ? onNext
                  : null,
              child: busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text(
                      '下一步：确认名称与教师对应关系',
                      style:
                          TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCourseSelectCard(
    BuildContext context, {
    required String title,
    required String badgeText,
    required Color badgeBg,
    required Color badgeColor,
    required GovernanceCourseItem? course,
    required VoidCallback onPick,
    required VoidCallback onClear,
    required bool isDark,
  }) {
    return AppCard(
      margin: EdgeInsets.zero,
      color: isDark ? AppColors.surfaceSecondaryDark : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(
          color: course != null
              ? badgeColor.withValues(alpha: 0.4)
              : (isDark ? Colors.white12 : AppColors.borderNormalLight),
          width: course != null ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    badgeText,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: badgeColor,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (course != null) ...[
              Row(
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: badgeColor.withValues(alpha: 0.15),
                    child:
                        Icon(Icons.school_rounded, size: 20, color: badgeColor),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          course.name,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'ID: #${course.id} · ${course.teacherCount} 位授课教师 · ${course.ratingCount} 条评价',
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.white60 : Colors.black54,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '更换课程',
                    icon: const Icon(Icons.swap_horiz, size: 20),
                    onPressed: onPick,
                  ),
                  IconButton(
                    tooltip: '清除',
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: onClear,
                  ),
                ],
              ),
            ] else ...[
              OutlinedButton.icon(
                style: appGlassButtonStyle(
                    context,
                    OutlinedButton.styleFrom(
                      minimumSize: const Size(double.infinity, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                      ),
                    )),
                onPressed: onPick,
                icon: const Icon(Icons.search, size: 18),
                label: const Text('点击搜索并选择课程'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _openCoursePickerModal(BuildContext context, {required bool isSource}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: _governanceDialog(
          context,
          (sheetContext) => Padding(
                padding: EdgeInsets.only(
                    bottom: MediaQuery.viewInsetsOf(sheetContext).bottom),
                child: _GovernanceCoursePickerModal(
                  title: isSource ? '选择被合并课程（归并源）' : '选择目标保留课程（保留实体）',
                  onSelected: (selected) {
                    if (context.mounted) pick(isSource, selected);
                  },
                ),
              )),
    );
  }
}
