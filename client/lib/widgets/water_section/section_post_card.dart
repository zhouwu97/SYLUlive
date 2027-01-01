import 'package:flutter/material.dart';
import '../../config/team_recruitment_availability.dart';
import 'package:provider/provider.dart';

import '../../models/post.dart';
import '../../models/user.dart';
import '../../models/water_section.dart';
import '../../providers/auth_provider.dart';
import '../../providers/post_provider.dart';
import '../../screens/user_home_screen.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../utils/app_feedback.dart';
import '../../utils/post_clipboard.dart';
import '../../utils/post_media_access.dart';
import '../../utils/post_share_link.dart';
import '../post_media/post_media_view.dart';
import '../feed/feed_post_layout.dart';
import 'package:shenliyuan/theme/app_icons.dart';

const _ignoredLegacyTopicLabels = {'其他', '其它', '默认', '未分类', '综合'};

/// 版块 Feed 帖子卡片。
///
/// 排版与首页帖子一致，只额外显示本版等级和组队信息。
class SectionPostCard extends StatelessWidget {
  final Post post;
  final WaterSection section;
  final Color accentColor;
  final bool? isDark;
  final VoidCallback? onTap;
  final ValueChanged<int>? onAuthorTap;

  const SectionPostCard({
    super.key,
    required this.post,
    required this.section,
    required this.accentColor,
    this.isDark,
    this.onTap,
    this.onAuthorTap,
  });

  @override
  Widget build(BuildContext context) {
    final dark = isDark ?? Theme.of(context).brightness == Brightness.dark;
    final authUser = context.watch<AuthProvider>().user;
    final isMine = authUser != null && post.author?.id == authUser.id;
    final author = isMine ? authUser : post.author;
    final avatar = isMine ? authUser.avatar : (post.author?.avatar ?? '');
    final nickname =
        isMine ? authUser.nickname : (post.author?.nickname ?? '匿名');
    final validImages = post.images
        .where((image) => image.resolvedOriginUrl.trim().isNotEmpty)
        .toList(growable: false);
    final rawLegacyTag = _findTagName(post.waterTagId);
    final legacyTag = _ignoredLegacyTopicLabels.contains(rawLegacyTag.trim())
        ? ''
        : rawLegacyTag;
    final text = post.feedText;

    final live = context.select<PostProvider?, Post?>(
            (provider) => provider?.postFor(post.id)) ??
        post;
    return FeedPostLayout(
      nickname: nickname,
      avatar: avatar,
      author: author,
      meta: [
        feedPostTime(post.createdAt),
        if (legacyTag.isNotEmpty) legacyTag,
      ].join(' · '),
      badges: [
        if (post.waterSectionAuthorMeta != null)
          _buildSectionLevelBadge(post.waterSectionAuthorMeta!),
        if (post.isActivePinned) FeedPostBadge.pinned(context, '置顶'),
        if (post.isFeatured || post.waterSectionFeatured)
          FeedPostBadge.featured(context, '精华'),
      ],
      onTap: onTap,
      onLongPress: () => _copyPostContent(context),
      onAuthorTap: () => _openAuthor(context, author),
      children: [
        if (text.isNotEmpty) FeedPostText(text),
        if (teamRecruitmentAvailable && post.teamRecruitment != null) ...[
          const SizedBox(height: AppSpacing.sm),
          _buildTeamSummary(post.teamRecruitment!, dark),
        ],
        if (validImages.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          PostMediaView(
            images: validImages,
            variant: PostMediaVariant.sectionFeed,
            onTap: onTap,
            access: resolvePostMediaAccess(context, post),
          ),
        ],
        FeedPostActions(
          replyCount: post.replyCount,
          likeCount: live.likeCount,
          viewCount: post.viewCount,
          liked: live.isLiked,
          onShare: () => sharePostLink(context, post),
        ),
      ],
    );
  }

  Widget _buildSectionLevelBadge(WaterSectionAuthorMeta meta) {
    final label = meta.title.isEmpty
        ? 'Lv.${meta.level}'
        : 'Lv.${meta.level} ${meta.title}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w600,
          color: accentColor,
          height: 1.1,
        ),
      ),
    );
  }

  Widget _buildTeamSummary(TeamRecruitmentMeta meta, bool dark) {
    final status = switch (meta.effectiveStatus) {
      'full' => '已满员',
      'closed' => '已关闭',
      'expired' => '已截止',
      _ => '招募中',
    };
    final color = meta.isRecruiting
        ? accentColor
        : (dark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight);
    final roles = meta.roles.length > 2
        ? '${meta.roles.take(2).join(' · ')} · 等 ${meta.roles.length} 个方向'
        : meta.roles.join(' · ');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.12 : 0.07),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        children: [
          Icon(AppIcons.group, size: 16, color: color),
          const SizedBox(width: 6),
          Text(
            status,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '还缺 ${meta.remainingCount} 人 · $roles',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: dark
                    ? AppColors.textSecondaryDark
                    : AppColors.textSecondaryLight,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _copyPostContent(BuildContext context) async {
    final copied = await PostClipboard.copy(post);
    if (!context.mounted || !copied) return;
    AppFeedback.success('帖子正文已复制', context: context);
  }

  String _findTagName(int? tagId) {
    if (tagId == null || tagId <= 0) return '';
    for (final tag in section.tags) {
      if (tag.id == tagId) return tag.name;
    }
    return '';
  }

  void _openAuthor(BuildContext context, User? author) {
    if (author == null) return;
    if (onAuthorTap != null) {
      onAuthorTap!(author.id);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => UserHomeScreen(userId: author.id)),
    );
  }
}
