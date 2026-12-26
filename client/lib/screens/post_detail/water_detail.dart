part of '../post_detail_screen.dart';

const _ignoredLegacyWaterTagNames = {'其他', '其它', '默认', '未分类', '综合'};

extension _WaterDetail on _PostDetailScreenState {
  Widget _buildWaterDetail(bool isDark) {
    final p = _post!;
    final author = p.author;
    return CustomScrollView(
      key: const ValueKey('post-detail-scroll-view'),
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(
          child: _buildPostContentDismissWrapper(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildModerationBanner(isDark),
                if (author != null)
                  PostDetailAuthor(
                    author: author,
                    title: p.waterSectionAuthorMeta?.title ?? '',
                    onTap: () => _openAuthorHome(author.id),
                  ),
                if (p.hasSupportedArticleBlocks)
                  ArticleBodyView.fromPost(
                    p,
                    access: resolvePostMediaAccess(context, p),
                  )
                else ...[
                  if (p.feedText.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: PostContentLinkText(
                        text: p.feedText,
                        selectable: true,
                        style: TextStyle(
                          fontSize: 17,
                          height: 1.5,
                          color: AppThemeTokens.of(context).textPrimary,
                        ),
                      ),
                    ),
                  if (p.images.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: PostMediaView(
                        images: p.images,
                        variant: PostMediaVariant.detail,
                        access: resolvePostMediaAccess(context, p),
                      ),
                    ),
                ],
                PostDetailFooter(
                  post: p,
                  tags: _buildWaterTags(p),
                  onComment: _openReplyComposer,
                  onLike: _toggleLike,
                ),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          key: _commentsSectionKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildCommentsHeader(),
              _buildReplies(),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ],
    );
  }

  /// 时间和浏览数之间的版块和标签。
  List<Widget> _buildWaterTags(Post p) {
    final style = PostDetailFooter.metaStyle(context);
    final section = p.boardId == 1 && p.postType.isNotEmpty
        ? context.watch<WaterSectionProvider?>()?.getBySlug(p.postType)
        : null;
    final sectionLabel = section?.title ?? waterCategoryLabelOf(p.postType);
    final tag = _findWaterTag(section, p.waterTagId);
    return [
      if (sectionLabel.isNotEmpty)
        InkWell(
          key: const ValueKey('post-detail-section'),
          onTap: _openWaterCategoryFromDetail,
          child: Text(sectionLabel,
              style: style.copyWith(
                  color: AppThemeTokens.of(context).onPrimaryContainer)),
        ),
      if (tag != null) Text(tag.name, style: style),
    ];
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
}
