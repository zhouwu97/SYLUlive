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
          Builder(
              builder: (context) => FilledButton.tonalIcon(
                    style: AppThemeTokens.of(context).tonalButton,
                    onPressed: onRefresh,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('刷新'),
                  )),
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
