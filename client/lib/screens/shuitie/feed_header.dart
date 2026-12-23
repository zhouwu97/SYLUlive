part of '../shuitie_screen.dart';

extension _FeedHeader on _ShuitieScreenState {
  Widget _buildFreshnessBanner() {
    final colors = Theme.of(context).colorScheme;
    return AppCardSurface(
      key: const ValueKey('feed-freshness-banner-container'),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(19),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.45),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(19),
        child: InkWell(
          key: const ValueKey('feed-freshness-banner'),
          borderRadius: BorderRadius.circular(19),
          onTap: () => unawaited(_feed.applyFreshnessBanner()),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.arrow_upward_rounded,
                  size: 16,
                  color: colors.primary,
                ),
                const SizedBox(width: 6),
                Text(
                  _feed.freshnessBannerLabel,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _prefetchFeedImages({
    required String mode,
    required int revision,
    required List<Post> posts,
    required int limit,
  }) {
    if (posts.isEmpty || limit <= 0) return;
    if (_feedPrefetchMode != mode || _feedPrefetchRevision != revision) {
      _feedImagePrefetchCoordinator.invalidate();
      _feedPrefetchMode = mode;
      _feedPrefetchRevision = revision;
      _feedPrefetchCursor = 0;
      _feedPrefetchNearViewport = false;
    }
    if (_feedPrefetchCursor >= posts.length) return;

    final target = calculateImageDecodeTarget(
      logicalSize: Size(MediaQuery.sizeOf(context).width, 300),
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      maxLongEdge: imageMediumLongEdge,
      fallbackLogicalSize: const Size(360, 220),
    );
    final tasks = <ImagePrefetchTask>[];
    var cursor = _feedPrefetchCursor;
    while (cursor < posts.length && tasks.length < limit) {
      for (final image in posts[cursor].images) {
        if (tasks.length >= limit) break;
        final task = _buildPublicImagePrefetchTask(image, target);
        if (task != null) tasks.add(task);
      }
      cursor++;
    }
    _feedPrefetchCursor = cursor;
    if (tasks.isNotEmpty) {
      unawaited(_feedImagePrefetchCoordinator.enqueue(tasks, limit: limit));
    }
  }

  ImagePrefetchTask? _buildPublicImagePrefetchTask(
    PostImage image,
    ImageDecodeTarget target,
  ) {
    final originUrl = ApiConstants.fullUrl(image.resolvedOriginUrl);
    if (originUrl.isEmpty) return null;
    final selection = PostMediaView.resourceForPostImage(image, target);
    if (!selection.shouldResize || selection.url.isEmpty) return null;

    return ImagePrefetchTask(
      cacheKey: selection.url,
      isCached: () async =>
          await PostImageCache.manager.getFileFromCache(selection.url) != null,
      preload: () {
        if (!mounted) return Future<void>.value();
        final provider = CachedNetworkImageProvider(
          selection.url,
          cacheManager: PostImageCache.manager,
          cacheKey: selection.url,
        );
        return precacheImage(
          ResizeImage.resizeIfNeeded(
            target.width,
            target.height,
            provider,
          ),
          context,
        );
      },
    );
  }

  List<Widget> _buildHomeHeaderSlivers(
    bool isDark,
    FeedModeConfig config, {
    required bool immersive,
  }) {
    if (!immersive) {
      return [
        SliverToBoxAdapter(
          child: HomeThemedHeaderBanner(feedModeLabel: config.label),
        ),
      ];
    }

    final scroll = _feedScrollControllers[config.key]!;
    final topInset = MediaQuery.paddingOf(context).top;
    final heroHeight = HomeThemedHeaderBanner.immersiveHeight(context);
    // 沉浸页头滚过最后 48 像素时压上半透明底色，继续露出 hero。
    double backdropOpacity(double offset) =>
        ((offset - (heroHeight - 48)) / 48).clamp(0.0, 1.0) * 0.55;

    return [
      SliverPersistentHeader(
        key: const ValueKey('home-status-strip'),
        pinned: true,
        delegate: _HomePinnedBarDelegate(
          height: topInset,
          scroll: scroll,
          solidAt: backdropOpacity,
          backdrop: (offset) => ThemeHeroSlice(
            slot: 'home',
            top: 0,
            scrollOffset: offset,
          ),
          child: const SizedBox.shrink(),
        ),
      ),
      SliverToBoxAdapter(
        child: HomeThemedHeaderBanner(
          feedModeLabel: config.label,
          heroExtend: _homeControlsHeight,
        ),
      ),
      SliverPersistentHeader(
        key: const ValueKey('home-feed-controls'),
        pinned: true,
        delegate: _HomePinnedBarDelegate(
          height: _homeControlsHeight,
          scroll: scroll,
          solidAt: backdropOpacity,
          divider: true,
          backdrop: (offset) => ThemeHeroSlice(
            slot: 'home',
            top: topInset + math.max(0.0, heroHeight - offset),
            scrollOffset: offset,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: _buildHomeTopBar(isDark, immersive: true),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 2),
                child: _buildSearchBar(),
              ),
            ],
          ),
        ),
      ),
    ];
  }
}

// ---- 沉浸页头吸顶条：状态栏条与「顶栏 + 搜索框」两段 ----
/// [solidAt] 返回当前滚动下各段底色的不透明度（0 透明露出背景，1 实色顶栏）。
class _HomePinnedBarDelegate extends SliverPersistentHeaderDelegate {
  _HomePinnedBarDelegate({
    required this.height,
    required this.scroll,
    required this.solidAt,
    required this.child,
    required this.backdrop,
    this.divider = false,
  });

  final double height;
  final ScrollController scroll;
  final double Function(double offset) solidAt;
  final Widget child;

  final bool divider;

  /// 底色下面的 hero 切片，按当前滚动偏移构建。
  final Widget Function(double offset) backdrop;

  @override
  double get maxExtent => height;

  @override
  double get minExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final tokens = AppThemeTokens.of(context);
    final bar = Color.alphaBlend(tokens.appBarBackground, tokens.background);
    return ListenableBuilder(
      listenable: scroll,
      child: child,
      builder: (context, child) {
        final offset = scroll.hasClients ? scroll.offset : 0.0;
        final t = solidAt(offset).clamp(0.0, 1.0);
        return Stack(
          fit: StackFit.expand,
          children: [
            backdrop(offset),
            if (t > 0) ColoredBox(color: bar.withValues(alpha: bar.a * t)),
            if (divider)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 0.5,
                child: ColoredBox(
                  color: tokens.divider.withValues(alpha: tokens.divider.a * t),
                ),
              ),
            child!,
          ],
        );
      },
    );
  }

  @override
  bool shouldRebuild(covariant _HomePinnedBarDelegate oldDelegate) {
    return oldDelegate.height != height ||
        oldDelegate.scroll != scroll ||
        oldDelegate.solidAt != solidAt ||
        oldDelegate.divider != divider ||
        oldDelegate.backdrop != backdrop ||
        oldDelegate.child != child;
  }
}
