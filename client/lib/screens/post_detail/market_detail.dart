part of '../post_detail_screen.dart';

extension _MarketDetail on _PostDetailScreenState {
  Widget _buildMarketDetail(bool isDark) {
    return ResponsiveContent(
      maxWidth:
          _post!.images.isEmpty ? ResponsiveUtil.readingContentWidth : 1200,
      child: LayoutBuilder(
        builder: (context, constraints) => _buildMarketDetailLayout(
          isDark,
          useSplitLayout:
              constraints.maxWidth >= ResponsiveUtil.tabletMaxWidth &&
                  _post!.images.isNotEmpty,
        ),
      ),
    );
  }

  Widget _buildMarketDetailLayout(bool isDark, {required bool useSplitLayout}) {
    final p = _post!;
    if (useSplitLayout) {
      return Row(
        key: const ValueKey('market-detail-split'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 左侧文本与评论区
          Expanded(
            flex: 5,
            child: Column(
              children: [
                Expanded(
                  child: _buildInputDismissRegion(
                    child: AppCardSurface(
                      decoration: BoxDecoration(
                        color: isDark
                            ? AppColors.surfaceSecondaryDark
                            : AppColors.surfaceSecondaryLight,
                        borderRadius: BorderRadius.circular(AppRadius.lg),
                      ),
                      child: SingleChildScrollView(
                        controller: _marketScrollController,
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildPostContentDismissWrapper(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildModerationBanner(isDark),
                                  _buildMarketExpiryBanner(p, isDark),
                                  if (p.title.isNotEmpty) ...[
                                    PostContentLinkText(
                                      text: p.title,
                                      selectable: true,
                                      style: TextStyle(
                                        fontSize: 24,
                                        fontWeight: FontWeight.bold,
                                        color: isDark
                                            ? Colors.white
                                            : Colors.black87,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                  ],
                                  if (p.price > 0) ...[
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        const Text(
                                          '¥ ',
                                          style: TextStyle(
                                            fontSize: 20,
                                            fontWeight: FontWeight.bold,
                                            color: Color(0xFFFF6B6B),
                                          ),
                                        ),
                                        Text(
                                          p.price.toStringAsFixed(
                                            p.price.truncateToDouble() ==
                                                    p.price
                                                ? 0
                                                : 2,
                                          ),
                                          style: const TextStyle(
                                            fontSize: 32,
                                            fontWeight: FontWeight.w900,
                                            color: Color(0xFFFF6B6B),
                                            height: 1.0,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 16),
                                  ],
                                  if (p.marketTags.isNotEmpty) ...[
                                    _buildMarketTagWrap(p.marketTags, isDark),
                                    const SizedBox(height: 16),
                                  ],
                                  PostContentLinkText(
                                    text: p.content,
                                    selectable: true,
                                    style: TextStyle(
                                      fontSize: 16,
                                      height: 1.6,
                                      color: isDark
                                          ? Colors.white70
                                          : Colors.black87,
                                    ),
                                  ),
                                  const SizedBox(height: 24),
                                  _buildMarketSellerRow(p, isDark),
                                  if (_canUseOwnerMarketActions()) ...[
                                    const SizedBox(height: 24),
                                    _buildOwnerMarketActions(isDark),
                                  ],
                                  const SizedBox(height: 32),
                                  _buildActionBar(isDark),
                                ],
                              ),
                            ),
                            const SizedBox(height: 24),
                            KeyedSubtree(
                              key: _commentsSectionKey,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildCommentsHeader(isDark),
                                  const SizedBox(height: 10),
                                  _buildCompactReplies(isDark),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                _buildReplyBar(isDark),
              ],
            ),
          ),
          // 右侧图片区域
          Container(
            width: 1,
            color:
                isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.05),
          ),
          Expanded(
            flex: 4,
            child: _buildPostContentDismissWrapper(
              child: p.images.isNotEmpty
                  ? _buildMarketHeroImage(p)
                  : Container(
                      color: isDark
                          ? const Color(0xFF131720)
                          : kCleanWarmBackgroundLight,
                      child: Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.image_not_supported_outlined,
                              size: 64,
                              color: isDark ? Colors.white24 : Colors.grey[300],
                            ),
                            const SizedBox(height: 16),
                            Text(
                              '没有图片展示',
                              style: TextStyle(
                                color:
                                    isDark ? Colors.white38 : Colors.grey[500],
                                fontSize: 16,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
          ),
        ],
      );
    }

    return Column(
      key: const ValueKey('market-detail-single'),
      children: [
        Expanded(
          child: _buildInputDismissRegion(
            child: CustomScrollView(
              controller: _marketScrollController,
              slivers: [
                SliverToBoxAdapter(
                  child: p.images.isNotEmpty
                      ? _buildPostContentDismissWrapper(
                          child: _MarketImageOverlap(
                            overlap: 24,
                            child: _buildMarketHeroImage(p),
                          ),
                        )
                      : SizedBox(
                          height: MediaQuery.of(context).padding.top +
                              kToolbarHeight,
                        ),
                ),
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: AppCardSurface(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.surfaceSecondaryDark
                          : AppColors.surfaceSecondaryLight,
                      borderRadius: BorderRadius.circular(AppRadius.lg),
                    ),
                    padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildPostContentDismissWrapper(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildModerationBanner(isDark),
                              _buildMarketExpiryBanner(p, isDark),
                              if (p.title.isNotEmpty) ...[
                                PostContentLinkText(
                                  text: p.title,
                                  selectable: true,
                                  style: TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.bold,
                                    color:
                                        isDark ? Colors.white : Colors.black87,
                                  ),
                                ),
                                const SizedBox(height: 12),
                              ],
                              if (p.price > 0) ...[
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    const Text(
                                      '¥ ',
                                      style: TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFFFF6B6B),
                                      ),
                                    ),
                                    Text(
                                      p.price.toStringAsFixed(
                                        p.price.truncateToDouble() == p.price
                                            ? 0
                                            : 2,
                                      ),
                                      style: const TextStyle(
                                        fontSize: 32,
                                        fontWeight: FontWeight.w900,
                                        color: Color(0xFFFF6B6B),
                                        height: 1.0,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                              ],
                              if (p.marketTags.isNotEmpty) ...[
                                _buildMarketTagWrap(p.marketTags, isDark),
                                const SizedBox(height: 16),
                              ],
                              PostContentLinkText(
                                text: p.content,
                                selectable: true,
                                style: TextStyle(
                                  fontSize: 16,
                                  height: 1.6,
                                  color:
                                      isDark ? Colors.white70 : Colors.black87,
                                ),
                              ),
                              const SizedBox(height: 24),
                              _buildMarketSellerRow(p, isDark),
                              if (_canUseOwnerMarketActions()) ...[
                                const SizedBox(height: 24),
                                _buildOwnerMarketActions(isDark),
                              ],
                              const SizedBox(height: 32),
                              _buildActionBar(isDark),
                            ],
                          ),
                        ),
                        const SizedBox(height: 24),
                        KeyedSubtree(
                          key: _commentsSectionKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildCommentsHeader(isDark),
                              const SizedBox(height: 10),
                              _buildCompactReplies(isDark),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        _buildReplyBar(isDark),
      ],
    );
  }

  Widget _buildMarketTagWrap(List<String> tags, bool isDark) {
    final primary = Theme.of(context).colorScheme.primary;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: tags
          .map(
            (tag) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: isDark
                    ? primary.withValues(alpha: 0.14)
                    : primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: primary.withValues(alpha: isDark ? 0.24 : 0.16),
                ),
              ),
              child: Text(
                tag,
                style: TextStyle(
                  fontSize: 13,
                  color: primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          )
          .toList(growable: false),
    );
  }

  Widget _buildMarketHeroImage(Post p) {
    return PostMediaView(
      images: p.images,
      variant: PostMediaVariant.detail,
      access: resolvePostMediaAccess(context, p),
    );
  }

  Widget _buildMarketSellerRow(Post post, bool isDark) {
    final contact = post.contact.trim();
    final contactLabel = marketContactTypeLabel(post.contactType);
    final sellerName = post.author?.nickname.trim().isNotEmpty == true
        ? post.author!.nickname.trim()
        : '卖家';

    return Container(
      key: const ValueKey('market-seller-row'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF222731) : const Color(0xFFF8F9FA),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.06)
              : Colors.black.withValues(alpha: 0.05),
        ),
      ),
      child: Row(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: post.author == null
                ? null
                : () => _openAuthorHome(post.author!.id),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CachedAvatar(
                  radius: 20,
                  imageUrl: post.author?.avatar.isNotEmpty == true
                      ? ApiConstants.fullUrl(post.author!.avatar)
                      : null,
                  fallbackText: sellerName,
                ),
                const SizedBox(width: 10),
              ],
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  sellerName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '诚信 ${post.author?.creditScore ?? 100}% · ${_formatTime(post.createdAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark ? Colors.white54 : Colors.grey[600],
                  ),
                ),
              ],
            ),
          ),
          if (contact.isNotEmpty) ...[
            const SizedBox(width: 8),
            TextButton.icon(
              key: const ValueKey('market-contact-copy'),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: contact));
                if (!mounted) return;
                AppFeedback.showSnackBar(
                  context,
                  marketContactCopiedMessage(post.contactType),
                );
              },
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: Icon(marketContactTypeIcon(post.contactType), size: 16),
              label: Text(
                '$contactLabel · 复制',
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
