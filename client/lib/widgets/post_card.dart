import 'package:flutter/material.dart';
import 'ai_bot_identity.dart';

import '../config/api_constants.dart';
import '../config/water_post_taxonomy.dart';
import '../models/post.dart';
import '../models/water_section.dart';
import '../providers/post_provider.dart';
import '../providers/water_section_provider.dart';
import '../screens/post_detail_screen.dart';
import '../screens/user_home_screen.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme_tokens.dart';
import '../theme/app_spacing.dart';
import '../utils/app_feedback.dart';
import '../utils/post_clipboard.dart';
import '../utils/post_media_access.dart';
import '../utils/post_share_link.dart';
import 'cached_avatar.dart';
import 'glass_container.dart';
import 'post_content_link_text.dart';
import 'post_media/post_media_view.dart';
import 'feed/feed_post_action_menu.dart';
import 'feed/feed_post_layout.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import 'motion/like_button.dart';

const _ignoredLegacyTopicLabels = {'其他', '其它', '默认', '未分类', '综合'};

bool _isMeaningfulLegacyTopicLabel(String label) =>
    label.trim().isNotEmpty &&
    !_ignoredLegacyTopicLabels.contains(label.trim());

class PostCard extends StatefulWidget {
  final Post post;
  final VoidCallback? onTap;
  final bool showPrice;
  final bool showWarning;
  final bool disableAuthorNavigation;
  final ValueChanged<int>? onAuthorTap;

  /// 评论按钮点击回调；为空时默认进入详情并滚到评论区，不自动聚焦输入框。
  final ValueChanged<Post>? onCommentTap;

  /// 卡片右上角操作菜单回调（FEED-3）。为空时不渲染菜单。
  final ValueChanged<FeedPostAction>? onPostAction;
  final bool allowNotInterested;
  final bool allowHideAuthor;
  final bool allowReport;

  const PostCard({
    super.key,
    required this.post,
    this.onTap,
    this.showPrice = false,
    this.showWarning = false,
    this.disableAuthorNavigation = false,
    this.onAuthorTap,
    this.onCommentTap,
    this.onPostAction,
    this.allowNotInterested = true,
    this.allowHideAuthor = true,
    this.allowReport = true,
  });

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  static final _invisibleNicknameCharacters =
      RegExp(r'[\s\u200B-\u200F\u202A-\u202E\u2060-\u206F\uFE00-\uFE0F\uFEFF]');

  /// 帖子状态统一从 Provider 读取；没有 Provider 的独立预览仍回退到入参快照。
  Post _displayPost(BuildContext context) {
    // 只跟随这一条帖子，点赞别的帖子时不重建。
    return context.select<PostProvider?, Post?>(
            (provider) => provider?.postFor(widget.post.id)) ??
        widget.post;
  }

  Post _readDisplayPost(BuildContext context) {
    return context.read<PostProvider?>()?.postFor(widget.post.id) ??
        widget.post;
  }

