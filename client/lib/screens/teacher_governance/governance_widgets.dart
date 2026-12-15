part of '../admin_teacher_governance_screen.dart';

Widget _buildEmptyState(
    String title, String subtitle, VoidCallback onRefresh, bool isDark) {
  return Center(
    child: AppContentSurface.card(
        child: Padding(
      padding: const EdgeInsets.all(AppSpacing.xxl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: AppColors.brandPrimary.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.task_alt_rounded,
              color: AppColors.brandPrimary,
              size: 32,
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          Text(
            title,
            style: AppTextStyles.titleMedium.copyWith(
              color: isDark ? Colors.white : AppColors.textPrimaryLight,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: isDark ? Colors.white60 : Colors.black54,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          FilledButton.tonalIcon(
            onPressed: onRefresh,
            icon: const Icon(Icons.refresh, size: 16),
            label: const Text('刷新'),
          ),
        ],
      ),
    )),
  );
}

Widget _buildErrorState(String error, VoidCallback onRetry, bool isDark) {
  return Center(
    child: AppContentSurface.card(
        child: Padding(
      padding: const EdgeInsets.all(AppSpacing.xxl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, size: 48, color: Colors.red),
          const SizedBox(height: AppSpacing.md),
          Text(
            error,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          FilledButton(
            onPressed: onRetry,
            child: const Text('重试'),
          ),
        ],
      ),
    )),
  );
}

Widget _buildSourceBadge(String source, bool isDark) {
  String label;
  Color color;
  switch (source) {
    case 'edu_schedule':
      label = '教务';
      color = Colors.blue;
      break;
    case 'admin':
      label = '管理员';
      color = Colors.purple;
      break;
    case 'user':
      label = '用户';
      color = Colors.orange;
      break;
    case 'legacy':
    default:
      label = '历史';
      color = Colors.grey;
      break;
  }
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
    decoration: BoxDecoration(
      color: color.withValues(alpha: isDark ? 0.2 : 0.12),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 10,
        color: color,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

Widget _buildVerifiedBadge(bool isDark) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
    decoration: BoxDecoration(
      color: Colors.green.withValues(alpha: isDark ? 0.2 : 0.12),
      borderRadius: BorderRadius.circular(4),
    ),
    child: const Text(
      '已核验',
      style: TextStyle(
        fontSize: 10,
        color: Colors.green,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

Widget _buildMetricItem(String label, String value, bool isDark,
    {Color? color}) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: TextStyle(
          fontSize: 11,
          color: isDark ? Colors.white54 : Colors.black54,
        ),
      ),
      const SizedBox(height: 2),
      Text(
        value,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.bold,
          color: color ?? (isDark ? Colors.white : Colors.black87),
        ),
      ),
    ],
  );
}

Widget _buildPreviewImpactCard(
    GovernanceMergePreviewResult preview, bool isDark) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      AppCardSurface(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1B232D) : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: _buildMetricItem(
                    '教师实体',
                    '${1 + preview.loserIds.length} → 1',
                    isDark,
                  ),
                ),
                Expanded(
                  child: _buildMetricItem(
                    '评价迁移',
                    '${preview.ratingsMigrated} 条',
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
                    '重复归档',
                    '${preview.ratingsSoftDeleted} 条',
                    isDark,
                    color:
                        preview.ratingsSoftDeleted > 0 ? Colors.orange : null,
                  ),
                ),
                Expanded(
                  child: _buildMetricItem(
                    '投票重挂',
                    '${preview.votesMigrated} 票',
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
                    '提交归并',
                    '${preview.submissionsSuperseded} 条',
                    isDark,
                  ),
                ),
                Expanded(
                  child: _buildMetricItem(
                    '状态标记',
                    'loser 保留 tombstone',
                    isDark,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      if (preview.ratingConflicts.isNotEmpty) ...[
        const SizedBox(height: 10),
        AppCardSurface(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: Colors.amber.withValues(alpha: isDark ? 0.2 : 0.1),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(
              color: isDark ? Colors.amber[700]! : Colors.amber[300]!,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      color: Colors.amber, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '发现 ${preview.ratingConflicts.length} 名用户同时评价过合并目标与候选：',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.amber[200] : Colors.amber[900],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                '系统将依据规则自动保留最新一条评价，其余评价转入归档，避免违反单用户唯一评价约束。',
                style: TextStyle(fontSize: 12, height: 1.4),
              ),
            ],
          ),
        ),
      ],
      if (!preview.mergeAllowed && preview.blockReason.isNotEmpty) ...[
        const SizedBox(height: 10),
        AppCardSurface(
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
                  preview.blockReason,
                  style: const TextStyle(
                    color: Colors.red,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    ],
  );
}
