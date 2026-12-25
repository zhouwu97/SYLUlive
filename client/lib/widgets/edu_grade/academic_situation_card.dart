import 'package:flutter/material.dart';
import '../../models/edu_academic_situation.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme_tokens.dart';
import '../app_card.dart';

/// 官方学业概览卡片（置于“学业总览”顶部）
class AcademicSituationCard extends StatelessWidget {
  final EduAcademicSituation? situation;
  final bool isLoading;
  final bool isRefreshing;
  final String? errorMessage;
  final DateTime? updatedAt;
  final VoidCallback? onRetry;

  const AcademicSituationCard({
    super.key,
    required this.situation,
    this.isLoading = false,
    this.isRefreshing = false,
    this.errorMessage,
    this.updatedAt,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = AppThemeTokens.of(context).textPrimary;
    final subColor = AppThemeTokens.of(context).textSecondary;
    final borderColor =
        isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE4E4EA);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: AppCardSurface(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        decoration: BoxDecoration(
          color: AppThemeTokens.of(context).card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: borderColor),
          boxShadow: isDark
              ? null
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.035),
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 顶栏：标题 + 同步时间 + 刷新状态
            Row(
              children: [
                Text(
                  '学业概览',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: titleColor,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: situation == null
                      ? const SizedBox.shrink()
                      : Text(
                          _syncText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                          style: TextStyle(fontSize: 12, color: subColor),
                        ),
                ),
                if (isRefreshing || isLoading) ...[
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation(
                          AppThemeTokens.of(context).primary),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),

            // 主内容：官方 GPA 双指标
            if (situation != null) ...[
              Row(
                children: [
                  Expanded(
                    child: _buildGpaMetric(
                      title: '全部课程 GPA',
                      value: situation!.allGpa?.toStringAsFixed(2) ?? '--',
                      valueColor: titleColor,
                      subColor: subColor,
                    ),
                  ),
                  Container(
                    width: 1,
                    height: 36,
                    color: isDark ? Colors.white12 : const Color(0xFFE4E4EA),
                  ),
                  Expanded(
                    child: _buildGpaMetric(
                      title: '学位课程 GPA',
                      value: situation!.degreeGpa?.toStringAsFixed(2) ?? '--',
                      valueColor: titleColor,
                      subColor: subColor,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      [
                        '已通过 ${situation!.passedCourses}',
                        if (situation!.inProgressCourses > 0)
                          '在读 ${situation!.inProgressCourses}',
                        if (situation!.notStartedCourses > 0)
                          '未修 ${situation!.notStartedCourses}',
                        '共 ${situation!.totalCourses}',
                      ].join(' · '),
                      style: TextStyle(fontSize: 13, color: subColor),
                    ),
                  ),
                  if (situation!.failedCourses > 0) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: isDark
                            ? AppColors.dangerSurfaceDark
                            : AppColors.dangerSurfaceLight,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '未通过 ${situation!.failedCourses} 门',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.dangerText(isDark),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ] else if (isLoading) ...[
              const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    '正在获取教务官方学业概览…',
                    style: TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                ),
              ),
            ] else ...[
              // 空或异常状态
              Row(
                children: [
                  Expanded(
                    child: Text(
                      errorMessage ?? '暂未获取到官方学业概览',
                      style: TextStyle(fontSize: 13, color: subColor),
                    ),
                  ),
                  if (onRetry != null)
                    TextButton(
                      onPressed: onRetry,
                      child: const Text('重试'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildGpaMetric({
    required String title,
    required String value,
    required Color valueColor,
    required Color subColor,
  }) {
    return Column(
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 26,
            height: 1,
            fontWeight: FontWeight.w700,
            color: valueColor,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          title,
          style: TextStyle(
            fontSize: 12,
            color: subColor,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  String get _syncText {
    final time = updatedAt?.toLocal();
    if (time == null) return '暂未记录同步时间';
    String pad(int value) => value.toString().padLeft(2, '0');
    return '${time.month} 月 ${time.day} 日 ${pad(time.hour)}:${pad(time.minute)} 同步';
  }
}
