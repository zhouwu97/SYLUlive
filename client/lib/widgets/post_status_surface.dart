import 'package:flutter/material.dart';

import '../theme/app_theme_tokens.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import 'app_card.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 帖子加载、失败和不存在共用内容底面，状态切换时保持尺寸和材质。
class PostStatusSurface extends StatelessWidget {
  const PostStatusSurface({
    super.key,
    required this.isLoading,
    required this.onRetry,
    this.error,
    this.loadingMessage = '正在加载帖子…',
    this.emptyMessage = '帖子不存在',
    this.plain = false,
  });

  final bool isLoading;
  final VoidCallback onRetry;
  final String? error;
  final String loadingMessage;
  final String emptyMessage;

  /// 页面自己已经铺了底，不再套一张卡片。
  final bool plain;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final content = SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isLoading) ...[
            const CircularProgressIndicator(),
            const SizedBox(height: AppSpacing.lg),
            Text(loadingMessage, textAlign: TextAlign.center),
          ] else if (error != null) ...[
            Icon(AppIcons.offline, size: 48, color: colors.onSurfaceVariant),
            const SizedBox(height: AppSpacing.lg),
            Text(error!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge
                    ?.copyWith(color: colors.onSurfaceVariant)),
            const SizedBox(height: AppSpacing.lg),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(AppIcons.refresh, size: 18),
              label: const Text('重试'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(44, 44),
                visualDensity: VisualDensity.standard,
              ),
            ),
          ] else
            Text(emptyMessage,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge
                    ?.copyWith(color: colors.onSurfaceVariant)),
        ],
      ),
    );
    if (plain) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xxl),
          child: content,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: AppCardSurface(
        key: const ValueKey('post-status-surface'),
        followCardOpacity: false,
        applyCardStyle: true,
        padding: const EdgeInsets.all(AppSpacing.xxl),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppThemeTokens.of(context).card,
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        child: content,
      ),
    );
  }
}
