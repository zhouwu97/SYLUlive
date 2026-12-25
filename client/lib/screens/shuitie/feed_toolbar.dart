part of '../shuitie_screen.dart';

extension _FeedToolbar on _ShuitieScreenState {
  /// 平铺顶栏用蓝线标出选中的分类；压在主题大图上时用底色胶囊。
  Widget _buildFeedTabs(double tabWidth, {required bool overArt}) {
    final tokens = AppThemeTokens.of(context);
    const height = 44.0;
    const indicatorInsetX = 3.0;
    const indicatorInsetY = 4.0;
    const lineWidth = 20.0;
    final barHeight = overArt ? height : _homeTopBarHeight;

    return SizedBox(
      width: tabWidth * kFeedModes.length,
      height: barHeight,
      child: ValueListenableBuilder<double>(
        valueListenable: _feedVisualIndexListenable,
        builder: (context, visualIndex, child) {
          return Stack(
            children: [
              Positioned(
                left: visualIndex * tabWidth +
                    (overArt ? indicatorInsetX : (tabWidth - lineWidth) / 2),
                top: overArt ? indicatorInsetY : null,
                bottom: overArt ? indicatorInsetY : 0,
                height: overArt ? null : 3,
                width: overArt ? tabWidth - 2 * indicatorInsetX : lineWidth,
                child: DecoratedBox(
                  key: const ValueKey('home-feed-tab-indicator'),
                  decoration: BoxDecoration(
                    color: overArt
                        ? tokens.primaryContainer
                        : Theme.of(context).colorScheme.primary,
                    borderRadius: BorderRadius.circular(
                      AppShape.of(context).pill,
                    ),
                  ),
                ),
              ),
              // 让墨水反馈绘制在选中底色之上。
              Material(
                type: MaterialType.transparency,
                child: Row(
                  children: List.generate(kFeedModes.length, (index) {
                    final config = kFeedModes[index];
                    final activeT = (1 - (visualIndex - index).abs()).clamp(
                      0.0,
                      1.0,
                    );
                    final color = Color.lerp(
                      overArt ? tokens.appBarForeground : tokens.textSecondary,
                      overArt ? tokens.onPrimaryContainer : tokens.textPrimary,
                      activeT,
                    )!;

                    return SizedBox(
                      width: tabWidth,
                      height: barHeight,
                      child: Semantics(
                        selected: _feed.feedMode == config.key,
                        button: true,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(
                            AppShape.of(context).pill,
                          ),
                          onTap: () {
                            unawaited(_changeFeedMode(config.key));
                          },
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: indicatorInsetX + 2,
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  config.label,
                                  style: TextStyle(
                                    fontSize: overArt ? 15 : 16,
                                    fontWeight: activeT > 0.5
                                        ? FontWeight.w700
                                        : FontWeight.w400,
                                    color: color,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // ---- 顶部导航栏 ----
  /// 菜单、信息流分类、搜索与通知。默认平铺在页面底色上；
  /// [overArt] 压在主题页头的大图上，用三颗玻璃胶囊托住文字。
  Widget _buildHomeTopBar({bool overArt = false}) {
    final tokens = AppThemeTokens.of(context);
    final foreground =
        overArt ? tokens.appBarForeground : tokens.textPrimary;
    final style = AppThemeStyle.of(context);
    Widget group(Widget child) =>
        overArt ? GlassCapsule(child: child) : child;
    final bar = SizedBox(
      key: const ValueKey('home-feed-top-bar'),
      height: _homeTopBarHeight,
      child: Padding(
        // 平铺时图标自带 10 的点按留白，图标本身仍对齐 16 的页边距。
        padding: EdgeInsets.symmetric(horizontal: overArt ? 16 : 6),
        child: Row(
          children: [
            group(GlassCapsuleButton(
              tooltip: '校园服务',
              onPressed: _openHomeServicePanel,
              dot:
                  _feed.showCheckInDot || _feed.unreadAnnouncements.isNotEmpty,
              icon: style.serviceIcon(context, 'menu', size: 24) ??
                  Icon(Icons.menu_rounded, size: 24, color: foreground),
            )),
            SizedBox(width: overArt ? 8 : 2),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) => Align(
                  alignment: Alignment.centerLeft,
                  child: group(_buildFeedTabs(
                    ((constraints.maxWidth - 2) / kFeedModes.length)
                        .clamp(8.0, overArt ? 64.0 : 58.0),
                    overArt: overArt,
                  )),
                ),
              ),
            ),
            if (overArt) const SizedBox(width: 8),
            group(Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                GlassCapsuleButton(
                  key: const ValueKey('home-feed-search'),
                  tooltip: '搜索',
                  width: overArt ? 40 : 44,
                  onPressed: _openSearch,
                  icon: style.serviceIcon(context, 'search', size: 22) ??
                      Icon(Icons.search_rounded, size: 24, color: foreground),
                ),
                GlassCapsuleButton(
                  key: const ValueKey('home-feed-notifications'),
                  tooltip: '通知',
                  width: overArt ? 40 : 44,
                  onPressed: _openNotifications,
                  dot: _feed.unreadReplyCount > 0,
                  icon: Icon(Icons.notifications_none_rounded,
                      size: 24, color: foreground),
                ),
              ],
            )),
          ],
        ),
      ),
    );
    if (overArt) return bar;
    return Material(type: MaterialType.transparency, child: bar);
  }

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
