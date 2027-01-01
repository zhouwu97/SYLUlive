import 'package:flutter/material.dart';
import '../../models/edu_grade.dart';
import '../../theme/app_theme_tokens.dart';
import '../app_card.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class GradeCourseItem extends StatelessWidget {
  final EduGrade grade;
  final VoidCallback? onTap;
  final bool isNew;

  const GradeCourseItem({
    super.key,
    required this.grade,
    this.onTap,
    this.isNew = false,
  });

  static Color gradeColor(
    String displayGrade,
    bool? isPassed,
    BuildContext context,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (isPassed == false) {
      return isDark ? const Color(0xFFFF8A80) : const Color(0xFFC93434);
    }
    return AppThemeTokens.of(context).textPrimary;
  }

  @override
  Widget build(BuildContext context) {
    final scoreColor = gradeColor(grade.displayGrade, grade.isPassed, context);

    final titleColor = AppThemeTokens.of(context).textPrimary;
    final metaColor = appContentSecondaryColor(
        context, AppThemeTokens.of(context).textSecondary);
    final gpa = grade.effectiveGpa;
    final meta = [
      '${grade.credits.toStringAsFixed(1)} 学分',
      if (gpa != null) '绩点 ${gpa.toStringAsFixed(2)}',
      if (grade.isDegree) '学位课',
    ];

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 13, 12, 13),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      text: grade.name,
                      children: [
                        if (isNew)
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: _tag(context, '新', danger: false),
                            ),
                          ),
                        if (grade.isPassed == false)
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: _tag(context, '未通过', danger: true),
                            ),
                          ),
                      ],
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      height: 1.35,
                      fontWeight: FontWeight.w500,
                      color: titleColor,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    meta.join(' · '),
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.3,
                      color: metaColor,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 88),
              child: Text(
                grade.scoreLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: _scoreFontSize(grade.scoreLabel),
                  height: 1.1,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: scoreColor,
                ),
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 2),
              Icon(AppIcons.right,
                    size: 20,
                    color: AppThemeTokens.of(context).chevron),
            ],
          ],
        ),
      ),
    );
  }

  double _scoreFontSize(String value) {
    final text = value.trim();
    if (text.length >= 3 && double.tryParse(text) == null) {
      return 17;
    }
    return 20;
  }

  Widget _tag(BuildContext context, String label, {required bool danger}) {
    final tokens = AppThemeTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: danger
            ? gradeColor('', false, context).withValues(alpha: .1)
            : tokens.primaryContainer,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          height: 1.1,
          fontWeight: FontWeight.w600,
          color: danger
              ? gradeColor('', false, context)
              : tokens.onPrimaryContainer,
        ),
      ),
    );
  }
}
