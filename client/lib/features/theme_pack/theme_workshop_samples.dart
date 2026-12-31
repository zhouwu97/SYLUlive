import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../models/post.dart';
import '../../models/user.dart';
import '../../platform/app_platform.dart';
import '../../widgets/app_art_icon.dart';
import '../../widgets/campus/campus_service_grid.dart';
import '../../widgets/campus/campus_service_item.dart';
import '../../widgets/feed/feed_post_layout.dart' show FeedSharedSurface;
import '../../widgets/feed/home_feed_toolbar.dart';
import 'theme_motion.dart';
import '../../providers/theme_provider.dart'
    show glassCardOpacity, kMinCardOpacity, ThemePlayback;
import '../../theme/app_palette.dart';
import '../../theme/app_theme_tokens.dart';
import '../../theme/app_theme_style.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/campus/campus_header.dart';
import '../../widgets/floating_bottom_nav.dart';
import '../../widgets/frosted_glass.dart';
import '../../widgets/liquid_bottom_nav.dart';
import '../../widgets/market_post_card.dart';
import '../../widgets/opacity_safe_backdrop_filter.dart';
import '../../widgets/post_card.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_tile.dart';
import 'theme_appearance.dart';
import 'theme_contrast.dart';
import 'theme_hero_layer.dart';
import 'theme_manifest.dart';
import 'theme_navigation_images.dart';
import 'theme_presentation.dart';
import 'theme_widget_palette.dart';
import 'themed_wallpaper_layer.dart';

enum WorkshopSamplePage {
  home('首页'),
  market('集市'),
  schedule('课表'),
  campus('校园'),
  me('我'),
  userHome('个人主页'),
  settings('设置'),
  toolbox('工具箱');

  const WorkshopSamplePage(this.label);
  final String label;
}

enum WorkshopSampleState {
  normal('正常'),
  loading('加载'),
  empty('空态'),
  error('失败'),
  permission('权限');

  const WorkshopSampleState(this.label);
  final String label;
}

enum WorkshopFocusTarget {
  colors,
  courses,
  wallpaper,
  material,
  layoutHome,
  layoutCampus,
  layoutMe,
  decoHome,
  decoCampus,
  decoMe,
  icons,
  widgets,
}

final User _sampleAuthor = User(
  id: 1001,
  studentId: '2024010101',
  nickname: '沈理创作者',
  createdAt: DateTime(2026, 9, 1),
  exp: 360,
  creditScore: 100,
);

final Post _sampleFeedPost = Post(
  id: 9001,
  title: '图书馆三楼靠窗自习位光线真好',
  content: '今天下午阳光洒在桌面上，整理完了高数第三章笔记，大家期末复习加油。',
  boardId: 1,
  authorId: 1001,
  postType: 'study',
  likeCount: 28,
  replyCount: 6,
  viewCount: 142,
  isFeatured: true,
  author: _sampleAuthor,
  createdAt: DateTime(2026, 10, 18, 14, 30),
  updatedAt: DateTime(2026, 10, 18, 14, 30),
  lastActivityAt: DateTime(2026, 10, 18, 15, 10),
);

final _sampleNotices = [
  for (final (id, author, title, content) in const [
    (9003, '校园摄影社', '今天傍晚，一起去拍晚霞', '下午五点半在钟楼下集合，带手机就可以。想学构图的同学也欢迎来玩。'),
    (9004, '运动搭子', '周末有人一起打羽毛球吗？', '体育馆订了两块场地，还差两位同学，初学者也欢迎。'),
  ])
    Post(
      id: id,
      title: title,
      content: content,
      boardId: 1,
      authorId: id,
      postType: 'study',
      likeCount: 16,
      replyCount: 5,
      viewCount: 83,
      author: User(
          id: id,
          studentId: '',
          nickname: author,
          createdAt: DateTime(2026, 9, 1)),
      createdAt: DateTime(2026, 10, 18, 10),
      updatedAt: DateTime(2026, 10, 18, 10),
      lastActivityAt: DateTime(2026, 10, 18, 10),
    ),
];

final Post _sampleMarketPost = Post(
  id: 9002,
  title: '出九成新教材《高等数学》上下册含习题解析',
  content: '无缺页少许工整笔记，文体馆门口或二食堂自提。',
  boardId: 2,
  authorId: 1001,
  postType: 'sell',
  price: 22.0,
  marketTags: const ['可小刀', '当面交易'],
  author: _sampleAuthor,
  createdAt: DateTime(2026, 10, 18, 12, 0),
  updatedAt: DateTime(2026, 10, 18, 12, 0),
  lastActivityAt: DateTime(2026, 10, 18, 12, 0),
);

