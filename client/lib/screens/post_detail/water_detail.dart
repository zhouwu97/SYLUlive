part of '../post_detail_screen.dart';

const _ignoredLegacyWaterTagNames = {'其他', '其它', '默认', '未分类', '综合'};

extension _WaterDetail on _PostDetailScreenState {
  Widget _buildWaterDetail(bool isDark) {
    final p = _post!;
    return CustomScrollView(
      key: const ValueKey('post-detail-scroll-view'),
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(
          // 白色内容卡片：作者 + 标题 + 正文 + 图片 + 信息 + 操作栏
          child: _buildPostContentDismissWrapper(
            child: AppCardSurface(
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.surfaceSecondaryDark
                    : AppColors.surfaceSecondaryLight,
                borderRadius: BorderRadius.circular(AppRadius.lg),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildModerationBanner(isDark),
                  const SizedBox(height: 12),
                  _buildWaterAuthorHeader(p, isDark),
                  if (p.title.isNotEmpty || p.content.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _buildWaterPostBody(p, isDark),
                  ],
                  if (p.images.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _buildAdaptiveWaterImages(p),
                  ],
                  const SizedBox(height: 6),
                  _buildWaterActionBar(isDark),
                ],
              ),
            ),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 8)),
        // 评论区底板与评论输入栏、表情面板、楼中楼抽屉统一固定实色，不随卡片透明度透底。
        SliverFillRemaining(
          hasScrollBody: false,
          fillOverscroll: true,
          child: AppCardSurface(
            key: _commentsSectionKey,
            followCardOpacity: false,
            decoration: BoxDecoration(
              color: isDark
                  ? AppColors.surfaceSecondaryDark
                  : AppColors.surfaceSecondaryLight,
              borderRadius: BorderRadius.circular(AppRadius.lg),
            ),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: _buildWaterCommentsSection(isDark),
            ),
          ),
        ),
      ],
    );
  }

  // ---- 水帖作者头部（紧凑，无灰色背景） ----

  Widget _buildWaterAuthorHeader(Post p, bool isDark) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (p.author != null) _openAuthorHome(p.author!.id);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            GestureDetector(
              onTap: () {
                if (p.author?.avatar.isNotEmpty == true) {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ImageViewerScreen(
                        imageUrls: [ApiConstants.fullUrl(p.author!.avatar)],
                      ),
                    ),
                  );
                }
              },
              child: CachedAvatar(
                radius: 24,
                imageUrl: p.author?.avatar.isNotEmpty == true
                    ? ApiConstants.fullUrl(p.author!.avatar)
                    : null,
                fallbackText: p.author?.nickname,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          p.author?.nickname ?? '匿名',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (p.author != null && !p.author!.isAiBot) ...[
                        const SizedBox(width: 6),
                        _buildLevelBadge(p.author!, isDark),
                      ],
                      if (p.waterSectionAuthorMeta != null) ...[
                        const SizedBox(width: 6),
                        _buildSectionLevelBadge(p.waterSectionAuthorMeta!),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  AiBotIdentity(user: p.author),
                  Text(
                    '${_formatTime(p.createdAt)} · 诚信${p.author?.creditScore ?? 100}%',
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark ? Colors.white38 : const Color(0xFF9AA0A6),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${p.viewCount}阅读',
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 11.5,
                color: isDark ? Colors.white54 : const Color(0xFF60646C),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---- 水帖正文（无额外内边距） ----

  Widget _buildWaterPostBody(Post p, bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildWaterSectionTagInfo(p, isDark),
          if (p.title.isNotEmpty || p.content.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (p.title.isNotEmpty) ...[
                  PostContentLinkText(
                    text: p.title,
                    selectable: true,
                    style: TextStyle(
                      fontSize: 18.5,
                      fontWeight: FontWeight.w700,
                      height: 1.25,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                if (p.content.isNotEmpty)
                  PostContentLinkText(
                    text: p.content,
                    selectable: true,
                    style: TextStyle(
                      fontSize: 14.5,
                      height: 1.55,
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.82)
                          : const Color(0xFF333333),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildWaterSectionTagInfo(Post p, bool isDark) {
    if (p.boardId != 1 || p.postType.isEmpty) {
      return const SizedBox.shrink();
    }
    final provider = context.watch<WaterSectionProvider>();
    final section = provider.getBySlug(p.postType);
    final sectionLabel = section?.title ?? waterCategoryLabelOf(p.postType);
    final tag = _findWaterTag(section, p.waterTagId);
    if (sectionLabel.isEmpty && tag == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          if (sectionLabel.isNotEmpty)
            _buildWaterMetaPill(
              isDark,
              Icons.forum_outlined,
              '版块：$sectionLabel',
            ),
          if (tag != null)
            _buildWaterMetaPill(
              isDark,
              Icons.sell_outlined,
              '标签：${tag.name}',
            ),
        ],
      ),
    );
  }

  WaterSectionTag? _findWaterTag(WaterSection? section, int? tagId) {
    if (section == null || tagId == null || tagId <= 0) return null;
    for (final tag in section.tags) {
      if (tag.id == tagId &&
          !_ignoredLegacyWaterTagNames.contains(tag.name.trim())) {
        return tag;
      }
    }
    return null;
  }

  Widget _buildWaterMetaPill(bool isDark, IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.08)
            : const Color(0xFFF3F4F6),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 12,
            color: isDark ? Colors.white54 : const Color(0xFF60646C),
          ),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white60 : const Color(0xFF60646C),
            ),
          ),
        ],
      ),
    );
  }

  // ---- 自适应图片布局 ----

  Widget _buildAdaptiveWaterImages(Post p) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: PostMediaView(
        images: p.images,
        variant: PostMediaVariant.detail,
        access: resolvePostMediaAccess(context, p),
      ),
    );
  }

  // ---- 水帖操作栏 ----

  Widget _buildWaterActionBar(bool isDark) {
    return SizedBox(
      key: const ValueKey('post-detail-action-bar'),
      height: 42,
      child: Column(
        children: [
          const AppCardDivider.inset(),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  // 点赞
                  GestureDetector(
                    onTap: _toggleLike,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _post?.isLiked == true
                              ? Icons.thumb_up
                              : Icons.thumb_up_outlined,
                          size: 16,
                          color: _post?.isLiked == true
                              ? Theme.of(context).primaryColor
                              : (isDark ? Colors.white38 : Colors.grey[500]),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${_post?.likeCount ?? 0}',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: _post?.isLiked == true
                                ? Theme.of(context).primaryColor
                                : (isDark ? Colors.white38 : Colors.grey[500]),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 28),
                  // 评论
                  GestureDetector(
                    onTap: () => _openReplyComposer(),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.chat_bubble_outline,
                          size: 16,
                          color: isDark ? Colors.white38 : Colors.grey[500],
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '评论 ${_post?.replyCount ?? 0}',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: isDark ? Colors.white38 : Colors.grey[500],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  // 浏览量
                  Icon(
                    Icons.visibility_outlined,
                    size: 14,
                    color: isDark ? Colors.white24 : Colors.grey[400],
                  ),
                  const SizedBox(width: 3),
                  Text(
                    '浏览 ${_post?.viewCount ?? 0}',
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark ? Colors.white24 : Colors.grey[400],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---- 水帖评论区 ----

  Widget _buildWaterCommentsSection(bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 评论标题
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Row(
            children: [
              Text(
                '评论 ${_post?.replyCount ?? _timeline.replies.length}',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
              const Spacer(),
              _buildReplySortSelector(isDark),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // 评论列表
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _buildFullReplies(isDark),
        ),
      ],
    );
  }
}
