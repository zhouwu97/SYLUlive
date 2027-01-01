import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import '../../theme/app_spacing.dart';
import '../app_card.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 液态底栏与毛玻璃共用的预设行。
class SettingsEffectOption<T> extends StatelessWidget {
  const SettingsEffectOption({
    super.key,
    required this.value,
    required this.title,
    required this.description,
    required this.selected,
    required this.onTap,
    this.enabled = true,
  });

  final T value;
  final String title;
  final String description;
  final bool selected;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final opacity = enabled ? 1.0 : .5;
    return Semantics(
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: selected,
      enabled: enabled,
      label: '$title，$description',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg, vertical: 10),
            child: Row(children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                          fontSize: 16,
                          height: 1.35,
                          color:
                              tokens.textPrimary.withValues(alpha: opacity),
                        )),
                    const SizedBox(height: 1),
                    Text(description,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: appContentSecondaryColor(
                                  context, tokens.textSecondary)
                              .withValues(alpha: opacity),
                        )),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Icon(
                selected
                    ? AppIcons.okFill
                    : AppIcons.radioOff,
                size: 22,
                color: (selected ? tokens.primary : tokens.textTertiary)
                    .withValues(alpha: opacity),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
