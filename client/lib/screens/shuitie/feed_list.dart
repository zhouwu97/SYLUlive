part of '../shuitie_screen.dart';

extension _FeedList on _ShuitieScreenState {
  Widget _buildFeedContent(bool isDark, {required bool immersive}) {
    _scheduleRestoredScroll();
    // 沉浸页头的大图只跟随一个列表，换列表时直接切换。
    final slide = immersive ? null : _feedSlide;
    final shown = {
      _feed.currentModeIndex,
      if (slide != null) ...[slide.from, slide.to],
    };
    _openedFeedPages.addAll(shown);
    final pages = _openedFeedPages.toList()..sort();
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
      child: AppRefreshIndicator(
        edgeOffset: MediaQuery.paddingOf(context).top + _homeControlsHeight,
        onRefresh: () async {
          await _feed.refresh();
          await _feed.loadAnnouncements();
        },
        child: ClipRect(
          clipBehavior: slide == null ? Clip.none : Clip.hardEdge,
          child: Stack(
            key: _feedPagerKey,
            fit: StackFit.expand,
            children: [
              // 看过的列表只隐藏不销毁，切回来还是原来的位置和图片。
              for (final index in pages)
                Offstage(
                  key: ValueKey('feed-slot-${kFeedModes[index].key}'),
                  offstage: !shown.contains(index),
                  child: TickerMode(
                    enabled: shown.contains(index),
                    child: _FeedPage(
                      key: ValueKey('feed-page-${kFeedModes[index].key}'),
                      index: index,
                      slide: shown.contains(index) ? slide : null,
                      position: _feedVisualIndexListenable,
                      child: Center(
                        child: ConstrainedBox(
                          constraints:
                              const BoxConstraints(maxWidth: _homeFeedMaxWidth),
                          child: _buildFeedModeList(
                            isDark,
                            kFeedModes[index].key,
                            kFeedModes[index],
                            kFeedModes[index].remoteSort ?? 'all',
                            immersive: immersive,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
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
                    else if (posts.isEmpty &&
                        (isFeedLoading ||
                            // 只是被拖出来预览的列表还没开始加载。
                            (mode != _feed.feedMode &&
                                !context
                                    .read<PostProvider>()
                                    .hasLoadedFor(1, sort: sort))))
                      if (AppThemeStyle.of(context).stateFrames['loading'] !=
                              null &&
                          ThemeMotionScene.levelOf(context) !=
                              ThemePlayback.off)
                        SliverToBoxAdapter(
                          child: Semantics(
                            label: '正在加载帖子',
                            child: const Padding(
                              padding: EdgeInsets.symmetric(vertical: 28),
                              child: Center(
                                child: ThemeStateArt(
                                  loading: true,
                                  fallback: SizedBox.square(
                                    dimension: 24,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                      else
                        SliverList(
                          delegate: SliverChildBuilderDelegate(
                            (context, index) => _buildFeedSkeleton(),
                            childCount: 3,
                          ),
                        )
                    else if (feedError != null && posts.isEmpty)
                      SliverFillRemaining(
                        child: _buildEmptyState(
                          isDark,
                          title: '帖子加载失败',
                          error: true,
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
                                title: '暂无帖子',
                                subtitle: '发布第一条帖子吧',
                                onRetry: _feed.refresh,
                              ),
                      )
                    else ...[
                      if (pinnedPosts.isNotEmpty)
                        SliverToBoxAdapter(
                          child: PinnedPostSummaryBar(
                            posts: pinnedPosts,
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
                          // 点赞不重建列表，点击时取这条帖子的最新状态。
                          Post latest() =>
                              context.read<PostProvider>().postFor(post.id) ??
                              post;
                          final isSelected = _selectedPost?.id == post.id &&
                              _selectedUserId == null &&
                              _useSplitLayout;
                          return DecoratedBox(
                            position: DecorationPosition.foreground,
                            decoration: BoxDecoration(
                              border: isSelected
                                  ? Border(
                                      left: BorderSide(
                                        color: AppThemeTokens.of(context)
                                            .primary,
                                        width: 3,
                                      ),
                                    )
                                  : null,
                            ),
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
                                inset: 36,
                                child: CommunityPostCard(
                                  post: post,
                                  onAuthorTap: _openUserInSplit,
                                  onPostAction: (action) =>
                                      _handlePostAction(latest(), action),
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
                                    if (_useSplitLayout) {
                                      _openPostInSplit(latest(),
                                          feedKind: sort, position: index);
                                    } else {
                                      _openFeedDetail(latest(),
                                          sort: sort, position: index);
                                    }
                                  },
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
    bool error = false,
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
            ThemeStateArt(
                error: error,
                fallback: Icon(
                  Icons.chat_bubble_outline,
                  size: 64,
                  color: AppThemeTokens.of(context).textTertiary,
                )),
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
                style: OutlinedButton.styleFrom(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFeedSkeleton() {
    final tokens = AppThemeTokens.of(context);
    final fill = tokens.surfaceMuted;
    Widget bar(double width, {double height = 12}) => Container(
          width: width,
          height: height,
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(AppShape.of(context).sm),
          ),
        );

    return AppCardSurface(
      key: const ValueKey('feed-skeleton-card'),
      applyCardStyle: false,
      themeArt: false,
      followCardOpacity: false,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(color: tokens.card),
      child: SkeletonPulse(
          child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(radius: 20, backgroundColor: fill),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                bar(132),
                bar(double.infinity),
                bar(180),
                Container(
                  height: 132,
                  decoration: BoxDecoration(
                    color: fill,
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ],
            ),
          ),
        ],
      )),
    );
  }
}

/// 滑动中的一个列表。两个列表始终首尾相接，隔着几个标签切换也只滑一屏。
class _FeedPage extends StatelessWidget {
  const _FeedPage({
    super.key,
    required this.index,
    required this.slide,
    required this.position,
    required this.child,
  });

  final int index;
  final ({int from, int to})? slide;
  final ValueListenable<double> position;
  final Widget child;

  double _offset(double visual) {
    final slide = this.slide;
    if (slide == null) return 0;
    final progress = (visual - slide.from) / (slide.to - slide.from);
    final side = slide.to > slide.from ? 1 : -1;
    return side * ((index == slide.to ? 1 : 0) - progress);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
        valueListenable: position,
        child: RepaintBoundary(child: child),
        builder: (context, visual, child) => FractionalTranslation(
          translation: Offset(_offset(visual), 0),
          child: child,
        ),
      );
}
