import 'package:flutter/material.dart';

import '../../models/teacher_governance.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../widgets/app_card.dart';
import 'package:shenliyuan/theme/app_icons.dart';

Widget buildMergeMetric(String label, String value, bool isDark,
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

Widget buildTeacherMergeImpact(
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
                  child: buildMergeMetric(
                    '教师实体',
                    '${1 + preview.loserIds.length} → 1',
                    isDark,
                  ),
                ),
                Expanded(
                  child: buildMergeMetric(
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
                  child: buildMergeMetric(
                    '重复归档',
                    '${preview.ratingsSoftDeleted} 条',
                    isDark,
                    color:
                        preview.ratingsSoftDeleted > 0 ? Colors.orange : null,
                  ),
                ),
                Expanded(
                  child: buildMergeMetric(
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
                  child: buildMergeMetric(
                    '提交归并',
                    '${preview.submissionsSuperseded} 条',
                    isDark,
                  ),
                ),
                Expanded(
                  child: buildMergeMetric(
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
                  const Icon(AppIcons.warn,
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
              const Icon(AppIcons.block, color: Colors.red, size: 20),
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
