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
    final colors = AppThemeTokens.of(context);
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
                      followCardOpacity: false,
                      applyCardStyle: true,
                      decoration: BoxDecoration(
                        color: colors.card,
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
                                        color: colors.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                  ],
                                  if (p.price > 0) ...[
                                    _buildMarketPrice(p.price, isDark),
                                    const SizedBox(height: 16),
                                  ],
                                  if (p.marketTags.isNotEmpty) ...[
                                    _buildMarketTagWrap(p.marketTags),
                                    const SizedBox(height: 16),
                                  ],
                                  PostContentLinkText(
                                    text: p.content,
                                    selectable: true,
                                    style: TextStyle(
                                      fontSize: 16,
                                      height: 1.6,
                                      color: colors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 24),
                                  _buildMarketSellerRow(p),
                                  if (_canUseOwnerMarketActions()) ...[
                                    const SizedBox(height: 24),
                                    _buildOwnerMarketActions(isDark),
                                  ],
                                  const SizedBox(height: 32),
                                  _buildActionBar(),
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
                    followCardOpacity: false,
                    applyCardStyle: true,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: colors.card,
                      borderRadius: BorderRadius.circular(AppRadius.lg),
                    ),
                    padding: EdgeInsets.fromLTRB(
                        16, p.images.isEmpty ? 24 : 36, 16, 0),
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
                                    color: colors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 12),
                              ],
                              if (p.price > 0) ...[
                                _buildMarketPrice(p.price, isDark),
                                const SizedBox(height: 16),
                              ],
                              if (p.marketTags.isNotEmpty) ...[
                                _buildMarketTagWrap(p.marketTags),
                                const SizedBox(height: 16),
                              ],
                              PostContentLinkText(
                                text: p.content,
                                selectable: true,
                                style: TextStyle(
                                  fontSize: 16,
                                  height: 1.6,
                                  color: colors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 24),
                              _buildMarketSellerRow(p),
                              if (_canUseOwnerMarketActions()) ...[
                                const SizedBox(height: 24),
                                _buildOwnerMarketActions(isDark),
                              ],
                              const SizedBox(height: 32),
                              _buildActionBar(),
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

  Widget _buildMarketPrice(double price, bool isDark) {
    final color = MarketPostCard.priceColor(isDark);
    return Text.rich(
      TextSpan(
        children: [
          const TextSpan(
            text: '¥ ',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          TextSpan(
              text: price
                  .toStringAsFixed(price.truncateToDouble() == price ? 0 : 2)),
        ],
      ),
      style: TextStyle(
          fontSize: 32, fontWeight: FontWeight.w900, color: color, height: 1),
    );
  }

  Widget _buildMarketTagWrap(List<String> tags) {
    final colors = AppThemeTokens.of(context);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: tags
          .map(
            (tag) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: colors.tagBackground,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                tag,
                style: TextStyle(
                  fontSize: 13,
                  color: colors.tagText,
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

  Widget _buildMarketSellerRow(Post post) {
    final colors = AppThemeTokens.of(context);
    final contact = post.contact.trim();
    final contactLabel = marketContactTypeLabel(post.contactType);
    final sellerName = post.author?.nickname.trim().isNotEmpty == true
        ? post.author!.nickname.trim()
        : '卖家';

    return Container(
      key: const ValueKey('market-seller-row'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Color.lerp(colors.card, colors.primaryContainer, .52),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.cardBorder.withValues(alpha: .55)),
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
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '诚信 ${post.author?.creditScore ?? 100}% · ${_formatTime(post.createdAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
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
