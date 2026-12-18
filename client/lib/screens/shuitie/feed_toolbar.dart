part of '../shuitie_screen.dart';

extension _FeedToolbar on _ShuitieScreenState {
  Widget _buildFeedTabs(double tabWidth, {required bool immersive}) {
    final tokens = AppThemeTokens.of(context);
    final height = immersive ? 44.0 : _homeTopBarHeight;
    final indicatorInsetX = immersive ? 2.0 : 4.0;
    final indicatorInsetY = immersive ? 4.0 : 12.0;

    return SizedBox(
      width: tabWidth * kFeedModes.length,
      height: height,
      child: ValueListenableBuilder<double>(
        valueListenable: _feedVisualIndexListenable,
        builder: (context, visualIndex, child) {
          return Stack(
            children: [
              Positioned(
                left: visualIndex * tabWidth + indicatorInsetX,
                top: indicatorInsetY,
                bottom: indicatorInsetY,
                width: tabWidth - 2 * indicatorInsetX,
                child: DecoratedBox(
                  key: const ValueKey('home-feed-tab-indicator'),
                  decoration: BoxDecoration(
                    color: tokens.primaryContainer,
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
                      tokens.appBarForeground,
                      tokens.onPrimaryContainer,
                      activeT,
                    )!;

                    return SizedBox(
                      width: tabWidth,
                      height: height,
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
                              padding: EdgeInsets.symmetric(
                                horizontal: indicatorInsetX + 2,
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  config.label,
                                  style: TextStyle(
                                    fontSize: 15,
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
  Widget _buildHomeTopBar(bool isDark, {required bool immersive}) {
    final foreground = AppThemeTokens.of(context).appBarForeground;
    return SizedBox(
      key: const ValueKey('home-feed-top-bar'),
      height: _homeTopBarHeight,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // 左侧三横线
          Positioned(
            left: 12,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  IconButton(
                    tooltip: '校园服务',
                    onPressed: _openHomeServicePanel,
                    icon: AppThemeStyle.of(context)
                            .serviceIcon(context, 'menu', size: 26) ??
                        Icon(Icons.menu_rounded, size: 26, color: foreground),
                    padding: EdgeInsets.zero,
                  ),
                  if (_feed.showCheckInDot ||
                      _feed.unreadAnnouncements.isNotEmpty)
                    Positioned(
                      top: 9,
                      right: 8,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: const Color(
                            0xFFEF4444,
                          ), // theme: fixed — 签到奖励或异常状态的识别色
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isDark ? Colors.black87 : Colors.white,
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          // 中间标签（独立居中）
          Center(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final tabWidth =
                    ((constraints.maxWidth - 112) / kFeedModes.length).clamp(
                  8.0,
                  60.0,
                );
                return _buildFeedTabs(tabWidth, immersive: immersive);
              },
            ),
          ),
          // 右侧私信图标
          Positioned(
            right: 12,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Consumer<MessageProvider>(
                builder: (context, msgProvider, _) {
                  final hasUnread = msgProvider.conversations.any(
                    (c) => c.unreadCount > 0,
                  );
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      IconButton(
                        tooltip: '消息',
                        onPressed: _openMessages,
                        icon: AppThemeStyle.of(context)
                                .serviceIcon(context, 'messages', size: 25) ??
                            Icon(
                              Icons.chat_bubble_outline_rounded,
                              size: 25,
                              color: foreground,
                            ),
                        padding: EdgeInsets.zero,
                      ),
                      if (hasUnread)
                        Positioned(
                          right: 8,
                          top: 8,
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: Colors.red,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---- Mobile Layout ----
  Widget _buildMobileLayout(bool isDark, BuildContext paneContext) {
    final immersive = HomeThemedHeaderBanner.isImmersive(paneContext);
    final photoBackground = context.watch<ThemeProvider>().needsPhotoContrast;
    final tokens = AppThemeTokens.of(context);
    final bar = Color.alphaBlend(tokens.appBarBackground, tokens.background);
    final lightStatusIcons = (!immersive && photoBackground) ||
        ThemeData.estimateBrightnessForColor(bar) == Brightness.dark;
    final statusStyle = lightStatusIcons
        ? SystemUiOverlayStyle.light
        : SystemUiOverlayStyle.dark;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      // light/dark 常量自带黑色导航栏；首页铺到屏幕底部，必须显式透明，否则整个 App 底部出现黑边。
      value: statusStyle.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
        systemNavigationBarIconBrightness:
            isDark ? Brightness.light : Brightness.dark,
      ),
      child: SafeArea(
        top: !immersive,
        bottom: false,
        child: Column(
          children: [
            // 普通首页让信息流从搜索框下方开始滚动，避免帖子在搜索框边缘透出。
            if (!immersive) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: _buildHomeTopBar(isDark, immersive: false),
              ),
              Center(
                child: ConstrainedBox(
                  constraints:
                      const BoxConstraints(maxWidth: _homeFeedMaxWidth),
                  child: Padding(
                    key: const ValueKey('home-feed-search'),
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                    child: _buildSearchBar(),
                  ),
                ),
              ),
            ],
            Expanded(child: _buildFeedContent(isDark, immersive: immersive)),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchBar() {
    final appearance = context.watch<ThemeProvider>();
    final tokens = AppThemeTokens.of(context);
    return AppCardSurface(
      height: 46,
      surfaceOpacity: appearance.hasImmersiveHero('home')
          ? appearance.effectiveComponentOpacity * .82
          : null,
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: BorderRadius.circular(AppShape.of(context).lg),
        border: Border.all(color: tokens.outline),
      ),
      child: TextField(
        key: const ValueKey('feed-search-field'),
        textAlignVertical: TextAlignVertical.center,
        controller: _searchController,
        focusNode: _searchFocusNode,
        onChanged: _onSearchChanged,
        onSubmitted: _runSearch,
        textInputAction: TextInputAction.search,
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          border: InputBorder.none,
          isDense: true,
          filled: false,
          contentPadding: EdgeInsets.zero,
          prefixIconConstraints:
              const BoxConstraints(minWidth: 44, minHeight: 46),
          suffixIconConstraints:
              const BoxConstraints(minWidth: 44, minHeight: 46),
          hintText: '搜索帖子',
          hintStyle: TextStyle(
            fontSize: 14,
            color: AppThemeTokens.of(context).textSecondary,
          ),
          prefixIcon: AppThemeStyle.of(context)
                  .serviceIcon(context, 'search', size: 22) ??
              Icon(
                Icons.search_rounded,
                size: 20,
                color: AppThemeTokens.of(context).textSecondary,
              ),
          suffixIcon: _searchController.text.isEmpty
              ? null
              : IconButton(
                  tooltip: '清空搜索',
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () {
                    _searchController.clear();
                    _redraw(() {});
                  },
                ),
        ),
      ),
    );
  }
}
