part of '../shuitie_screen.dart';

extension _FeedToolbar on _ShuitieScreenState {
  Widget _buildHomeTopBar({bool overArt = false}) => HomeFeedToolbar(
        overArt: overArt,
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
  Widget _buildMobileLayout(bool isDark, BuildContext paneContext) {
    final immersive = HomeThemedHeaderBanner.isImmersive(paneContext);
    final tokens = AppThemeTokens.of(context);
    final bar = immersive
        ? Color.alphaBlend(tokens.appBarBackground, tokens.background)
        : tokens.card;
    final lightStatusIcons =
        ThemeData.estimateBrightnessForColor(bar) == Brightness.dark;
    final statusStyle = lightStatusIcons
        ? SystemUiOverlayStyle.light
        : SystemUiOverlayStyle.dark;
    final feed = _buildFeedContent(isDark, immersive: immersive);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      // light/dark 常量自带黑色导航栏；首页铺到屏幕底部，必须显式透明，否则整个 App 底部出现黑边。
      value: statusStyle.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
        systemNavigationBarIconBrightness:
            isDark ? Brightness.light : Brightness.dark,
      ),
      child: immersive
          ? feed
          // 帖子直接铺在一层实色底上，壁纸不从首页透出来。
          : ColoredBox(
              color: tokens.card,
              child: Stack(
                children: [
                  Positioned.fill(child: feed),
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: tokens.card,
                        border: Border(
                          bottom:
                              BorderSide(color: tokens.divider, width: .5),
                        ),
                      ),
                      child: Padding(
                        padding: EdgeInsets.only(
                          top: MediaQuery.paddingOf(context).top,
                        ),
                        child: Center(
                          heightFactor: 1,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                                maxWidth: _homeFeedMaxWidth),
                            child: _buildHomeTopBar(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
