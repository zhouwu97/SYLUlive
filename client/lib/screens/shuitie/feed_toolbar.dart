part of '../shuitie_screen.dart';

extension _FeedToolbar on _ShuitieScreenState {
  Widget _buildHomeTopBar() => HomeFeedToolbar(
        visualIndex: _feedVisualIndexListenable,
        selectedMode: _feed.feedMode,
        onSelected: (key) => unawaited(_changeFeedMode(key)),
        onMenu: _openHomeServicePanel,
        onSearch: _openSearch,
        onNotifications: _openNotifications,
        menuDot: _feed.showCheckInDot || _feed.unreadAnnouncements.isNotEmpty,
        notificationDot: _feed.unreadReplyCount > 0,
      );

  void _openSearch() => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const SearchResultsScreen()),
      );

  Future<void> _openNotifications() async {
    if (!context.read<AuthProvider>().isLoggedIn) {
      Navigator.pushNamed(context, '/login');
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const NotificationsScreen()),
    );
    if (mounted) await _feed.reloadUnreadReplies();
  }

  // ---- Mobile Layout ----
  Widget _buildMobileLayout(bool isDark, double width) {
    final tokens = AppThemeTokens.of(context);
    final barHeight = MediaQuery.paddingOf(context).top + HomeFeedToolbar.height;
    final decorated = ThemeHeaderResolved.of(context, 'home').hasDecoration;
    final ambient = context.watch<ThemeProvider>().themeAmbient;
    final hasAmbient = (ambient?['pages'] as List?)?.contains('home') == true &&
        ThemeMotionScene.levelOf(context) == ThemePlayback.full;
    final statusStyle = ThemeData.estimateBrightnessForColor(tokens.card) ==
            Brightness.dark
        ? SystemUiOverlayStyle.light
        : SystemUiOverlayStyle.dark;
    final scrollChanges = Listenable.merge(
        [_feedVisualIndexListenable, ..._feedScrollControllers.values]);
    final topBar = Padding(
      padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _homeFeedMaxWidth),
          child: _buildHomeTopBar(),
        ),
      ),
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      // light/dark 常量自带黑色导航栏；首页铺到屏幕底部，必须显式透明，否则整个 App 底部出现黑边。
      value: statusStyle.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
        systemNavigationBarIconBrightness:
            isDark ? Brightness.light : Brightness.dark,
      ),
      // 帖子直接铺在一层实色底上，壁纸不从首页透出来。
      child: ColoredBox(
        color: tokens.card,
        child: Stack(
          children: [
            // 页头图越过顶栏的渐隐部分垫在帖子后面，列表一滚动就淡出。
            if (decorated)
              Positioned.fill(
                child: ListenableBuilder(
                  listenable: scrollChanges,
                  child: ThemeHomeHero(
                    width: width,
                    barHeight: barHeight,
                    color: tokens.card,
                    tail: true,
                  ),
                  builder: (context, art) =>
                      Opacity(opacity: 1 - _feedScrolledPast(64), child: art),
                ),
              ),
            // 首页底色不透明，环境效果画在底色和帖子之间。
            if (hasAmbient)
              Positioned.fill(
                child: ThemeAmbientLayer(effect: ambient, page: 'home'),
              ),
            Positioned.fill(
              child: decorated || hasAmbient
                  ? FeedSharedSurface(child: _buildFeedContent(isDark))
                  : _buildFeedContent(isDark),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: decorated
                  ? ColoredBox(
                      color: tokens.card,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: ThemeHomeHero(
                              width: width,
                              barHeight: barHeight,
                              color: tokens.card,
                            ),
                          ),
                          topBar,
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: .5,
                            child: ListenableBuilder(
                              listenable: scrollChanges,
                              builder: (context, _) => ColoredBox(
                                color: tokens.divider.withValues(
                                    alpha: tokens.divider.a *
                                        _feedScrolledPast(64)),
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  : DecoratedBox(
                      decoration: BoxDecoration(
                        color: tokens.card,
                        border: Border(
                          bottom: BorderSide(color: tokens.divider, width: .5),
                        ),
                      ),
                      child: topBar,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
