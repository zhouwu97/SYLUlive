import 'package:flutter/material.dart';

import 'app_palette.dart';
import 'app_spacing.dart';
import 'app_text_styles.dart';
import 'app_theme_tokens.dart';
import 'app_icons.dart';

class CampusPanel extends StatelessWidget {
  const CampusPanel({super.key, required this.child, this.padding, this.title});

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final palette = AppThemeTokens.of(context);
    final radius = BorderRadius.circular(AppShape.of(context).lg);
    final panel = Material(
      color: palette.card,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: palette.cardBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
    );
    if (title == null) return panel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding:
              const EdgeInsets.only(left: AppSpacing.xs, bottom: AppSpacing.sm),
          child: Text(title!,
              style: AppTextStyles.titleMedium
                  .copyWith(color: palette.textPrimary)),
        ),
        panel,
      ],
    );
  }
}

class CampusRow extends StatelessWidget {
  const CampusRow({
    super.key,
    required this.title,
    this.subtitle,
    this.tags,
    this.icon,
    this.trailing,
    this.onTap,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final List<Widget>? tags;
  final IconData? icon;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final palette = AppThemeTokens.of(context);
    return InkWell(
      onTap: enabled ? onTap : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg, vertical: AppSpacing.md),
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, size: 21, color: palette.textSecondary),
              const SizedBox(width: AppSpacing.md),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: AppTextStyles.bodyMedium.copyWith(
                        color: enabled
                            ? palette.textPrimary
                            : palette.textSecondary,
                        fontWeight: FontWeight.w600,
                      )),
                  if (subtitle != null) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Text(subtitle!,
                        style: AppTextStyles.bodyMedium
                            .copyWith(color: palette.textSecondary)),
                  ],
                  if (tags != null) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.xs,
                        children: tags!),
                  ],
                ],
              ),
            ),
            if (trailing != null || enabled && onTap != null) ...[
              const SizedBox(width: AppSpacing.sm),
              trailing ??
                  Icon(AppIcons.right,
                      size: 20, color: palette.textSecondary),
            ],
          ],
        ),
      ),
    );
  }
}

class CampusTag extends StatelessWidget {
  const CampusTag(this.label, {super.key, this.emphasized = false});

  final String label;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final palette = AppThemeTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: emphasized ? palette.primaryContainer : palette.tagBackground,
        borderRadius: BorderRadius.circular(AppShape.of(context).sm),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
        child: Text(label,
            style: AppTextStyles.labelMedium.copyWith(
              color: emphasized ? palette.onPrimaryContainer : palette.tagText,
            )),
      ),
    );
  }
}

class CampusStateCard extends StatelessWidget {
  const CampusStateCard({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actions = const [],
  });

  final IconData icon;
  final String title;
  final String message;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final palette = AppThemeTokens.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.xxl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: CampusPanel(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              children: [
                CircleAvatar(
                  radius: 30,
                  backgroundColor: palette.primaryContainer,
                  foregroundColor: palette.onPrimaryContainer,
                  child: Icon(icon, size: 30),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(title,
                    textAlign: TextAlign.center,
                    style: AppTextStyles.titleMedium
                        .copyWith(color: palette.textPrimary)),
                const SizedBox(height: AppSpacing.sm),
                Text(message,
                    textAlign: TextAlign.center,
                    style: AppTextStyles.bodyMedium
                        .copyWith(color: palette.textSecondary)),
                if (actions.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.lg),
                  Wrap(
                      alignment: WrapAlignment.center,
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.xs,
                      children: actions),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