/// 工坊上半屏实时组件预览舞台：复用正式页面共享组件与假数据，不发起任何网络请求。
class ThemeWorkshopSampleStage extends StatefulWidget {
  const ThemeWorkshopSampleStage({
    super.key,
    required this.appearance,
    required this.brightness,
    required this.assetResolver,
    required this.page,
    required this.sampleState,
    this.showDialogOverlay = false,
    this.onFocusTarget,
    this.onTabSelected,
    this.playback,
    this.paused = false,
    this.frameMs,
  });

  final ThemeAppearance appearance;
  final Brightness brightness;
  final ThemeAssetProviderResolver assetResolver;
  final WorkshopSamplePage page;
  final WorkshopSampleState sampleState;
  final bool showDialogOverlay;
  final ValueChanged<WorkshopFocusTarget>? onFocusTarget;
  final ValueChanged<WorkshopSamplePage>? onTabSelected;
  final ThemePlayback? playback;
  final bool paused;
  final int? frameMs;

  @override
  State<ThemeWorkshopSampleStage> createState() =>
      _ThemeWorkshopSampleStageState();
}

class _ThemeWorkshopSampleStageState extends State<ThemeWorkshopSampleStage> {
  static const _topBarHeight = 42.0;
  static const _statusBarHeight = 36.0;
  static const _headerHeight = 54.0;
  final ValueNotifier<double> _navVisual = ValueNotifier<double>(0);
  ScrollController _scroll = ScrollController(keepScrollOffset: false);

