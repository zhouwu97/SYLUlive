import 'package:flutter/material.dart';

import '../../../models/water_section.dart';
import '../../../theme/app_colors.dart';
import '../../../theme/app_palette.dart';
import '../../../theme/app_text_styles.dart';
import '../../../theme/app_theme_tokens.dart';
import '../../../widgets/water_section/section_avatar.dart';

/// 发帖页正文下方的「发布到」一行，点开选择版块。
class PublishSectionSelector extends StatelessWidget {
  final WaterSection section;
  final VoidCallback onTap;

  const PublishSectionSelector({
    super.key,
    required this.section,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final accent = section.colorHex.isNotEmpty
        ? colorHexToColor(section.colorHex, fallback: tokens.primary)
        : tokens.primary;
    final line = BorderSide(color: tokens.divider, width: .5);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          label: '发布到${section.title}',
          excludeSemantics: true,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              child: Container(
                key: const ValueKey('publish-section-surface'),
                constraints: const BoxConstraints(minHeight: 54),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  border: Border(top: line, bottom: line),
                ),
                child: Row(
                  children: [
                    Text(
                      '发布到',
                      style: TextStyle(fontSize: 16, color: tokens.textPrimary),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          SectionAvatar(
                            section: section,
                            size: 22,
                            radius: 11,
                            accentColor: accent,
                            isDark: tokens.isDark,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              section.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded,
                    size: 20,
                    color: AppThemeTokens.of(context).chevron),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (section.isSensitive)
          _SensitiveNotice(
            text: section.noticeText.trim().isNotEmpty
                ? section.noticeText.trim()
                : '请避免泄露个人隐私、联系方式或未经核实的信息',
          ),
      ],
    );
  }
}

class _SensitiveNotice extends StatelessWidget {
  final String text;

  const _SensitiveNotice({required this.text});

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.isDark
            ? AppColors.warningSurfaceDark
            : AppColors.warningSurfaceLight,
        borderRadius: BorderRadius.circular(AppShape.of(context).md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline_rounded,
            size: 16,
            color: AppThemeTokens.of(context).warning,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: AppTextStyles.labelMedium
                  .copyWith(color: tokens.textSecondary, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
