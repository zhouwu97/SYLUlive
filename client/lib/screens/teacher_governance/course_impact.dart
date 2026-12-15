part of '../admin_teacher_governance_screen.dart';

class _CourseImpact extends StatelessWidget {
  const _CourseImpact(
      {required this.p,
      required this.source,
      required this.target,
      required this.executing,
      required this.onEdit,
      required this.onSubmit});
  final CourseMergePreviewResult p;
  final GovernanceCourseItem source, target;
  final bool executing;
  final VoidCallback onEdit, onSubmit;
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 头部执行决策卡
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(
                color: isDark ? Colors.white12 : AppColors.borderNormalLight,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.rule_folder_rounded,
                        color: AppColors.brandPrimary),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(
                      '将「${source.name}」并入「${target.name}」',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    )),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '• 合并后统一规范课程名：${p.finalCourseName}',
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600),
                ),
                Text(
                  '• 目标课程保留实体 ID：#${p.keeperSubject.id}',
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? Colors.white70 : Colors.black87,
                  ),
                ),
                Text(
                  '• 源课程 #${source.id} 将被重定向，后续访问自动解析至目标',
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 指标卡网格
          Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1B232D) : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(
                color: isDark ? Colors.white12 : Colors.black12,
              ),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _buildMetricItem(
                        '独立迁入教师',
                        '${p.migratingTeachers.length} 位',
                        isDark,
                      ),
                    ),
                    Expanded(
                      child: _buildMetricItem(
                        '合并教师对数',
                        '${p.pairedTeacherMerges.length} 对',
                        isDark,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _buildMetricItem(
                        '迁移评价总数',
                        '${p.ratingsMigrated} 条',
                        isDark,
                      ),
                    ),
                    Expanded(
                      child: _buildMetricItem(
                        '冲突去重归档',
                        '${p.ratingsSoftDeleted} 条',
                        isDark,
                        color: p.ratingsSoftDeleted > 0 ? Colors.orange : null,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _buildMetricItem(
                        '迁移投票记录',
                        '${p.votesMigrated} 票',
                        isDark,
                      ),
                    ),
                    Expanded(
                      child: _buildMetricItem(
                        '归并待审/提交',
                        '${p.submissionsSuperseded} 条',
                        isDark,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _buildMetricItem(
                        '课程别名注册',
                        '${p.courseAliasesAdded} 个',
                        isDark,
                      ),
                    ),
                    Expanded(
                      child: _buildMetricItem(
                        '教师别名注册',
                        p.teacherAliasesAdded == null
                            ? '未提供'
                            : '${p.teacherAliasesAdded} 个',
                        isDark,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 冲突或去重警示
          if (p.ratingConflicts.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: isDark ? 0.2 : 0.1),
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: Colors.amber),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      color: Colors.amber, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '发现 ${p.ratingConflicts.length} 组用户在合并教师对上重复评价，系统将自动保留最新有效评价并归档重复记录。',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.amber[200] : Colors.amber[900],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // 详细明细折叠/列表
          if (p.migratingTeachers.isNotEmpty) ...[
            Text(
              '独立迁入教师 (${p.migratingTeachers.length} 位):',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            const SizedBox(height: 4),
            ...p.migratingTeachers.map((mt) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      const Icon(Icons.arrow_right,
                          size: 16, color: Colors.grey),
                      Text('${mt.teacherName} (原 #${mt.teacherId})'),
                      const SizedBox(width: 6),
                      Text('• ${mt.ratingCount} 评价',
                          style: const TextStyle(
                              fontSize: 11, color: Colors.grey)),
                    ],
                  ),
                )),
            const SizedBox(height: 10),
          ],

          if (p.pairedTeacherMerges.isNotEmpty) ...[
            Text(
              '确认合并教师对 (${p.pairedTeacherMerges.length} 对):',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            const SizedBox(height: 4),
            ...p.pairedTeacherMerges.map((ptm) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white10
                          : Colors.black.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Row(
                      children: [
                        Text(
                          '${ptm.loserTeacherName} (#${ptm.loserTeacherId})',
                          style: const TextStyle(
                              decoration: TextDecoration.lineThrough,
                              color: Colors.grey),
                        ),
                        const SizedBox(width: 6),
                        const Icon(Icons.arrow_forward,
                            size: 12, color: Colors.grey),
                        const SizedBox(width: 6),
                        Text(
                          '${ptm.keeperTeacherName} (#${ptm.keeperTeacherId})',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const Spacer(),
                        Text(
                          '统一为「${ptm.finalTeacherName}」',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.brandPrimary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                )),
            const SizedBox(height: 16),
          ],

          // 阻塞提示
          if (!p.mergeAllowed && p.blockReason.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: isDark ? 0.2 : 0.1),
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: Colors.red),
              ),
              child: Row(
                children: [
                  const Icon(Icons.block_rounded, color: Colors.red, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      p.blockReason,
                      style: const TextStyle(
                          color: Colors.red, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // 底部操作栏
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: appGlassButtonStyle(
                      context,
                      OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                        ),
                      )),
                  onPressed: executing ? null : onEdit,
                  child: const Text('返回修改配置'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: FilledButton(
                  style: appGlassButtonStyle(
                      context,
                      FilledButton.styleFrom(
                        backgroundColor: AppColors.brandPrimary,
                        minimumSize: const Size(0, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                        ),
                      ),
                      fallbackBackground:
                          Theme.of(context).colorScheme.primary),
                  onPressed: (!p.mergeAllowed || executing) ? null : onSubmit,
                  child: executing
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(
                          '确认合并为「${p.finalCourseName}」',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
