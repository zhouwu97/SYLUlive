part of '../shuitie_screen.dart';

extension _SplitDetail on _ShuitieScreenState {
  Widget _buildResponsiveLayout(bool isDark, double width, bool hasDetail) {
    // 两个区域保持相同的 Element 路径，缩放窗口时保留滚动、焦点和回复草稿。
    return Stack(
      children: [
        Positioned(
          top: 0,
          bottom: 0,
          left: 0,
          width: _useSplitLayout ? 380 : width,
          child: Offstage(
            offstage: !_useSplitLayout && hasDetail,
            child: Container(
              decoration: BoxDecoration(
                border: Border(
                  right: BorderSide(
                    color: appCardDividerColor(
                        context,
                        isDark
                            ? Colors.white10
                            : Colors.black.withValues(alpha: 0.05)),
                    width: _useSplitLayout ? 1 : 0,
                  ),
                ),
              ),
              child: Stack(
                children: [
                  ThemeHeroPane(
                    slot: 'home',
                    child: Builder(
                      builder: (paneContext) =>
                          _buildMobileLayout(isDark, paneContext),
                    ),
                  ),
                  if (widget.onPublish != null &&
                      ResponsiveUtil.useSideNavigation(context))
                    Positioned(
                      right: 16,
                      bottom: MediaQuery.paddingOf(context).bottom + 20,
                      child: Theme(
                        data: Theme.of(context).copyWith(
                          floatingActionButtonTheme: Theme.of(context)
                              .floatingActionButtonTheme
                              .copyWith(
                                sizeConstraints: const BoxConstraints.tightFor(
                                  width: 52,
                                  height: 52,
                                ),
                              ),
                        ),
                        child: ThemeOrnamented(
                          slot: 'fab',
                          child: FloatingActionButton(
                            key: const ValueKey('home-tablet-publish-fab'),
                            heroTag: null,
                            tooltip: '发布',
                            onPressed: widget.onPublish,
                            backgroundColor:
                                AppThemeTokens.of(context).primaryFill,
                            elevation: 2,
                            shape: const CircleBorder(),
                            child: Icon(
                              Icons.edit_rounded,
                              color: AppThemeTokens.of(context).onPrimaryFill,
                              size: 22,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          top: 0,
          bottom: 0,
          left: _useSplitLayout ? 380 : 0,
          right: 0,
          child: Offstage(
            offstage: !_useSplitLayout && !hasDetail,
            child: NotificationListener<NavigationNotification>(
              onNotification: (notification) {
                // 局部详情先返回个人主页，不能同时关闭外层信息流详情。
                _detailHandlesBack = notification.canHandlePop;
                return false;
              },
              child: SharedPageBackground(
                child: hasDetail
                    ? _buildRightDetailContainer(isDark)
                    : _buildEmptyDetailState(isDark),
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _closeNarrowDetail() {
    _detailHandlesBack = false;
    _finalizeSplitDwell();
    _redraw(() {
      _selectedPost = null;
      _selectedUserId = null;
    });
  }

  Widget _buildRightDetailContainer(bool isDark) {
    final detailBackground =
        context.watch<ThemeProvider?>()?.hasSeeThroughBackground == true
            ? Colors.transparent
            : AppThemeTokens.of(context).surfaceElevated;
    final selectedUserId = _selectedUserId;
    if (selectedUserId != null) {
      return ColoredBox(
        color: detailBackground,
        child: UserHomeScreen(
          key: ValueKey('user-$selectedUserId'),
          userId: selectedUserId,
          onBack: _closeNarrowDetail,
        ),
      );
    }

    final content = ClipRect(
      child: _selectedPost!.isPoll
          ? PollDetailScreen(
              key: ValueKey(_selectedPost!.id),
              pollId: _selectedPost!.pollMeta!.id,
              initialPost: _selectedPost,
              isDesktopSplitMode: true,
              hideBackButton: _useSplitLayout,
              onBack: _useSplitLayout ? null : _closeNarrowDetail,
              onDeleted: _closeNarrowDetail,
              onAuthorTap: _openUserInSplit,
            )
          : PostDetailScreen(
              key: ValueKey(_selectedPost!.id),
              postId: _selectedPost!.id,
              isMarket: false,
              initialPost: _selectedPost,
              isDesktopSplitMode: true,
              hideBackButton: _useSplitLayout,
              onBack: _useSplitLayout ? null : _closeNarrowDetail,
              onDeleted: _closeNarrowDetail,
              scrollToReplies: _selectedScrollToReplies,
              onAuthorTap: _openUserInSplit,
            ),
    );

    return ColoredBox(
      color: detailBackground,
      child: content,
    );
  }

  void _openPostInSplit(Post post,
      {bool scrollToReplies = false, String feedKind = '', int position = 0}) {
    if (!mounted) return;
    _detailHandlesBack = false;
    _finalizeSplitDwell(newPostId: post.id);
    _recordSplitOpen(post, feedKind: feedKind, position: position);
    _redraw(() {
      _selectedPost = post;
      _selectedUserId = null;
      _selectedScrollToReplies = scrollToReplies;
    });
    if (scrollToReplies) {
      // PostDetailScreen 在 initState 读取 scrollToReplies 后重置，
      // 避免同帖重复打开时再次滚动。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _selectedScrollToReplies) {
          _redraw(() => _selectedScrollToReplies = false);
        }
      });
    }
  }

  // ── FEED-3 open/dwell 归因 ───────────────────────────────────────

  /// 结束当前分屏帖子的停留计时（切换到另一帖/用户/关闭时调用）。
  void _finalizeSplitDwell({int? newPostId}) {
    final prev = _splitOrigin;
    _splitOrigin = null;
    if (prev == null || (newPostId != null && prev.postId == newPostId)) {
      return;
    }
    final dwellMs = DateTime.now().difference(prev.openedAt).inMilliseconds;
    if (dwellMs > 0) {
      _feedEventService.enqueue(FeedEvent(
        feedSessionId: prev.sessionId,
        feedKind: prev.feedKind,
        algorithmVersion: prev.algorithm,
        type: 'dwell',
        postId: prev.postId,
        dwellMs: dwellMs,
      ));
    }
  }

  /// 记录分屏打开事件的归因上下文。
  void _recordSplitOpen(Post post,
      {required String feedKind, required int position}) {
    final sessionId = _feedSessionService.currentSessionId;
    if (sessionId == null) return;
    final kind =
        feedKind.isEmpty ? (_feed.currentRemoteSort ?? 'all') : feedKind;
    final algorithm =
        PostCacheService.expectedAlgorithmVersion(boardId: 1, sort: kind);
    _feedEventService.enqueue(FeedEvent(
      feedSessionId: sessionId,
      feedKind: kind,
      algorithmVersion: algorithm,
      type: 'open',
      postId: post.id,
      position: position,
    ));
    _splitOrigin = _SplitOrigin(
      postId: post.id,
      sessionId: sessionId,
      feedKind: kind,
      algorithm: algorithm,
      openedAt: DateTime.now(),
    );
  }

  /// 移动端：打开详情前记 open，返回后记 dwell（不侵入详情页）。
  void _openFeedDetail(Post post,
      {required String sort, required int position}) {
    final sessionId = _feedSessionService.currentSessionId;
    final algorithm =
        PostCacheService.expectedAlgorithmVersion(boardId: 1, sort: sort);
    final openedAt = DateTime.now();
    if (sessionId != null) {
      _feedEventService.enqueue(FeedEvent(
        feedSessionId: sessionId,
        feedKind: sort,
        algorithmVersion: algorithm,
        type: 'open',
        postId: post.id,
        position: position,
      ));
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => post.isPoll
            ? PollDetailScreen(
                pollId: post.pollMeta!.id,
                initialPost: post,
              )
            : PostDetailScreen(
                postId: post.id,
                isMarket: false,
                initialPost: post,
              ),
      ),
    ).then((_) {
      if (sessionId == null || !mounted) return;
      final dwellMs = DateTime.now().difference(openedAt).inMilliseconds;
      if (dwellMs > 0) {
        _feedEventService.enqueue(FeedEvent(
          feedSessionId: sessionId,
          feedKind: sort,
          algorithmVersion: algorithm,
          type: 'dwell',
          postId: post.id,
          dwellMs: dwellMs,
        ));
      }
    });
  }

  void _openUserInSplit(int userId) {
    if (!mounted) return;
    _detailHandlesBack = false;
    _finalizeSplitDwell();
    if (!_useSplitLayout) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => UserHomeScreen(userId: userId)),
      );
      return;
    }
    _redraw(() {
      _selectedPost = null;
      _selectedUserId = userId;
    });
  }

  // ── FEED-3 卡片操作菜单 ──────────────────────────────────────────
}

/// FEED-3 桌面分屏打开帖子的归因上下文。
class _SplitOrigin {
  _SplitOrigin({
    required this.postId,
    required this.sessionId,
    required this.feedKind,
    required this.algorithm,
    required this.openedAt,
  });

  final int postId;
  final String sessionId;
  final String feedKind;
  final String algorithm;
  final DateTime openedAt;
}
