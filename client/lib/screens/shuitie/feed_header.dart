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

  List<Widget> _buildHomeHeaderSlivers(FeedModeConfig config) => [
        SliverToBoxAdapter(
          child: SizedBox(
            height: MediaQuery.paddingOf(context).top + _homeControlsHeight,
          ),
        ),
        SliverToBoxAdapter(
          child: HomeThemedHeaderBanner(feedModeLabel: config.label),
        ),
      ];

  /// 列表离顶部的程度，0 为贴顶、1 为已滚过 [distance]；左右滑动切换时按两页的进度过渡。
  double _feedScrolledPast(double distance) {
    double at(int index) {
      final scroll = _feedScrollControllers[kFeedModes[index].key]!;
      return scroll.hasClients
          ? (scroll.offset / distance).clamp(0.0, 1.0)
          : 0.0;
    }

    final visual = _feedVisualIndexListenable.value
        .clamp(0.0, kFeedModes.length - 1.0);
    return lerpDouble(at(visual.floor()), at(visual.ceil()), visual % 1)!;
  }
}
