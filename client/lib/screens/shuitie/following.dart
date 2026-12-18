part of '../shuitie_screen.dart';

extension _Following on _ShuitieScreenState {
  Widget _buildFollowingDashboard(
      bool isDark, List<Post> posts, bool isFeedLoading) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('关注动态',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: AppThemeTokens.of(context).textPrimary)),
              GestureDetector(
                onTap: () {
                  _redraw(() => _followingExpanded = true);
                },
                child: Row(
                  children: [
                    Text('全部',
                        style: TextStyle(
                            fontSize: 14,
                            color: AppThemeTokens.of(context).textSecondary)),
                    Icon(Icons.chevron_right,
                        size: 16,
                        color: AppThemeTokens.of(context).textSecondary),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          if (posts.isEmpty && !isFeedLoading)
            AppCardSurface(
              height: 100,
              width: double.infinity,
              decoration: BoxDecoration(
                color: AppThemeTokens.of(context).card,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.1)
                        : Colors.grey.withValues(alpha: 0.2)),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('还没有关注动态',
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: AppThemeTokens.of(context).textPrimary)),
                  const SizedBox(height: 4),
                  Text('关注的人和版块有新动态时，会显示在这里',
                      style: TextStyle(
                          fontSize: 13,
                          color: AppThemeTokens.of(context).textSecondary)),
                ],
              ),
            )
          else if (posts.isNotEmpty)
            ...posts.take(2).toList().asMap().entries.map((entry) {
              final post = entry.value;
              final position = entry.key;
              return Padding(
                padding: EdgeInsets.zero,
                child: CommunityPostCard(
                  post: post,
                  postVariant: PostCardVariant.homeFeed,
                  onAuthorTap: _openUserInSplit,
                  onPostAction: (action) => _handlePostAction(post, action),
                  allowNotInterested: false,
                  onTap: () {
                    if (_useSplitLayout) {
                      _openPostInSplit(post,
                          feedKind: 'following', position: position);
                    } else {
                      _openFeedDetail(post,
                          sort: 'following', position: position);
                    }
                  },
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildCommunitySectionsGrid(bool isDark) {
    final sections = context.watch<WaterSectionProvider>().sections;
    final displaySections = sections.isNotEmpty
        ? sections
        : kWaterPostCategories
            .map((c) => WaterSection.fromLegacyCategory(c))
            .toList();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('社区版块',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: AppThemeTokens.of(context).textPrimary)),
              GestureDetector(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const WaterSectionDirectoryScreen(),
                    ),
                  );
                },
                child: Row(
                  children: [
                    Text('全部',
                        style: TextStyle(
                            fontSize: 14,
                            color: AppThemeTokens.of(context).textSecondary)),
                    Icon(Icons.chevron_right,
                        size: 16,
                        color: AppThemeTokens.of(context).textSecondary),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisExtent: 74,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
            ),
            itemCount: displaySections.length,
            itemBuilder: (context, index) {
              final section = displaySections[index];
              return GestureDetector(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          WaterCategoryFeedRoute.fromSection(section),
                    ),
                  );
                },
                child: AppCardSurface(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: AppThemeTokens.of(context).card,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.08)
                            : Colors.grey.withValues(alpha: 0.15)),
                  ),
                  child: Row(
                    children: [
                      SectionAvatar(
                        section: section,
                        size: 36,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              section.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.bold,
                                color: AppThemeTokens.of(context).textPrimary,
                              ),
                            ),
                            if (section.subtitle.isNotEmpty)
                              Text(
                                section.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color:
                                      AppThemeTokens.of(context).textSecondary,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 30),
        ],
      ),
    );
  }

  Widget _buildExpandedFollowingHeader(bool isDark) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Row(
        children: [
          IconButton(
            icon: Icon(Icons.arrow_back,
                color: AppThemeTokens.of(context).textPrimary),
            onPressed: () => _redraw(() => _followingExpanded = false),
          ),
          const SizedBox(width: 4),
          Text('关注动态',
              style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: AppThemeTokens.of(context).textPrimary)),
        ],
      ),
    );
  }

  // ---- 关注模式未登录占位 ----
  Widget _buildFollowingPlaceholder(bool isDark) {
    final surface = AppThemeTokens.of(context).card;
    final border = AppThemeTokens.of(context).divider;
    return Center(
      child: AppCardSurface(
        padding: const EdgeInsets.all(24),
        margin: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(AppShape.of(context).lg),
          border: Border.all(color: border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.login_rounded,
              size: 64,
              color: AppThemeTokens.of(context).textTertiary,
            ),
            const SizedBox(height: 16),
            Text(
              '登录后查看关注动态',
              style: TextStyle(
                fontSize: 18,
                color: AppThemeTokens.of(context).textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '关注感兴趣的同学，他们发布的内容会显示在这里',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: AppThemeTokens.of(context).textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: () => Navigator.pushNamed(context, '/login'),
              icon: const Icon(Icons.login, size: 18),
              label: const Text('去登录'),
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---- 关注模式已登录但无帖子 ----
  Widget _buildFollowingEmptyState(bool isDark) {
    final surface = AppThemeTokens.of(context).card;
    final border = AppThemeTokens.of(context).divider;
    return Center(
      child: AppCardSurface(
        padding: const EdgeInsets.all(24),
        margin: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(AppShape.of(context).lg),
          border: Border.all(color: border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.people_outline_rounded,
              size: 64,
              color: AppThemeTokens.of(context).textTertiary,
            ),
            const SizedBox(height: 16),
            Text(
              '还没有关注动态',
              style: TextStyle(
                fontSize: 18,
                color: AppThemeTokens.of(context).textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '关注的人和版块有新动态时，会显示在这里',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: AppThemeTokens.of(context).textSecondary,
              ),
            ),
            const SizedBox(height: 24),
            OutlinedButton.icon(
              onPressed: () {
                _openHomeServicePanel();
              },
              icon: const Icon(Icons.explore_outlined, size: 18),
              label: const Text('探索版块'),
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
