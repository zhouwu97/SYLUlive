import 'package:flutter/material.dart';

import '../../models/competition.dart';
import 'competition_status_helper.dart';
import 'competition_ui_tokens.dart';
import '../../theme/app_theme_tokens.dart';
import '../app_card.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class CompetitionStudentEventCard extends StatelessWidget {
  final CompetitionEvent event;
  final VoidCallback onTap;
  final VoidCallback onAddPlan;
  final VoidCallback onJoinedTap;
  final VoidCallback? onWhyTap;
  final bool joined;
  final bool isAdding;
  final bool showRecommendations;

  const CompetitionStudentEventCard({
    super.key,
    required this.event,
    required this.onTap,
    required this.onAddPlan,
    required this.onJoinedTap,
    this.onWhyTap,
    this.joined = false,
    this.isAdding = false,
    this.showRecommendations = true,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final status = resolveCompetitionStatus(event, isDark);
    final candidateMode = event.coreReason.trim().isNotEmpty;
    final manualLabel = competitionManualRatingShort(event.competitionRating);
    final schoolLabel = competitionSchoolRecognitionShort(
      status: event.schoolRecognitionStatus,
      grade: event.schoolRecognitionGrade,
    );
    // 匹配度只出现在候选链路（目录列表不带 match_tier），
    // 徽标同时带图标与文字，不依赖颜色单独表达档位（ACCESSIBILITY §Dark）。
    final matchTierLabel = competitionMatchTierLabel(event.matchTier);
    final matchBasisSummary = competitionMatchBasisSummary(
      basis: event.matchBasis,
      clusters: event.matchedClusters,
    );

    return AppCardSurface(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: CompetitionUiTokens.cardDecoration(isDark),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(CompetitionUiTokens.cardRadius),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                event.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16.5,
                  height: 1.35,
                  fontWeight: FontWeight.w700,
                  color: CompetitionUiTokens.titleColor(isDark),
                ),
              ),
              const SizedBox(height: 8),
              if (matchTierLabel.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      _matchPill(matchTierLabel, event.matchTier, isDark),
                      if (matchBasisSummary.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            matchBasisSummary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.3,
                              color: CompetitionUiTokens.subColor(isDark),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (manualLabel.isNotEmpty)
                    _pill(context, manualLabel, highlight: true),
                  if (schoolLabel.isNotEmpty) _pill(context, schoolLabel),
                  if (event.competitionLevel.isNotEmpty)
                    _pill(
                        context, competitionLevelLabel(event.competitionLevel)),
                  if (event.primaryCategory != null)
                    _pill(context, event.primaryCategory!.name),
                ],
              ),
              if (candidateMode) ...[
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      AppIcons.task,
                      size: 16,
                      color: CompetitionUiTokens.accent(isDark),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        event.coreReason.trim(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.45,
                          color: CompetitionUiTokens.titleColor(isDark),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (onWhyTap != null)
                      TextButton(
                        onPressed: onWhyTap,
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.only(left: 8),
                          minimumSize: const Size(0, 28),
                        ),
                        child: const Text('为什么'),
                      ),
                  ],
                ),
              ],
              if (candidateMode && event.cautions.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  event.cautions.take(2).join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: CompetitionUiTokens.warningColor(isDark),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (candidateMode && event.hasPendingInformation) ...[
                const SizedBox(height: 8),
                Text(
                  '信息待确认',
                  style: TextStyle(
                    fontSize: 12,
                    color: CompetitionUiTokens.warningColor(isDark),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _studentTimeText(event, status.label),
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: CompetitionUiTokens.subColor(isDark),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: isAdding
                        ? null
                        : joined
                            ? onJoinedTap
                            : onAddPlan,
                    icon: isAdding
                        ? const SizedBox.square(
                            dimension: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            joined ? AppIcons.check : AppIcons.plus,
                            size: 17,
                          ),
                    label: Text(
                      isAdding
                          ? '加入中'
                          : joined
                              ? '已加入'
                              : '加入计划',
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: CompetitionUiTokens.accentSoft(isDark),
                      foregroundColor:
                          AppThemeTokens.of(context).onPrimaryContainer,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 匹配度徽标：浅底 + 语义色文字 + 图标。
/// 图标是必需的——「高度匹配 / 可以探索」不能只靠颜色区分（ACCESSIBILITY §Dark）。
Widget _matchPill(String label, String tier, bool isDark) {
  final color = CompetitionUiTokens.matchTierColor(tier, isDark);
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: CompetitionUiTokens.matchTierSoft(tier, isDark),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(AppIcons.spark, size: 12, color: color),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            color: color,
            fontSize: 11,
            height: 1,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}

/// 标签：人工评级用淡蓝，其余中性灰。
Widget _pill(BuildContext context, String label, {bool highlight = false}) {
  final tokens = AppThemeTokens.of(context);
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: highlight ? tokens.primaryContainer : tokens.surfaceMuted,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      label,
      style: TextStyle(
        color: highlight ? tokens.onPrimaryContainer : tokens.textSecondary,
        fontSize: 12,
        height: 1.35,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

String _studentTimeText(CompetitionEvent event, String statusLabel) {
  final critical = getCompetitionCriticalTime(event);
  if (critical != null) return critical;
  return '报名：$statusLabel';
}