  @override
  void didUpdateWidget(ThemeWorkshopSampleStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.page != widget.page) {
      // 切页的同一帧旧视图尚未卸载，不能让两个预览共用一个滚动位置。
      _scroll.dispose();
      _scroll = ScrollController(keepScrollOffset: false);
    }
  }

  @override
  void dispose() {
    _navVisual.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String _wallpaperSlotFor(WorkshopSamplePage page) => switch (page) {
        WorkshopSamplePage.home => 'home',
        WorkshopSamplePage.schedule => 'schedule',
        WorkshopSamplePage.me => 'me',
        WorkshopSamplePage.settings ||
        WorkshopSamplePage.userHome ||
        WorkshopSamplePage.toolbox =>
          'secondary',
        _ => 'global',
      };

  @override
  Widget build(BuildContext context) {
    final mode = widget.brightness == Brightness.dark ? 'dark' : 'light';
    final theme = widget.appearance.buildTheme(widget.brightness);
    final walls =
        widget.appearance.group(ThemeGroup.wallpapers)?[mode] as Map?;
    final preferredSlot = _wallpaperSlotFor(widget.page);
    final wallpaper =
        (walls?[preferredSlot] ?? walls?['global']) as Map<String, dynamic>?;

    final matGroup = widget.appearance.group(ThemeGroup.material);
    final modeMat = (matGroup != null && matGroup['legacy'] != true)
        ? matGroup[mode] as Map?
        : null;
    final frostMap = modeMat?['frostedGlass'] as Map?;
    final frostStrength = frostMap?['enabled'] == true
        ? ((frostMap?['strength'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0)
        : 0.0;
    final cardOpacity = glassCardOpacity(
        (modeMat?['componentOpacity'] as num? ?? 1.0)
            .toDouble()
            .clamp(kMinCardOpacity, 1.0),
        frostStrength);

    final navigation = widget.appearance.group(ThemeGroup.navigation);
    final navImages = themeNavigationImages(
      navigation,
      imageProvider: (p) => widget.assetResolver(p) ?? AssetImage(p),
    );
    final originalIcons = navigation?['iconTint'] == 'original';
    final heroSlot = switch (widget.page) {
      WorkshopSamplePage.home => 'home',
      WorkshopSamplePage.campus => 'campus',
      WorkshopSamplePage.me => 'me',
      _ => null,
    };
    void selectTab(int index) {
      widget.onTabSelected?.call(WorkshopSamplePage.values[index]);
      widget.onFocusTarget?.call(WorkshopFocusTarget.icons);
    }
    final navTab = switch (widget.page) {
      WorkshopSamplePage.market => 1,
      WorkshopSamplePage.schedule => 2,
      WorkshopSamplePage.campus => 3,
      WorkshopSamplePage.me => 4,
      _ => 0,
    };
    _navVisual.value = navTab.toDouble();

    return ThemeMotionScene(
        playback: widget.playback,
        paused: widget.paused || widget.showDialogOverlay,
        frameMs: widget.frameMs,
        child: ThemePresentationOverride(
          appearance: widget.appearance,
          brightnessOverride: widget.brightness,
          assetResolver: widget.assetResolver,
          heroSlot: heroSlot,
          child: Theme(
            data: theme,
            child: Builder(
              builder: (stageCtx) {
                final tokens = AppThemeTokens.of(stageCtx);
                final shape = AppShape.of(stageCtx);
                final hero = heroSlot == null
                    ? null
                    : ThemeHeaderResolved.of(stageCtx, heroSlot);
                final immersive = hero?.hasDecoration == true;
                final home = widget.page == WorkshopSamplePage.home;
                // 图只垫在顶栏和页头信息后面，与正式页面一样不额外占高度。
                const heroContent = _topBarHeight + 8 + _headerHeight;
                final ambientPage = preferredSlot == 'secondary'
                    ? preferredSlot
                    : widget.page.name;
                final showBottomNav = const {
                  WorkshopSamplePage.home,
                  WorkshopSamplePage.market,
                  WorkshopSamplePage.schedule,
                  WorkshopSamplePage.campus,
                  WorkshopSamplePage.me,
                }.contains(widget.page);

            return ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.background,
                  border: Border.all(color: tokens.divider),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: ThemedWallpaperLayer(
                        settings: wallpaper,
                        backdrop: walls?['backdrop'] as Map<String, dynamic>?,
                        imageProvider: wallpaper == null
                            ? null
                            : widget.assetResolver(
                                (MediaQuery.orientationOf(stageCtx) == Orientation.landscape
                                    ? wallpaper['landscape'] ?? wallpaper['portrait']
                                    : wallpaper['portrait']) as String,
                              ),
                      ),
                    ),
                    // 首页与正式页面相同：实色底，图固定在顶栏后面并向下渐隐。
                    if (home) Positioned.fill(child: ColoredBox(color: tokens.card)),
                    if (immersive && home)
                      Positioned.fill(
                        child: LayoutBuilder(
                          builder: (context, constraints) => ListenableBuilder(
                            listenable: _scroll,
                            child: ThemeHomeHero(
                              width: constraints.maxWidth,
                              barHeight: _homeBarHeight(context),
                              color: tokens.card,
                              tail: true,
                            ),
                            builder: (context, art) => Opacity(
                              opacity: 1 - _scrolledPast(64),
                              child: art,
                            ),
                          ),
                        ),
                      ),
                    if (immersive && !home)
                      Positioned.fill(
                        child: ListenableBuilder(
                          listenable: _scroll,
                          builder: (context, _) {
                            final offset = _scroll.hasClients
                                ? math.max(0.0, _scroll.offset)
                                : 0.0;
                            return LayoutBuilder(builder: (context, constraints) {
                              final heroHeight = ThemeHeroLayer.heightFor(
                                  constraints.maxWidth, heroContent);
                              return Stack(children: [
                                Positioned(
                                  top: MediaQuery.disableAnimationsOf(context)
                                      ? 0
                                      : -offset / 2,
                                  left: 0,
                                  right: 0,
                                  height: heroHeight,
                                  child: Opacity(
                                    opacity: ThemeHeroLayer.scrollOpacity(
                                        offset, heroHeight),
                                    child: ThemeHeroArt(
                                      slot: heroSlot!,
                                      resolved: hero!,
                                      height: heroHeight,
                                      contentHeight: heroContent,
                                    ),
                                  ),
                                ),
                              ]);
                            });
                          },
                        ),
                      ),
                    Positioned.fill(child: ThemeAmbientLayer(
                      effect: walls?['ambient'] as Map?, page: ambientPage,
                    )),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!home) _buildTopAppBar(stageCtx, tokens, immersive: immersive),
                        Expanded(
                          child: SingleChildScrollView(
                            key: ValueKey(widget.page),
                            controller: _scroll,
                            padding: home ? EdgeInsets.zero : const EdgeInsets.fromLTRB(12, 8, 12, 12),
                            child: widget.sampleState !=
                                    WorkshopSampleState.normal
                                ? Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      if (home) SizedBox(height: _homeBarHeight(stageCtx)),
                                      _buildNonNormalState(
                                    stageCtx,
                                    tokens,
                                    shape,
                                    cardOpacity,
                                    frostStrength,
                                      ),
                                    ],
                                  )
                                : _buildPageBody(
                                    stageCtx,
                                    tokens,
                                    shape,
                                    cardOpacity,
                                    frostStrength,
                                  ),
                          ),
                        ),
                        if (showBottomNav)
                          GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onTap: () => widget.onFocusTarget
                                ?.call(WorkshopFocusTarget.icons),
                            child: navigation?['style'] == 'liquid_glass'
                                ? SizedBox(
                                    height: 84,
                                    child: LiquidBottomNav(
                                      currentIndex: navTab,
                                      visualIndexListenable: _navVisual,
                                      onTap: selectTab,
                                      themeImages: navImages,
                                      originalIcons: originalIcons,
                                      shaderEnabled: false,
                                    ),
                                  )
                                : FloatingBottomNav(
                                    currentIndex: navTab,
                                    onTap: selectTab,
                                    docked: navigation?['style'] == 'normal',
                                    themeImages: navImages,
                                    originalIcons: originalIcons,
                                  ),
                          ),
                      ],
                    ),
                    if (home)
                      Positioned(left: 0, top: 0, right: 0,
                        child: _homeToolbar(tokens, immersive)),
                    if (home)
                      Positioned(
                        right: 20,
                        bottom: 94,
                        child: ThemeOrnamented(
                          slot: 'fab',
                          child: SizedBox.square(dimension: 52, child: FloatingActionButton(
                            heroTag: null,
                            onPressed: () => widget.onFocusTarget
                                ?.call(WorkshopFocusTarget.icons),
                            shape: const CircleBorder(),
                            backgroundColor: tokens.primaryFill,
                            foregroundColor: tokens.onPrimaryFill,
                            child: const Icon(Icons.add_rounded),
                          ),
                          ),
                        ),
                      ),
                    if (widget.showDialogOverlay)
                      Positioned.fill(
                        child: ColoredBox(
                          color: Colors.black.withValues(alpha: 0.32),
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: AppAlertDialog(
                                title: const Text('确认操作样例'),
                                content: const Text(
                                  '弹窗表面使用 surfaceElevated，内部控件不套用卡片几何描边覆盖。',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () {},
                                    child: const Text('取消'),
                                  ),
                                  FilledButton(
                                    onPressed: () {},
                                    child: const Text('确认'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ));
  }

  /// 预览没有系统状态栏，套图时留出这段高度，图和文字的相对位置才与手机一致。
  double _homeBarHeight(BuildContext context) =>
      HomeFeedToolbar.height +
      (ThemeHeaderResolved.of(context, 'home').hasDecoration
          ? _statusBarHeight
          : 0);

  double _scrolledPast(double distance) => _scroll.hasClients
      ? (_scroll.offset / distance).clamp(0.0, 1.0)
      : 0.0;

  Widget _homeToolbar(AppThemeTokens tokens, bool immersive) {
    void edit() => widget.onFocusTarget?.call(
        immersive ? WorkshopFocusTarget.layoutHome : WorkshopFocusTarget.icons);
    return ColoredBox(
      key: const ValueKey('workshop-preview-top-bar'),
      color: tokens.card,
      child: Stack(
        children: [
          if (immersive)
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, constraints) => ThemeHomeHero(
                  width: constraints.maxWidth,
                  barHeight: _homeBarHeight(context),
                  color: tokens.card,
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.only(top: immersive ? _statusBarHeight : 0),
            child: HomeFeedToolbar(
              visualIndex: const AlwaysStoppedAnimation(1),
              selectedMode: kFeedModes[kDefaultFeedModeIndex].key,
              onSelected: (_) => edit(),
              onMenu: edit,
              onSearch: edit,
              onNotifications: edit,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopAppBar(BuildContext context, AppThemeTokens tokens,
      {required bool immersive}) {
    return Container(
      key: const ValueKey('workshop-preview-top-bar'),
      height: _topBarHeight,
      alignment: Alignment.center,
      decoration: immersive ? null : BoxDecoration(
        color: tokens.appBarBackground,
        border: Border(bottom: BorderSide(color: tokens.divider)),
      ),
      child: Text(widget.page.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: tokens.appBarForeground)),
    );
  }

  Widget _buildNonNormalState(
    BuildContext context,
    AppThemeTokens tokens,
    AppShape shape,
    double cardOpacity,
    double frostStrength,
  ) {
    final (icon, title, subtitle, buttonLabel) = switch (widget.sampleState) {
      WorkshopSampleState.loading => (
          Icons.hourglass_top_rounded,
          '正在加载${widget.page.label}内容…',
          '正在获取最新内容',
          null,
        ),
      WorkshopSampleState.empty => (
          Icons.inbox_outlined,
          '暂无${widget.page.label}数据',
          '这里还没有内容，稍后再来看看',
          '刷新看看',
        ),
      WorkshopSampleState.error => (
          Icons.cloud_off_rounded,
          '网络连接失败',
          '无法读取当前页面内容，请检查网络后重试',
          '重试',
        ),
      WorkshopSampleState.permission => (
          Icons.lock_outline_rounded,
          '请先完成教务认证',
          '完成认证后即可查看该页面',
          '前往授权',
        ),
      WorkshopSampleState.normal => (Icons.check, '', '', null),
    };

    return _wrapPreviewCard(
      context: context,
      tokens: tokens,
      shape: shape,
      opacity: cardOpacity,
      frostStrength: frostStrength,
      onTap: () => widget.onFocusTarget?.call(WorkshopFocusTarget.material),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.sampleState == WorkshopSampleState.loading)
            const ThemeStateArt(
              loading: true,
              size: 96,
              fallback: SizedBox.square(
                dimension: 28,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
            )
          else
            ThemeStateArt(
              enabled: widget.sampleState == WorkshopSampleState.empty ||
                  widget.sampleState == WorkshopSampleState.error,
              error: widget.sampleState == WorkshopSampleState.error,
              size: 96,
              fallback: Icon(icon, size: 36, color: tokens.primary),
            ),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: tokens.textSecondary),
          ),
          if (buttonLabel != null) ...[
            const SizedBox(height: 12),
            FilledButton.tonal(
              style: AppThemeTokens.of(context).tonalButton,
              onPressed: () {},
              child: Text(buttonLabel),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPageBody(
    BuildContext context,
    AppThemeTokens tokens,
    AppShape shape,
    double cardOpacity,
    double frostStrength,
  ) {
    switch (widget.page) {
      case WorkshopSamplePage.home:
        return FeedSharedSurface(
            child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GestureDetector(
              key: const ValueKey('workshop-preview-header-home'),
              behavior: HitTestBehavior.opaque,
              onTap: () =>
                  widget.onFocusTarget?.call(WorkshopFocusTarget.layoutHome),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const HomeThemedHeaderBanner(feedModeLabel: '综合'),
                  SizedBox(height: _homeBarHeight(context)),
                ],
              ),
            ),
            GestureDetector(
              key: const ValueKey('workshop-preview-post-card'),
              behavior: HitTestBehavior.opaque,
              onTap: () =>
                  widget.onFocusTarget?.call(WorkshopFocusTarget.material),
              child: _samplePostCard(_sampleFeedPost),
            ),
            for (final post in _sampleNotices) _samplePostCard(post),
            const SizedBox(height: 88),
          ],
        ));
      case WorkshopSamplePage.market:
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onFocusTarget?.call(WorkshopFocusTarget.material),
          child: IgnorePointer(
            child: MarketPostCard(post: _sampleMarketPost),
          ),
        );
      case WorkshopSamplePage.schedule:
        final palette = ThemeWidgetPalette.paletteFromAppearance(
          widget.appearance,
          widget.brightness,
        );
        final todayFill = tokens.timetableToday.a == 0
            ? tokens.primaryContainer
            : Color.alphaBlend(tokens.timetableToday, tokens.background);
        final todayText =
            ThemeContrast.ratio(tokens.onPrimaryContainer, todayFill) >= 4.5
                ? tokens.onPrimaryContainer
                : ThemeContrast.ratio(Colors.white, todayFill) >= 4.5
                    ? Colors.white
                    : Colors.black;
        const sampleCourses = [
          ('高等数学 A', '主教 302'),
          ('大学物理实验', '实验楼 B204'),
          ('数据结构', '信息楼 408'),
          ('程序设计实践', '机房 C105'),
          ('线性代数', '主教 108'),
          ('英语听说', '外语楼 201'),
        ];
        return _wrapPreviewCard(
          cardKey: const ValueKey('workshop-preview-schedule-grid'),
          context: context,
          tokens: tokens,
          shape: shape,
          opacity: cardOpacity,
          frostStrength: frostStrength,
          padding: const EdgeInsets.all(10),
          onTap: () => widget.onFocusTarget?.call(WorkshopFocusTarget.courses),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  for (var d = 0; d < 3; d++)
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        decoration: BoxDecoration(
                          color: d == 1 ? todayFill : Colors.transparent,
                          borderRadius: BorderRadius.circular(shape.sm),
                        ),
                        child: Text(
                          const ['周一', '周二（今天）', '周三'][d],
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight:
                                d == 1 ? FontWeight.w700 : FontWeight.w500,
                            color: d == 1 ? todayText : tokens.textPrimary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < sampleCourses.length; i++)
                    Builder(
                      builder: (_) {
                        final rawColor = palette.coursePalette[
                            i % palette.coursePalette.length];
                        final blockBg = Color.alphaBlend(
                          rawColor.withValues(alpha: 0.45),
                          tokens.background,
                        );
                        return Container(
                          width: 102,
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: blockBg,
                            borderRadius: BorderRadius.circular(shape.sm),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                sampleCourses[i].$1,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.courseCardText,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                sampleCourses[i].$2,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: tokens.courseCardText,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                ],
              ),
            ],
          ),
        );
      case WorkshopSamplePage.campus:
        void campusAction() =>
            widget.onFocusTarget?.call(WorkshopFocusTarget.icons);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GestureDetector(
              key: const ValueKey('workshop-preview-header-campus'),
              behavior: HitTestBehavior.opaque,
              onTap: () =>
                  widget.onFocusTarget?.call(WorkshopFocusTarget.layoutCampus),
              child: CampusHeader(
                semester: '2026—2027学年 · 第一学期',
                date: DateTime(2026, 10, 18),
              ),
            ),
            const SizedBox(height: 10),
            CampusServiceGrid(
              onEduTap: campusAction,
              onCanteenTap: campusAction,
              onRateTap: campusAction,
              onTeamTap: campusAction,
              onCatsTap: campusAction,
              onMapTap: campusAction,
              onCalendarTap: campusAction,
              onCompetitionTap: campusAction,
              onToolboxTap: campusAction,
              onDormDevicesTap:
                  AppPlatforms.current.isAndroid || AppPlatforms.current.isIOS
                      ? campusAction
                      : null,
            ),
            const SizedBox(height: 16),
            ThemeOrnamented(
              slot: 'campusNotice',
              child: _wrapPreviewCard(
                context: context,
                tokens: tokens,
                shape: shape,
                opacity: cardOpacity,
                frostStrength: frostStrength,
                onTap: campusAction,
                child: const Text('校园资讯 · 图书馆开放时间调整'),
              ),
            ),
          ],
        );
      case WorkshopSamplePage.userHome:
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 106,
                alignment: Alignment.bottomLeft,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(shape.lg),
                  gradient: const LinearGradient(
                      colors: [Color(0xff496c83), Color(0xff7899ae)]),
                ),
                child: const CircleAvatar(
                    child: Icon(Icons.person_outline_rounded)),
              ),
              const SizedBox(height: 12),
              _buildMeCard(tokens, shape, compact: true),
              const SizedBox(height: 10),
              IgnorePointer(
                  child: PostCard(
                      post: _sampleFeedPost, disableAuthorNavigation: true)),
            ]);
      case WorkshopSamplePage.me:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GestureDetector(
              key: const ValueKey('workshop-preview-header-me'),
              behavior: HitTestBehavior.opaque,
              onTap: () =>
                  widget.onFocusTarget?.call(WorkshopFocusTarget.layoutMe),
              child: ThemeHeaderFrame(
                slot: 'me',
                defaultBuilder: (_) =>
                    _buildMeCard(tokens, shape, compact: false, flat: true),
                standardInfoBuilder: (_, __) =>
                    _buildMeCard(tokens, shape, compact: false),
                compactInfoBuilder: (_, __) =>
                    _buildMeCard(tokens, shape, compact: true),
              ),
            ),
            const SizedBox(height: 10),
            _wrapPreviewCard(
              context: context,
              tokens: tokens,
              shape: shape,
              opacity: cardOpacity,
              frostStrength: frostStrength,
              onTap: () =>
                  widget.onFocusTarget?.call(WorkshopFocusTarget.material),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  for (final stat in const [
                    ('18', '内容'),
                    ('64', '获赞'),
                    ('12', '关注'),
                  ])
                    Column(
                      children: [
                        Text(
                          stat.$1,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                            color: tokens.textPrimary,
                          ),
                        ),
                        Text(
                          stat.$2,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        );
      case WorkshopSamplePage.settings:
        return SettingsSection(
          title: '设置样例',
          children: [
            SettingsTile(
              title: '界面与主题设置',
              subtitle: '语义颜色与圆角自动同步到所有设置分组卡片',
              onTap: () =>
                  widget.onFocusTarget?.call(WorkshopFocusTarget.colors),
            ),
            SettingsTile(
              title: '消息通知提醒',
              subtitle: '课程与考试提醒处于开启状态',
              onTap: () {},
            ),
          ],
        );
      case WorkshopSamplePage.toolbox:
        return CampusServiceGroup([
          for (final entry in const [
            (AppArt.exam, '考试', 'exam'),
            (AppArt.erke, '二课分', 'erke'),
            (AppArt.fitness, '体测', 'fitness'),
            (AppArt.papers, '试卷库', 'papers'),
            (AppArt.contest, '竞赛', 'contest'),
            (AppArt.lottery, '抽奖', 'lottery'),
            (AppArt.game, '云原神', 'cloudGame'),
            (AppArt.emoji, '表情', 'emoji'),
          ])
            CampusServiceItem(
                title: entry.$2,
                art: entry.$1,
                themeKey: entry.$3,
                onTap: () =>
                    widget.onFocusTarget?.call(WorkshopFocusTarget.icons)),
        ]);
    }
  }

  Widget _samplePostCard(Post post) => IgnorePointer(
        child: ThemeOrnamented(
            slot: 'postCard',
            inset: 36,
            child: PostCard(post: post, disableAuthorNavigation: true)),
      );

  Widget _buildMeCard(
    AppThemeTokens tokens,
    AppShape shape, {
    required bool compact,
    bool flat = false,
  }) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: flat ? 4 : 14,
        vertical: flat ? 3 : (compact ? 8 : 12),
      ),
      decoration: flat ? null : BoxDecoration(
        color: tokens.card,
        borderRadius: BorderRadius.circular(shape.lg),
        border: Border.all(color: tokens.cardBorder),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: compact ? 18 : 24,
            backgroundColor: tokens.primaryContainer,
            child: Icon(Icons.person, color: tokens.onPrimaryContainer),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '沈理创作者',
                  style: TextStyle(
                    fontSize: compact ? 14.5 : 17,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
                Text(
                  '信息科学与工程学院 · Lv.4',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _wrapPreviewCard({
    Key? cardKey,
    required BuildContext context,
    required AppThemeTokens tokens,
    required AppShape shape,
    required double opacity,
    required double frostStrength,
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(14),
    VoidCallback? onTap,
  }) {
    final cardStyle = ThemeCardStyleSpec.resolve(context);
    final radius = BorderRadius.circular(shape.md);
    final shadows = cardStyle?.resolveBoxShadows(
      widget.brightness == Brightness.dark,
    );
    final border = cardStyle?.resolveBoxBorder(tokens.cardBorder) ??
        Border.all(color: tokens.cardBorder);
    final surface = cardStyle?.tinted == true
        ? Color.lerp(tokens.card, tokens.primaryContainer, 0.32)!
        : tokens.card;

    return GestureDetector(
      key: cardKey ?? const ValueKey('workshop-preview-card'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        decoration: (shadows != null && shadows.isNotEmpty)
            ? BoxDecoration(borderRadius: radius, boxShadow: shadows)
            : null,
        child: ClipRRect(
          borderRadius: radius,
          child: OpacitySafeBackdropFilter(
            enabled: frostStrength > 0,
            filter: glassBlurFilter(24 * frostStrength,
                dark: Theme.of(context).brightness == Brightness.dark),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: surface.withValues(alpha: opacity),
                borderRadius: radius,
                border: border == const Border() ? null : border,
              ),
              child: Padding(
                padding: padding,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 导出用的 360×780 离屏渲染卡片（pixelRatio 3.0 生成 1080×2340 PNG）。
class ThemeWorkshopExportStage extends StatelessWidget {
  static Future<(Uint8List, Uint8List)> capture(
    BuildContext context,
    ThemeAppearance appearance,
    ThemeAssetProviderResolver assetResolver,
  ) async {
    final overlay = Overlay.of(context);
    final lightKey = GlobalKey();
    final darkKey = GlobalKey();
    final entry = OverlayEntry(
      builder: (_) => Positioned(
        left: -4000,
        top: -4000,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RepaintBoundary(
              key: lightKey,
              child: ThemeWorkshopExportStage(
                appearance: appearance,
                brightness: Brightness.light,
                assetResolver: assetResolver,
              ),
            ),
            RepaintBoundary(
              key: darkKey,
              child: ThemeWorkshopExportStage(
                appearance: appearance,
                brightness: Brightness.dark,
                assetResolver: assetResolver,
              ),
            ),
          ],
        ),
      ),
    );
    overlay.insert(entry);
    try {
      await prepareImages([lightKey, darkKey]);
      Future<Uint8List> grab(GlobalKey key) async {
        final boundary =
            key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 3.0);
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        return byteData!.buffer.asUint8List();
      }

      return (await grab(lightKey), await grab(darkKey));
    } finally {
      entry.remove();
    }
  }

  static Future<void> prepareImages(List<GlobalKey> keys) async {
      await WidgetsBinding.instance.endOfFrame;
      final images = <Future<void>>[];
      void collect(Element element) {
        final widget = element.widget;
        if (widget is Image) {
          images.add(precacheImage(widget.image, element));
        }
        element.visitChildren(collect);
      }
      for (final key in keys) {
        (key.currentContext! as Element).visitChildren(collect);
      }
      await Future.wait(images);
      await WidgetsBinding.instance.endOfFrame;
  }

  const ThemeWorkshopExportStage({
    super.key,
    required this.appearance,
    required this.brightness,
    required this.assetResolver,
  });

  final ThemeAppearance appearance;
  final Brightness brightness;
  final ThemeAssetProviderResolver assetResolver;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 360,
      height: 780,
      child: MediaQuery(
        data: const MediaQueryData(
          size: Size(360, 780),
          devicePixelRatio: 3.0,
          disableAnimations: true,
        ),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Material(
            type: MaterialType.transparency,
            child: ThemeWorkshopSampleStage(
              appearance: appearance,
              brightness: brightness,
              assetResolver: assetResolver,
              page: WorkshopSamplePage.home,
              sampleState: WorkshopSampleState.normal,
            ),
          ),
        ),
      ),
    );
  }
}

/// 工坊“小部件”只读预览：按契约 3.1 同时展示亮色与暗色下的课表和考试桌面小部件效果。
class ThemeWorkshopWidgetPreviewPanel extends StatelessWidget {
  const ThemeWorkshopWidgetPreviewPanel({
    super.key,
    required this.appearance,
  });

  final ThemeAppearance appearance;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '小部件选择“跟随 App 主题”时，系统按明暗模式自动切换以下两套配色与课程色板：',
          style: TextStyle(fontSize: 12.5),
        ),
        const SizedBox(height: 12),
        for (final brightness in Brightness.values) ...[
          Text(
            brightness == Brightness.light ? '浅色桌面小部件预览' : '深色桌面小部件预览',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          _buildBrightnessPair(brightness),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _buildBrightnessPair(Brightness brightness) {
    final mode = brightness == Brightness.dark ? 'dark' : 'light';
    final matGroup = appearance.group(ThemeGroup.material);
    final frostEnabled = (matGroup != null && matGroup['legacy'] != true) &&
        ((matGroup[mode] as Map?)?['frostedGlass'] as Map?)?['enabled'] == true;
    final palette = ThemeWidgetPalette.paletteFromAppearance(
      appearance,
      brightness,
    );
    final mapped = ThemeWidgetPalette.variantFromPalette(
      palette,
      frostedGlass: frostEnabled,
    );
    final bg = palette.card.withAlpha(
      frostEnabled ? ThemeWidgetPalette.frostedAlphaByte : 0xFF,
    );

    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        Container(
          width: 220,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: palette.divider),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '今日课表',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: palette.textPrimary,
                    ),
                  ),
                  Text(
                    '第8周',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: palette.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              for (var i = 0; i < 2; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    decoration: BoxDecoration(
                      color: palette.coursePalette[
                              i % palette.coursePalette.length]
                          .withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 3,
                          height: 22,
                          decoration: BoxDecoration(
                            color: palette.coursePalette[
                                i % palette.coursePalette.length],
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            i == 0 ? '08:00 高等数学 A' : '10:05 数据结构',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: palette.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Text(
                'BG ${mapped['background']} · Accent ${mapped['accent']}',
                style: TextStyle(fontSize: 9.5, color: palette.textTertiary),
              ),
            ],
          ),
        ),
        Container(
          width: 180,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: palette.divider),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '考试倒计时',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: palette.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '高等数学期末',
                style: TextStyle(
                  fontSize: 12,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '还有 14 天',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: palette.primary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
