import 'package:shenliyuan/widgets/app_bottom_sheet.dart';
import 'package:shenliyuan/theme/app_theme_tokens.dart';
import 'package:timetable/campus_theme.dart' show AppSheetHandle;
import 'package:flutter/material.dart';
import '../../models/edu_grade.dart';
import '../../utils/edu_semester_utils.dart';
import '../app_card.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class GradeSummaryCard extends StatelessWidget {
  final String selectedYear;
  final int selectedSemester;
  final List<EduGrade> grades;
  final bool hasValidData;
  final DateTime? updatedAt;
  final bool isRefreshing;

  const GradeSummaryCard({
    super.key,
    required this.selectedYear,
    required this.selectedSemester,
    required this.grades,
    this.hasValidData = true,
    this.updatedAt,
    this.isRefreshing = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final courseCount = hasValidData ? grades.length.toString() : '--';
    final termGpa = EduGrade.computeWeightedGpa(grades);
    final gpaText = termGpa?.toStringAsFixed(2) ?? '--';

    final titleColor = AppThemeTokens.of(context).textPrimary;
    final subColor = appContentSecondaryColor(
        context, AppThemeTokens.of(context).textSecondary);
    final accentColor =
        AppThemeTokens.of(context).primary;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
      child: AppCardSurface(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(
          color: AppThemeTokens.of(context).card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : const Color(0xFFE4E4EA),
          ),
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
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    EduSemester.fullLabel(selectedYear, selectedSemester),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: titleColor,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text(
                        '$courseCount 门课程',
                        style: TextStyle(
                          fontSize: 13,
                          color: subColor,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (isRefreshing) ...[
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 11,
                          height: 11,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.6,
                            valueColor: AlwaysStoppedAnimation(accentColor),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    updatedAt != null
                        ? '上次更新 ${updatedAt!.toLocal().month} 月 ${updatedAt!.toLocal().day} 日 ${updatedAt!.toLocal().hour.toString().padLeft(2, '0')}:${updatedAt!.toLocal().minute.toString().padLeft(2, '0')}${isRefreshing ? ' · 正在连接教务…' : ''}'
                        : (isRefreshing ? '正在连接教务…' : '暂无同步记录'),
                    style: TextStyle(
                      fontSize: 12,
                      color: subColor,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Tooltip(
              message: '学期 GPA 加权说明',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _showGpaExplanation(context),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '学期 GPA',
                          style: TextStyle(
                            fontSize: 12,
                            color: subColor,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          AppIcons.info,
                          size: 13,
                          color: subColor,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      gpaText,
                      style: TextStyle(
                        fontSize: 34,
                        height: 1,
                        fontWeight: FontWeight.w700,
                        color: titleColor,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showGpaExplanation(BuildContext context) {
    showAppModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return AppCardSurface(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
          decoration: BoxDecoration(
            color: AppThemeTokens.of(context).card,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Center(
                child: AppSheetHandle(),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Icon(
                    AppIcons.info,
                    size: 20,
                    color: AppThemeTokens.of(context).primary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '学期 GPA 计算说明',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppThemeTokens.of(context).textPrimary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '• 计算公式：Σ(单科绩点 × 学分) ÷ Σ学分\n'
                '• 仅纳入当前学期教务已公布成绩且具备绩点的课程，无绩点或免修课程不参与加权。\n'
                '• 本处为客户端加权计算结果，最终评奖评优与官方成绩单请以学校教务系统为准。',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color:
                      AppThemeTokens.of(context).textSecondary,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
