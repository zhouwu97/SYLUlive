part of '../shuitie_screen.dart';

extension _FeedList on _ShuitieScreenState {
  Widget _buildFeedContent(bool isDark, {required bool immersive}) {
    _scheduleRestoredScroll();
    final config = _feed.currentConfig;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: _handleFeedSwipeStart,
      onHorizontalDragUpdate: _handleFeedSwipeUpdate,
      onHorizontalDragEnd: _handleFeedSwipe,
      onHorizontalDragCancel: () {
        _feedSwipeDx = 0;
        unawaited(_settleFeedMode(
          targetIndex: _feedTargetIndex,
          commit: false,
        ));
      },
      child: RefreshIndicator(
        edgeOffset: immersive
            ? MediaQuery.paddingOf(context).top + _homeControlsHeight
            : 0,
        onRefresh: () async {
          await _feed.refresh();
          await _feed.loadAnnouncements();
        },
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _homeFeedMaxWidth),
            child: _buildFeedModeList(
              isDark,
              config.key,
              config,
              config.remoteSort ?? 'all',
              immersive: immersive,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFeedModeList(
    bool isDark,
    String mode,
    FeedModeConfig config,
    String sort, {
    required bool immersive,
  }) {
    final feedList = Selector<
        PostProvider,
        ({
          List<Post> posts,
          bool isLoading,
          bool hasMore,
          String? error,
          int revision
        })>(
      selector: (context, postProvider) {
        return (
          posts: postProvider.postsFor(1, sort: sort),
          isLoading: postProvider.isLoadingFor(1, sort: sort),
          hasMore: postProvider.hasMoreFor(1, sort: sort),
          error: postProvider.errorFor(1, sort: sort),
          revision: postProvider.revisionFor(1, sort: sort),
        );
      },
      builder: (context, data, child) {
        final posts = data.posts;
        final isFeedLoading = data.isLoading;
        final feedHasMore = data.hasMore;
        final feedError = data.error;
        final visiblePosts = _feed.resolveVisiblePosts(posts, mode);

        final explicitPinnedPosts =
            context.read<PostProvider>().pinnedPostsFor(1, sort: sort);
        final legacyPinnedPosts =
            visiblePosts.where((post) => post.isActivePinned).toList();
        final pinnedPosts = explicitPinnedPosts.isNotEmpty
            ? explicitPinnedPosts
            : legacyPinnedPosts;
        final pinnedIds = pinnedPosts.map((post) => post.id).toSet();
        final normalPosts = visiblePosts
            .where((post) => !pinnedIds.contains(post.id))
            .where((post) => !post.isActivePinned)
            .toList();

        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _feed.feedMode != mode) return;
          _prefetchFeedImages(
            mode: mode,
            revision: data.revision,
            posts: normalPosts,
            limit: 2,
          );
        });

        return Stack(
          alignment: Alignment.topCenter,
          children: [
            NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                final nearNextViewport = notification.metrics.extentAfter <=
                    notification.metrics.viewportDimension * 1.5;
                if (nearNextViewport && !_feedPrefetchNearViewport) {
                  _feedPrefetchNearViewport = true;
                  _prefetchFeedImages(
                    mode: mode,
                    revision: data.revision,
                    posts: normalPosts,
                    limit: 4,
                  );
                } else if (!nearNextViewport) {
                  _feedPrefetchNearViewport = false;
                }
                if (config.supportsRemoteLoading &&
                    notification.metrics.pixels >=
                        notification.metrics.maxScrollExtent - 500 &&
                    feedHasMore &&
                    !isFeedLoading) {
                  _feed.loadNext(mode, sort);
                }
                return false;
              },
              child: CustomScrollView(
                key: PageStorageKey<String>('home-feed-scroll-$mode'),
                controller: _feedScrollControllers[mode],
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                slivers: [
                  ..._buildHomeHeaderSlivers(
                    isDark,
                    config,
                    immersive: immersive,
                  ),
                  // 未读回复属于当前账号的跨排序提醒，不应因用户停留在“综合”而消失。
                  if (_feed.unreadReplyNotifications.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.md,
                          AppSpacing.xs,
                          AppSpacing.md,
                          0,
                        ),
                        child: ReplyNotificationReminder(
                          items: _feed.unreadReplyNotifications,
                          totalCount: _feed.unreadReplyCount,
                          onPressed: _handleUnreadReplyReminderPressed,
                        ),
                      ),
                    ),
                  if (mode == 'following' && !_followingExpanded) ...[
                    if (!context.read<AuthProvider>().isLoggedIn)
                      SliverToBoxAdapter(
                        child: _buildFollowingPlaceholder(isDark),
                      )
                    else
                      SliverToBoxAdapter(
                        child: _buildFollowingDashboard(
                            isDark, normalPosts, isFeedLoading),
                      ),
                    SliverToBoxAdapter(
                      child: _buildCommunitySectionsGrid(isDark),
                    ),
                  ] else ...[
                    if (mode == 'following' && _followingExpanded)
                      SliverToBoxAdapter(
                        child: _buildExpandedFollowingHeader(isDark),
                      ),
                    if (mode == 'following' &&
                        !context.read<AuthProvider>().isLoggedIn)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _buildFollowingPlaceholder(isDark),
                      )
                    else if (isFeedLoading && posts.isEmpty)
                      SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) => Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: _buildFeedSkeleton(isDark),
                          ),
                          childCount: 3,
                        ),
                      )
                    else if (feedError != null && posts.isEmpty)
                      SliverFillRemaining(
                        child: _buildEmptyState(
                          isDark,
                          title: '帖子加载失败',
                          subtitle: '检查网络后再试',
                          onRetry: _feed.refresh,
                        ),
                      )
                    else if (pinnedPosts.isEmpty && normalPosts.isEmpty)
                      SliverFillRemaining(
                        child: mode == 'following'
                            ? _buildFollowingEmptyState(isDark)
                            : _buildEmptyState(
                                isDark,
                                title: _feed.searchQuery.isNotEmpty
                                    ? '没有找到匹配帖子'
                                    : '暂无帖子',
                                subtitle: _feed.searchQuery.isNotEmpty
                                    ? '目前只按帖子标题搜索，换个标题关键词试试'
                                    : '发布第一条帖子吧',
                                onRetry: _feed.refresh,
                              ),
                      )
                    else ...[
                      if (pinnedPosts.isNotEmpty)
                        SliverToBoxAdapter(
                          child: PinnedPostSummaryBar(
                            posts: pinnedPosts,
                            isDark: isDark,
                            label: '置顶',
                            onOpenPost: (post) {
                              if (_useSplitLayout) {
                                _openPostInSplit(post);
                              } else {
                                Navigator.push(
                                  context,
                                  buildPostDetailRoute(post),
                                );
                              }
                            },
                          ),
                        ),
                      SliverList(
                        delegate: SliverChildBuilderDelegate((context, index) {
                          final post = normalPosts[index];
                          final isSelected = _selectedPost?.id == post.id &&
                              _selectedUserId == null &&
                              _useSplitLayout;
                          return Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Container(
                              decoration: isSelected
                                  ? BoxDecoration(
                                      borderRadius: BorderRadius.circular(20),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Theme.of(context)
                                              .primaryColor
                                              .withValues(alpha: 0.15),
                                          blurRadius: 20,
                                          spreadRadius: 2,
                                        ),
                                      ],
                                    )
                                  : null,
                              child: FeedExposureTracker(
                                post: post,
                                feedKind: sort,
                                position: index,
                                algorithmVersion:
                                    PostCacheService.expectedAlgorithmVersion(
                                  boardId: 1,
                                  sort: sort,
                                ),
                                sessionService: _feedSessionService,
                                eventService: _feedEventService,
                                child: ThemeOrnamented(
                                  slot: 'postCard',
                                  child: CommunityPostCard(
                                    post: post,
                                    postVariant: PostCardVariant.homeFeed,
                                    onAuthorTap: _openUserInSplit,
                                    onPostAction: (action) =>
                                        _handlePostAction(post, action),
                                    allowNotInterested: sort == 'all',
                                    onCommentTap: (commentPost) {
                                      if (_useSplitLayout) {
                                        _openPostInSplit(commentPost,
                                            scrollToReplies: true);
                                      } else {
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => PostDetailScreen(
                                              postId: commentPost.id,
                                              isMarket: false,
                                              initialPost: commentPost,
                                              scrollToReplies: true,
                                            ),
                                          ),
                                        );
                                      }
                                    },
                                    onTap: () {
                                      if (_exitSearchInputMode()) {
                                        return;
                                      }
                                      if (_useSplitLayout) {
                                        _openPostInSplit(post,
                                            feedKind: sort, position: index);
                                      } else {
                                        _openFeedDetail(post,
                                            sort: sort, position: index);
                                      }
                                    },
                                  ),
                                ),
                              ),
                            ),
                          );
                        }, childCount: normalPosts.length),
                      ),
                    ],
                  ],
                  if (isFeedLoading && posts.isNotEmpty)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 18),
                        child: Center(
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    ),
                  SliverToBoxAdapter(
                    child: SizedBox(height: _feedBottomInset(context)),
                  ),
                ],
              ),
            ),
            Positioned(
              // 落在吸顶的状态栏条 + 顶栏 + 搜索框下方。
              top: MediaQuery.paddingOf(context).top + _homeControlsHeight + 2,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 160),
                reverseDuration: const Duration(milliseconds: 160),
                switchInCurve: Curves.easeOut,
                switchOutCurve: Curves.easeIn,
                transitionBuilder: (child, animation) {
                  return AppSurfaceFadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, -0.15),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  );
                },
                child: _feed.freshnessBannerVisible
                    ? _buildFreshnessBanner()
                    : const SizedBox.shrink(),
              ),
            ),
          ],
        );
      },
    );

    // Feed 是高频筛选路径：内容立即替换，不对帖子逐条重播 reveal。
    return feedList;
  }

  /// 让最后一条帖子完整停在底栏与 FAB 之上，避免悬浮操作遮挡正文。
  double _feedBottomInset(BuildContext context) {
    final themeProvider = context.read<ThemeProvider>();
    final hasBottomNav = !ResponsiveUtil.useSideNavigation(context);
    final bottomSafe = MediaQuery.paddingOf(context).bottom;
    if (!hasBottomNav) {
      return widget.onPublish != null
          ? bottomSafe + 52 + AppSpacing.xxl
          : AppSpacing.xxl;
    }

    // 标准底栏约 64，悬浮 Dock 为 64 高加 8 的底部留白。
    final bottomNavHeight = themeProvider.floatingNavBar ? 72.0 : 64.0;
    return bottomNavHeight + bottomSafe + 52 + AppSpacing.xl;
  }

  Widget _buildEmptyState(
    bool isDark, {
    required String title,
    required String subtitle,
    VoidCallback? onRetry,
  }) {
    final surface = AppThemeTokens.of(context).card;
    final border = AppThemeTokens.of(context).divider;
    return Center(
      child: AppCardSurface(
        padding: const EdgeInsets.all(AppSpacing.xxl),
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
              Icons.chat_bubble_outline,
              size: 64,
              color: AppThemeTokens.of(context).textTertiary,
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: TextStyle(
                fontSize: 18,
                color: AppThemeTokens.of(context).textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: AppThemeTokens.of(context).textSecondary,
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('刷新试试'),
                style: OutlinedButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFeedSkeleton(bool isDark) {
    final fill = AppThemeTokens.of(context).surfaceMuted;
    final border = AppThemeTokens.of(context).divider;
    Widget bar(double width, {double height = 12}) {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(AppShape.of(context).sm),
        ),
      );
    }

    return AppCardSurface(
      key: const ValueKey('feed-skeleton-card'),
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppThemeTokens.of(context).card,
        borderRadius: BorderRadius.circular(AppShape.of(context).lg),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
              ),
              const SizedBox(width: AppSpacing.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  bar(92),
                  const SizedBox(height: 6),
                  bar(64, height: 10)
                ],
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          bar(220, height: 18),
          const SizedBox(height: AppSpacing.sm),
          bar(double.infinity),
          const SizedBox(height: 6),
          bar(180),
          const SizedBox(height: AppSpacing.sm),
          Container(
            width: double.infinity,
            height: 92,
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(AppShape.of(context).md),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              bar(38, height: 10),
              bar(38, height: 10),
              bar(38, height: 10),
              bar(38, height: 10)
            ],
          ),
        ],
      ),
    );
  }
}
