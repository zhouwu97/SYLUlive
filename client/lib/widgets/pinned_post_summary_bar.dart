import 'package:flutter/material.dart';

import '../models/post.dart';
import '../theme/app_text_styles.dart';
import '../theme/app_theme_tokens.dart';
import 'app_bottom_sheet.dart';
import 'app_card.dart';
import 'feed/feed_post_layout.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 列表顶部的置顶帖一行，多条时点开选择。
class PinnedPostSummaryBar extends StatelessWidget {
  final List<Post> posts;
  final ValueChanged<Post> onOpenPost;
  final String label;

  const PinnedPostSummaryBar({
    super.key,
    required this.posts,
    required this.onOpenPost,
    this.label = '置顶',
  });

  @override
  Widget build(BuildContext context) {
    if (posts.isEmpty) return const SizedBox.shrink();
    final tokens = AppThemeTokens.of(context);

    return AppCardSurface(
      applyCardStyle: false,
      themeArt: false,
      followCardOpacity: false,
      decoration: BoxDecoration(color: FeedSharedSurface.colorOf(context)),
      foregroundDecoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.divider, width: .5)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () => posts.length == 1
              ? onOpenPost(posts.first)
              : _showPinnedSheet(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                FeedPostBadge.pinned(context, label),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    posts.first.feedText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.feedBody
                        .copyWith(color: tokens.textPrimary),
                  ),
                ),
                if (posts.length > 1) ...[
                  const SizedBox(width: 8),
                  Text('共${posts.length}条',
                      style: AppTextStyles.feedMeta
                          .copyWith(color: tokens.textSecondary)),
                ],
                Icon(
                  posts.length > 1
                      ? AppIcons.down
                      : AppIcons.right,
                  size: 20,
                  color: tokens.textTertiary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showPinnedSheet(BuildContext context) {
    showAppModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) {
        return ListView.separated(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          itemCount: posts.length,
          separatorBuilder: (_, __) => const AppCardDivider(height: 1),
          itemBuilder: (context, index) {
            final post = posts[index];
            return ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              title: Text(
                post.feedText,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () {
                Navigator.pop(context);
                onOpenPost(post);
              },
            );
          },
        );
      },
    );
  }
}
