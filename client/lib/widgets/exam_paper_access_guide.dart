import 'package:flutter/material.dart';
import 'app_card.dart';
import 'package:shenliyuan/theme/app_icons.dart';

enum ExamPaperAccessGuideType { login, eduVerification }

class ExamPaperAccessGuide extends StatelessWidget {
  final ExamPaperAccessGuideType type;
  final VoidCallback onAction;
  final String? detail;
  final VoidCallback? onRetry;

  const ExamPaperAccessGuide({
    super.key,
    required this.type,
    required this.onAction,
    this.detail,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final isLogin = type == ExamPaperAccessGuideType.login;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: AppCard(
          margin: const EdgeInsets.all(24),
          elevation: 0,
          color: Theme.of(context)
              .colorScheme
              .surfaceContainerHighest
              .withValues(alpha: 0.72),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .primary
                        .withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    isLogin
                        ? AppIcons.login
                        : AppIcons.shield,
                    size: 34,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  isLogin ? '登录后使用试卷库' : '登记教务配置后使用',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 10),
                Text(
                  detail ??
                      (isLogin
                          ? '登录后可查看教务配置并使用试卷库。'
                          : '在教务入口登记本科或研究生账号后，即可浏览、下载和投稿。'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        height: 1.5,
                      ),
                ),
                const SizedBox(height: 22),
                FilledButton.icon(
                  onPressed: onAction,
                  icon: Icon(isLogin ? AppIcons.login : AppIcons.campus),
                  label: Text(isLogin ? '去登录' : '去配置教务'),
                ),
                if (onRetry != null)
                  TextButton(onPressed: onRetry, child: const Text('重试同步')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
