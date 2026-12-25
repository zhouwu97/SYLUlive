import 'package:flutter/material.dart';

import '../../models/edu_credit_requirement.dart';
import '../../theme/app_theme_tokens.dart';
import '../settings/settings_section.dart';
import '../settings/settings_tile.dart';

/// 学业总览末尾的提高课程，不和普通模块混排，也不标记为风险或必选项。
class ImprovementCourseSection extends StatelessWidget {
  final List<EduRequirementCourse> courses;

  const ImprovementCourseSection({super.key, required this.courses});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '提高课程',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: AppThemeTokens.of(context).textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          SettingsSection(
            children: [
              for (final course in courses)
                SettingsTile(
                  title: course.courseName,
                  subtitle: [
                    '${course.creditsText} 学分',
                    if (course.actualTermText.isNotEmpty) course.actualTermText,
                    if (course.showSuggestedTerm &&
                        course.suggestedTermText.isNotEmpty)
                      '建议 ${course.suggestedTermText}',
                  ].join(' · '),
                  value:
                      course.completed == true ? course.grade ?? '已修读' : '未修读',
                ),
            ],
          ),
        ],
      ),
    );
  }
}