  Future<void> _toggleLike() async {
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn) {
      AppFeedback.info('请先登录', context: context);
      return;
    }
    final provider = context.read<PostProvider>();
    final current = _readDisplayPost(context);
    if (provider.isLikePending(current.id)) return;
    await provider.toggleLikeOptimistic(current);
  }

  void _handleCommentTap() {
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn) {
      AppFeedback.info('请先登录', context: context);
      return;
    }
    final post = _readDisplayPost(context);
    final callback = widget.onCommentTap;
    if (callback != null) {
      callback(post);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PostDetailScreen(
          postId: post.id,
          isMarket: post.boardId == 2,
          initialPost: post,
          scrollToReplies: true,
        ),
      ),
    );
  }

  Future<void> _copyPostContent() async {
    final copied = await PostClipboard.copy(_readDisplayPost(context));
    if (!mounted || !copied) return;
    AppFeedback.success('帖子正文已复制', context: context);
  }

  @override
  Widget build(BuildContext context) {
    final post = _displayPost(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenWidth = MediaQuery.of(context).size.width;
    final isDesktop = screenWidth > 600;

    // 优先使用当前登录用户的最新资料
    final authUser = context.watch<AuthProvider?>()?.user;
    final isMyPost = authUser != null && post.author?.id == authUser.id;
    final displayAvatar =
        isMyPost ? authUser.avatar : (post.author?.avatar ?? '');
    final nickname = (isMyPost ? authUser.nickname : post.author?.nickname)
        ?.trim();
    final displayNickname = nickname == null
        ? '匿名'
        : nickname.replaceAll(_invisibleNicknameCharacters, '').isEmpty
            ? '未设置昵称'
            : nickname;

    final validImageCount = post.images
        .where((image) => image.resolvedOriginUrl.trim().isNotEmpty)
        .length;

    if (post.boardId == 1) {
      return _buildFeedPost(
        context,
        post: post,
        avatar: displayAvatar,
        nickname: displayNickname,
        isMine: isMyPost,
        hasImages: validImageCount > 0,
      );
    }

    // 有图片时标题统一只显示一行
    final titleMaxLines = validImageCount > 0 ? 1 : 2;

    // 单图正文 1 行，多图正文 2 行，无图保持原来的 4 行
    final contentMaxLines = validImageCount == 1
        ? 1
        : validImageCount > 1
            ? 2
            : 4;

    return GlassContainer(
      margin: EdgeInsets.only(bottom: isDesktop ? 14 : 8),
      borderRadius: isDesktop ? 16 : 12,
      blur: 8,
      opacity: 1,
      backgroundColor: AppThemeTokens.of(context).card,
      borderColor:
          AppThemeTokens.of(context).outline,
      onTap: widget.onTap,
      child: Padding(
        padding: EdgeInsets.all(isDesktop ? 16 : 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.disableAuthorNavigation
                      ? null
                      : () => _openAuthor(context),
                  child: Container(
                    padding: EdgeInsets.all(isDesktop ? 2 : 1.5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [
                          Theme.of(context).primaryColor,
                          Theme.of(context).primaryColor.withValues(alpha: 0.6),
                        ],
                      ),
                    ),
                    child: CachedAvatar(
                      radius: isDesktop ? 20 : 16,
                      imageUrl: displayAvatar.isNotEmpty == true
                          ? ApiConstants.fullUrl(displayAvatar)
                          : null,
                      fallbackText: displayNickname,
                    ),
                  ),
                ),
                SizedBox(width: isDesktop ? 12 : 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.disableAuthorNavigation
                            ? null
                            : () => _openAuthor(context),
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                displayNickname,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: isDesktop ? 15 : 12,
                                  height: 1.15,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (post.waterSectionAuthorMeta != null) ...[
                              const SizedBox(width: 4),
                              _buildSectionLevelBadge(
                                  post.waterSectionAuthorMeta!),
                            ],
                          ],
                        ),
                      ),
                      AiBotIdentity(user: post.author),
                      SizedBox(height: isDesktop ? 2 : 0),
                      Text(
                        feedPostTime(post.createdAt),
                        style: TextStyle(
                          fontSize: isDesktop ? 12 : 10,
                          height: 1.1,
                          color: AppThemeTokens.of(context).textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.onPostAction != null) ...[
                  const SizedBox(width: 4),
                  FeedPostActionMenu(
                    isMine: isMyPost,
                    isDark: isDark,
                    onAction: widget.onPostAction!,
                    allowNotInterested: widget.allowNotInterested,
                    allowHideAuthor: widget.allowHideAuthor,
                    allowReport: widget.allowReport,
                  ),
                ],
              ],
            ),
            if (post.title.isNotEmpty) ...[
              SizedBox(height: isDesktop ? 12 : 6),
              Row(
                children: [
                  if (post.isModeratedHidden) ...[
                    _buildModeratedBadge(isDesktop),
                    const SizedBox(width: 6),
                  ],
                  if (post.isActivePinned) ...[
                    _buildPinnedBadge(isDesktop),
                    const SizedBox(width: 6),
                  ],
                  if (post.isFeatured) ...[
                    _buildFeaturedBadge(isDesktop, label: '精华'),
                    const SizedBox(width: 6),
                  ] else if (post.waterSectionFeatured) ...[
                    _buildFeaturedBadge(isDesktop, label: '版块精华'),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: Text(
                      post.title,
                      style: TextStyle(
                        fontSize: isDesktop ? 17 : 15,
                        fontWeight: FontWeight.bold,
                        height: 1.25,
                      ),
                      maxLines: titleMaxLines,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
            if (post.title.isNotEmpty) SizedBox(height: isDesktop ? 8 : 4),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPress: _copyPostContent,
              child: PostContentLinkText(
                text: post.content,
                maxLines: contentMaxLines,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppThemeTokens.of(context).textPrimary,
                  height: isDesktop ? 1.4 : 1.3,
                  fontSize: isDesktop ? 15 : 13,
                ),
              ),
            ),
            if (validImageCount > 0) ...[
              SizedBox(height: isDesktop ? 12 : 6),
              _buildImageGrid(context, post),
            ],
            if ((widget.showPrice && post.price > 0) || widget.showWarning) ...[
              const SizedBox(height: 8),
              _buildPriceOrWarningTag(context, post),
            ],
            if (post.boardId != 1 &&
                post.postType.isNotEmpty &&
                !widget.showWarning) ...[
              const SizedBox(height: 6),
              _buildTypeTag(post.postType),
            ],
            const SizedBox(height: 6),
            _buildBottomMeta(context),
          ],
        ),
      ),
    );
  }

  /// 普通帖子：没有标题，正文直接开头。
  Widget _buildFeedPost(
    BuildContext context, {
    required Post post,
    required String avatar,
    required String nickname,
    required bool isMine,
    required bool hasImages,
  }) {
    final labels = _waterLabels(context, post);
    final author =
        widget.disableAuthorNavigation ? null : () => _openAuthor(context);
    final text = post.feedText;
    return FeedPostLayout(
      nickname: nickname,
      avatar: avatar,
      author: post.author,
      meta: [
        feedPostTime(post.createdAt),
        if (labels.sectionLabel.isNotEmpty) labels.sectionLabel,
        if (_isMeaningfulLegacyTopicLabel(labels.tagLabel)) labels.tagLabel,
      ].join(' · '),
      badges: [
        if (post.isModeratedHidden)
          FeedPostBadge.featured(context, '限制展示'),
        if (post.isActivePinned) FeedPostBadge.pinned(context, '置顶'),
        if (post.isFeatured)
          FeedPostBadge.featured(context, '精华')
        else if (post.waterSectionFeatured)
          FeedPostBadge.featured(
              context, post.homeFeaturedPending ? '首页推荐待审核' : '版块精华'),
      ],
      menu: widget.onPostAction == null
          ? null
          : FeedPostActionMenu(
              isMine: isMine,
              isDark: Theme.of(context).brightness == Brightness.dark,
              onAction: widget.onPostAction!,
              allowNotInterested: widget.allowNotInterested,
              allowHideAuthor: widget.allowHideAuthor,
              allowReport: widget.allowReport,
            ),
      onTap: widget.onTap,
      onLongPress: _copyPostContent,
      onAuthorTap: author,
      children: [
        if (post.isArticle) ...[
          _buildArticleFeedSummary(context, post),
        ] else if (text.isNotEmpty)
          FeedPostText(text),
        if (hasImages) ...[
          const SizedBox(height: AppSpacing.sm),
          PostMediaView(
            images: post.isArticle && post.images.length > 3
                ? post.images.take(3).toList(growable: false)
                : post.images,
            variant: PostMediaVariant.homeFeed,
            onTap: widget.onTap,
            access: resolvePostMediaAccess(context, post),
          ),
        ],
        FeedPostActions(
          replyCount: post.replyCount,
          likeCount: post.likeCount,
          viewCount: post.viewCount,
          liked: post.isLiked,
          onComment: _handleCommentTap,
          onLike: _toggleLike,
          onShare: () => sharePostLink(context, post),
        ),
      ],
    );
  }

  Widget _buildArticleFeedSummary(BuildContext context, Post post) {
    final tokens = AppThemeTokens.of(context);
    final title = post.title.trim();
    final excerpt = post.content.trim().replaceAll(RegExp(r'\s+'), ' ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title.isNotEmpty)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                margin: const EdgeInsets.only(top: 2, right: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: tokens.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '文章',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: tokens.primary,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16.5,
                    height: 1.38,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
            ],
          )
        else
          Container(
            margin: const EdgeInsets.only(bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: tokens.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              '图文文章',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: tokens.primary,
              ),
            ),
          ),
        if (excerpt.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            excerpt,
            maxLines: title.isNotEmpty ? 2 : 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14.5,
              height: 1.5,
              color: title.isNotEmpty
                  ? tokens.textSecondary
                  : tokens.textPrimary,
            ),
          ),
        ],
      ],
    );
  }

  _WaterPostLabels _waterLabels(BuildContext context, Post post) {
    if (post.boardId != 1) return const _WaterPostLabels();
    final provider = context.watch<WaterSectionProvider?>();
    final section = provider?.getBySlug(post.postType);
    final sectionLabel = section?.title ?? waterCategoryLabelOf(post.postType);
    final tag = _findTag(section, post.waterTagId);
    return _WaterPostLabels(
      sectionLabel: sectionLabel,
      tagLabel: tag?.name ?? '',
    );
  }

  WaterSectionTag? _findTag(WaterSection? section, int? tagId) {
    if (section == null || tagId == null || tagId <= 0) return null;
    for (final tag in section.tags) {
      if (tag.id == tagId) return tag;
    }
    return null;
  }

  Widget _buildPriceOrWarningTag(BuildContext context, Post post) {
    if (widget.showWarning) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: AppThemeTokens.of(context).error.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppThemeTokens.of(context).error.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.warning, color: AppThemeTokens.of(context).error, size: 16),
            const SizedBox(width: 6),
            Text(
              post.price > 0
                  ? '涉案金额 ¥${post.price.toStringAsFixed(0)}'
                  : '曝光举报',
              style: TextStyle(
                color: AppThemeTokens.of(context).error,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
          ],
        ),
      );
    }

    if (widget.showPrice && post.price > 0) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Theme.of(context).primaryColor.withValues(alpha: 0.2),
              Theme.of(context).primaryColor.withValues(alpha: 0.1),
            ],
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          '¥${post.price.toStringAsFixed(2)}',
          style: TextStyle(
            color: Theme.of(context).primaryColor,
            fontWeight: FontWeight.bold,
            fontSize: 14,
          ),
        ),
      );
    }

    return const SizedBox.shrink();
  }

  Widget _buildTypeTag(String type) {
    String label;
    Color color;
    IconData icon;

    switch (type) {
      case 'sell':
        label = '出售';
        color = AppThemeTokens.of(context).success;
        icon = Icons.sell;
        break;
      case 'buy':
        label = '求购';
        color = AppThemeTokens.of(context).warning;
        icon = Icons.shopping_cart;
        break;
      case 'proxy':
        label = '办事';
        color = Colors.blue;
        icon = Icons.task_alt;
        break;
      case 'lost':
        label = '失物';
        color = Colors.deepPurple;
        icon = Icons.search_off_outlined;
        break;
      case 'found':
        label = '招领';
        color = Colors.teal;
        icon = Icons.inventory_2_outlined;
        break;
      case 'exposure':
        label = '曝光';
        color = AppThemeTokens.of(context).error;
        icon = Icons.warning;
        break;
      default:
        label = type;
        color = Colors.grey;
        icon = Icons.tag;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFeaturedBadge(
    bool isDesktop, {
    String label = '精华',
  }) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isDesktop ? 7 : 6,
        vertical: isDesktop ? 3 : 2,
      ),
      decoration: BoxDecoration(
        color: AppThemeTokens.of(context).feedFeaturedSurface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: AppThemeTokens.of(context).feedFeaturedText.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.workspace_premium_rounded,
            size: isDesktop ? 13 : 11,
            color: AppThemeTokens.of(context).feedFeaturedText,
          ),
          const SizedBox(width: 3),
          Text(
            label,
            style: TextStyle(
              fontSize: isDesktop ? 11 : 10,
              fontWeight: FontWeight.w700,
              color: AppThemeTokens.of(context).feedFeaturedText,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModeratedBadge(bool isDesktop) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isDesktop ? 7 : 6,
        vertical: isDesktop ? 3 : 2,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFFFFC857).withValues(alpha: 0.16), // theme: fixed — 置顶、审核、点赞或等级的状态识别色
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: const Color(0xFFFFC857).withValues(alpha: 0.4), // theme: fixed — 置顶、审核、点赞或等级的状态识别色
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.visibility_off_outlined,
            size: isDesktop ? 13 : 11,
            color: const Color(0xFFD48806), // theme: fixed — 置顶、审核、点赞或等级的状态识别色
          ),
          const SizedBox(width: 3),
          Text(
            '限制展示',
            style: TextStyle(
              fontSize: isDesktop ? 11 : 10,
              fontWeight: FontWeight.w700,
              color: const Color(0xFFD48806), // theme: fixed — 置顶、审核、点赞或等级的状态识别色
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPinnedBadge(bool isDesktop) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isDesktop ? 7 : 6,
        vertical: isDesktop ? 3 : 2,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFFFF4D4F).withValues(alpha: 0.12), // theme: fixed — 置顶、审核、点赞或等级的状态识别色
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: const Color(0xFFFF4D4F).withValues(alpha: 0.32), // theme: fixed — 置顶、审核、点赞或等级的状态识别色
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.push_pin_rounded,
            size: isDesktop ? 13 : 11,
            color: const Color(0xFFD92D20), // theme: fixed — 置顶、审核、点赞或等级的状态识别色
          ),
          const SizedBox(width: 3),
          Text(
            '置顶',
            style: TextStyle(
              fontSize: isDesktop ? 11 : 10,
              fontWeight: FontWeight.w700,
              color: const Color(0xFFD92D20), // theme: fixed — 置顶、审核、点赞或等级的状态识别色
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildImageGrid(BuildContext context, Post post) {
    return PostMediaView(
      images: post.images,
      access: resolvePostMediaAccess(context, post),
    );
  }

  void _openAuthor(BuildContext context) {
    final author = _readDisplayPost(context).author;
    if (author == null) return;
    final handler = widget.onAuthorTap;
    if (handler != null) {
      handler(author.id);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => UserHomeScreen(userId: author.id)),
    );
  }

  Widget _buildBottomMeta(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final post = _displayPost(context);
    return Row(
      children: [
        Icon(
          Icons.visibility_outlined,
          size: 14,
          color: isDark ? Colors.white30 : Colors.grey[400],
        ),
        const SizedBox(width: 4),
        Text(
          '${post.viewCount}',
          style: TextStyle(
            fontSize: 11,
            color: isDark ? Colors.white30 : Colors.grey[400],
          ),
        ),
        const Spacer(),
        // 点赞：原地点赞，不进入详情
        LikeButton(
          key: const ValueKey('post-card-like'),
          liked: post.isLiked,
          count: post.likeCount,
          onTap: _toggleLike,
          size: 16,
          idleColor:
              isDark ? AppColors.iconMutedDark : AppColors.iconMutedLight,
          textStyle: const TextStyle(fontSize: 12),
          gap: 4,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          minHeight: 28,
        ),
        const SizedBox(width: 10),
        // 评论：进入详情并聚焦评论输入框
        InkWell(
          key: const ValueKey('post-card-comment'),
          borderRadius: BorderRadius.circular(8),
          onTap: _handleCommentTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.chat_bubble_outline,
                  size: 16,
                  color: isDark
                      ? AppColors.iconMutedDark
                      : AppColors.iconMutedLight,
                ),
                const SizedBox(width: 4),
                Text(
                  '${post.replyCount}',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppThemeTokens.of(context).textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSectionLevelBadge(WaterSectionAuthorMeta meta) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 4,
        vertical: 0.5,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFF6B8EFF).withValues(alpha: 0.15), // theme: fixed — 置顶、审核、点赞或等级的状态识别色
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        meta.title,
        style: const TextStyle(
          fontSize: 8,
          height: 1.15,
          fontWeight: FontWeight.w700,
          color: Color(0xFF6B8EFF), // theme: fixed — 置顶、审核、点赞或等级的状态识别色
        ),
      ),
    );
  }

}

class _WaterPostLabels {
  final String sectionLabel;
  final String tagLabel;

  const _WaterPostLabels({
    this.sectionLabel = '',
    this.tagLabel = '',
  });
}
