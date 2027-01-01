import 'package:flutter/material.dart';

import '../../../theme/app_colors.dart';
import '../../../theme/app_palette.dart';
import '../../../theme/app_text_styles.dart';
import '../../../theme/app_theme_tokens.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class PublishSectionSelector extends StatelessWidget {
  const PublishSectionSelector({
    super.key,
    required this.title,
    required this.onTap,
    required this.count,
    this.notice,
  });

  final String title;
  final VoidCallback? onTap;
  final String count;
  final String? notice;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (notice != null)
          _SensitiveNotice(
              text: notice!.trim().isNotEmpty
                  ? notice!
                  : '请避免泄露个人隐私、联系方式或未经核实的信息'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Semantics(
                  label: '发布到$title',
                  button: true,
                  excludeSemantics: true,
                  onTap: onTap,
                  child: TextButton(
                    key: const ValueKey('publish-section-surface'),
                    onPressed: onTap,
                    style: TextButton.styleFrom(
                      foregroundColor: tokens.primary,
                      backgroundColor: tokens.primary.withValues(alpha: .10),
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
                      textStyle: Theme.of(context)
                          .textTheme
                          .labelMedium
                          ?.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(AppIcons.map, size: 16),
                      const SizedBox(width: 4),
                      Flexible(
                          child: Text(title,
                              maxLines: 1, overflow: TextOverflow.ellipsis)),
                      const Icon(AppIcons.down, size: 18),
                    ]),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(count,
                  style: TextStyle(fontSize: 12, color: tokens.textSecondary)),
            ],
          ),
        ),
        Divider(height: 1, thickness: .5, color: tokens.divider),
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
            AppIcons.info,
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
