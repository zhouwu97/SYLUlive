import 'package:shenliyuan/utils/app_feedback.dart';
import '../widgets/app_page_background.dart';
import '../theme/app_theme_style.dart';
import '../theme/app_theme_tokens.dart';
import '../widgets/app_card.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:provider/provider.dart';

import '../models/post.dart';
import '../providers/auth_provider.dart';
import '../providers/post_provider.dart';
import '../providers/theme_provider.dart';
import '../services/app_resume_coordinator.dart';
import '../theme/app_motion.dart';
import '../utils/responsive_util.dart';
import '../utils/app_navigator.dart';
import '../widgets/app_action_popup_menu.dart';
import '../widgets/app_bottom_sheet.dart';
import '../widgets/app_choice_chip.dart';
import '../widgets/glass_capsule.dart';
import '../widgets/market_post_card.dart';
import '../widgets/publish_fab.dart';
import '../widgets/adaptive_detail_layout.dart';
import '../utils/app_navigation.dart';
import 'create_post_screen.dart';
import '../theme/app_haptics.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';

abstract final class AppLayout {
  static const double floatingNavHeight = 64;
  static const double floatingNavBottomMargin = 12;
  static const double listBottomPadding =
      floatingNavHeight + floatingNavBottomMargin + 16;
}

final class _MarketTokens {
  static Color cardBg(BuildContext context) => AppThemeTokens.of(context).card;

  static Color accent(BuildContext context, bool isDark) =>
      AppThemeTokens.of(context).primary;

  static Color onAccent(BuildContext context) =>
      AppThemeTokens.of(context).onPrimaryFill;

  static Color accentLabel(BuildContext context, bool isDark) =>
      AppThemeTokens.of(context).onPrimaryContainer;

  static Color accentSoft(BuildContext context, bool isDark) =>
      AppThemeTokens.of(context).primaryContainer;

  static Color borderColor(BuildContext context) =>
      AppThemeTokens.of(context).cardBorder;

  static Color titleColor(BuildContext context) =>
      AppThemeTokens.of(context).textPrimary;

  static Color subColor(BuildContext context) =>
      AppThemeTokens.of(context).textSecondary;

  static const double cardRadius = 20;
}

class MarketScreen extends StatefulWidget {
  final List<String>? onlyPostTypes;
  final String? titleOverride;

  const MarketScreen({super.key, this.onlyPostTypes, this.titleOverride});

  @override
  State<MarketScreen> createState() => _MarketScreenState();
}

class _MarketScreenState extends State<MarketScreen> {
  final _detailNavigationKey = GlobalKey<AdaptiveDetailLayoutState>();
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  Timer? _searchDebounce;
  String _sortType = 'time';
  String _searchQuery = '';
  bool _isSearching = false;
  bool _searchOpen = false;
  final _fabVisible = ValueNotifier(true);
  List<Post> _searchResults = [];
  String _typeFilter = 'all';

  /// 交易方式，对应发布时选的标签；null 为不限。
  String? _tradeTag;
  int _searchGeneration = 0;
  int? _accountSessionEpoch;
  VoidCallback? _unregisterResumeRefresh;

  static const _marketPostTypes = ['sell', 'buy', 'lost', 'found', 'proxy'];
  static const _tradeOptions = [
    (null, '不限'),
    ('自提', '自提'),
    ('可送宿舍楼下', '可送宿舍'),
  ];

  List<MapEntry<String, String>> get _visibleCategoryOptions => [
        const MapEntry('all', '全部'),
        for (final type in _allowedTypes) MapEntry(type, _typeLabel(type)),
      ];

  List<String> get _allowedTypes =>
      widget.onlyPostTypes == null || widget.onlyPostTypes!.isEmpty
          ? _marketPostTypes
          : widget.onlyPostTypes!;

  bool _isMarketListingVisible(Post post) {
    // 已完成的出售、求购、寻物、招领和办事记录只保留在详情/个人记录中，
    // 这里同步过滤缓存和状态更新瞬间的旧数据，避免完成后仍占用公共集市。
    return post.status != 'sold' &&
        post.status != 'closed' &&
        !post.isMarketExpired;
  }

  String? get _selectedServerType => _typeFilter == 'all' ? null : _typeFilter;

  String get _defaultPublishTypeForCurrentView {
    if (_typeFilter != 'all' && _allowedTypes.contains(_typeFilter)) {
      return _typeFilter;
    }
    if (_allowedTypes.contains('sell')) return 'sell';
    return _allowedTypes.first;
  }

  String _publishLabel(String type) {
    switch (type) {
      case 'buy':
        return '发布求购';
      case 'lost':
        return '发布失物';
      case 'found':
        return '发布招领';
      case 'proxy':
        return '发布办事';
      case 'sell':
      default:
        return '发布商品';
    }
  }

  String _emptyTitle() {
    if (_searchQuery.isNotEmpty || _tradeTag != null) return '没有找到匹配内容';
    if (_typeFilter != 'all') return '还没有${_typeLabel(_typeFilter)}';
    return '还没有商品';
  }

  String _emptySubtitle() {
    if (_searchQuery.isNotEmpty) return '换个关键词试试';
    if (_tradeTag != null) return '换个交易方式试试';
    if (_typeFilter != 'all') return '发布第一条${_typeLabel(_typeFilter)}信息';
    return '发布第一条闲置、求购或办事信息';
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _unregisterResumeRefresh =
        AppResumeCoordinator.instance.registerVisibleRefresh(
      _refreshCurrent,
      isVisible: () => currentHomeTabIndex.value == 1,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<PostProvider>().loadPosts(
            boardId: 2,
            type: _selectedServerType,
            sort: _sortType,
          );
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final epoch = context.watch<AuthProvider>().accountSessionEpoch;
    if (_accountSessionEpoch != null && _accountSessionEpoch != epoch) {
      _searchGeneration++;
      _searchDebounce?.cancel();
      _searchController.clear();
      _searchOpen = false;
      _searchQuery = '';
      _searchResults = [];
      _isSearching = false;
    }
    _accountSessionEpoch = epoch;
  }

  @override
  void dispose() {
    _unregisterResumeRefresh?.call();
    _searchDebounce?.cancel();
    _scrollController.dispose();
    _fabVisible.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients ||
        _searchQuery.isNotEmpty ||
        _isSearching) {
      return;
    }
    if (_scrollController.position.extentAfter < 560) {
      final provider = context.read<PostProvider>();
      if (!provider.isLoadingFor(
            2,
            type: _selectedServerType,
            sort: _sortType,
          ) &&
          provider.hasMoreFor(
            2,
            type: _selectedServerType,
            sort: _sortType,
          )) {
        provider.loadPosts(
          boardId: 2,
          type: _selectedServerType,
          sort: _sortType,
        );
      }
    }
  }

  Future<void> _runSearch(String raw) async {
    final query = raw.trim();
    final generation = ++_searchGeneration;
    if (!mounted) return;
    final auth = context.read<AuthProvider>();
    final epoch = auth.accountSessionEpoch;

    if (query.isEmpty) {
      if (mounted) {
        setState(() {
          _searchQuery = '';
          _searchResults = [];
          _isSearching = false;
        });
      }
      // 清除搜索后回到当前类型的普通 feed；尤其要覆盖“搜索中切类型”
      // 这条此前未预加载类型专属 board 的路径。
      unawaited(_refreshCurrent());
      return;
    }

    if (mounted) {
      setState(() {
        _searchQuery = query;
        _isSearching = true;
      });
    }

    final results = await context.read<PostProvider>().searchPosts(
          boardId: 2,
          type: _typeFilter == 'all' ? null : _typeFilter,
          sort: _sortType,
          query: query,
          limit: 100,
        );

    if (!mounted ||
        generation != _searchGeneration ||
        _searchQuery != query ||
        auth.accountSessionEpoch != epoch) {
      return;
    }

    if (mounted) {
      setState(() {
        _searchResults = results
            .where((post) => _allowedTypes.contains(post.postType))
            .toList();
        _isSearching = false;
      });
    }
  }

  void _onSearchChanged(String value) {
    setState(() {});
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 260), () {
      _runSearch(value);
    });
  }

  Future<void> _refreshCurrent() async {
    await context.read<PostProvider>().refresh(
          boardId: 2,
          type: _selectedServerType,
          sort: _sortType,
        );
    await _loadAllForTradeTag();
    if (_searchQuery.isNotEmpty) {
      await _runSearch(_searchQuery);
    }
  }

  /// 服务端不支持按交易方式查询，选中后把当前分类取完再在本地筛。
  Future<void> _loadAllForTradeTag() async {
    final tag = _tradeTag;
    if (tag == null || !mounted) return;
    final type = _selectedServerType;
    final sort = _sortType;
    final provider = context.read<PostProvider>();
    while (mounted &&
        _tradeTag == tag &&
        _selectedServerType == type &&
        _sortType == sort) {
      if (!provider.hasMoreFor(2, type: type, sort: sort) ||
          provider.errorFor(2, type: type, sort: sort) != null) {
        return;
      }
      await provider.loadPosts(boardId: 2, type: type, sort: sort);
    }
  }

  void _showFilterSheet() {
    var type = _typeFilter;
    var tag = _tradeTag;
    showAppModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final tokens = AppThemeTokens.of(sheetContext);
          Widget group(String title, List<Widget> chips) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style:
                          TextStyle(fontSize: 13, color: tokens.textSecondary)),
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 8, children: chips),
                  const SizedBox(height: 18),
                ],
              );
          void apply(String nextType, String? nextTag) {
            Navigator.pop(sheetContext);
            if (nextType == _typeFilter && nextTag == _tradeTag) return;
            setState(() {
              _typeFilter = nextType;
              _tradeTag = nextTag;
            });
            unawaited(_refreshCurrent());
          }

          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('筛选',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: tokens.textPrimary)),
                  const SizedBox(height: 14),
                  group('类型', [
                    for (final entry in _visibleCategoryOptions)
                      AppChoiceChip(
                        label: Text(entry.value),
                        selected: type == entry.key,
                        backgroundColor: tokens.surfaceMuted,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onSelected: (_) =>
                            setSheetState(() => type = entry.key),
                      ),
                  ]),
                  group('交易方式', [
                    for (final (value, label) in _tradeOptions)
                      AppChoiceChip(
                        label: Text(label),
                        selected: tag == value,
                        backgroundColor: tokens.surfaceMuted,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onSelected: (_) => setSheetState(() => tag = value),
                      ),
                  ]),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                            shape: const StadiumBorder(),
                            backgroundColor: tokens.surfaceMuted,
                            foregroundColor: tokens.textPrimary,
                          ),
                          onPressed: () => apply('all', null),
                          child: const Text('清空'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                            shape: const StadiumBorder(),
                          ),
                          onPressed: () => apply(type, tag),
                          child: const Text('查看结果'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _changeSort(String sort) async {
    if (mounted) {
      setState(() {
        _sortType = sort;
        _isSearching = true;
      });
    }
    await _refreshCurrent();
    if (mounted) {
      setState(() {
        _isSearching = false;
      });
    }
  }

  String _typeLabel(String value) {
    switch (value) {
      case 'sell':
        return '出售';
      case 'buy':
        return '求购';
      case 'proxy':
        return '办事';
      case 'lost':
        return '寻物';
      case 'found':
        return '招领';
      case 'all':
      default:
        return '全部';
    }
  }

  void _changeTypeFilter(String value) {
    if (_typeFilter == value) return;
    AppHaptics.tick();
    setState(() {
      _typeFilter = value;
    });
    // 先准备当前类型的普通 feed；若仍在搜索，refreshCurrent 会在其后
    // 重新提交同一关键词，保证清除搜索后不会落入未加载的空 board。
    unawaited(_refreshCurrent());
  }

  List<Post> _applyLocalTypeFilter(List<Post> posts) {
    return posts.where((post) {
      final statusVisible = _isMarketListingVisible(post);
      final typeAllowed = _allowedTypes.contains(post.postType);
      final typeMatched = _typeFilter == 'all' || post.postType == _typeFilter;
      final tradeMatched =
          _tradeTag == null || post.marketTags.contains(_tradeTag);
      return statusVisible && typeAllowed && typeMatched && tradeMatched;
    }).toList();
  }

  List<Post> _buildMarketPosts(List<Post> allPosts) {
    return _applyLocalTypeFilter(allPosts);
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    return ValueListenableBuilder<int>(
      valueListenable: currentHomeTabIndex,
      builder: (context, currentTab, _) => AdaptiveDetailLayout(
        key: _detailNavigationKey,
        navigationScope: (
          auth.user?.id,
          auth.accountSessionEpoch,
          auth.user?.role,
        ),
        isActive: currentTab == 1 && TickerMode.valuesOf(context).enabled,
        paneKeyPrefix: 'market',
        emptyDetail: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.storefront_outlined,
                  size: 80,
                  color: Theme.of(context)
                      .colorScheme
                      .onSurface
                      .withValues(alpha: .2)),
              const SizedBox(height: 16),
              Text('选择左侧商品查看详情',
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ],
          ),
        ),
        master: Builder(builder: _buildMarketPage),
      ),
    );
  }

  Widget _buildMarketPage(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final themeProvider = context.watch<ThemeProvider>();

    return Scaffold(
      // 壁纸沿用外层绘制，简洁模式使用当前主题底色。
      backgroundColor: AppPageBackground.color(
          context, AppThemeTokens.of(context).background),
      appBar: null,
      floatingActionButton: ResponsiveUtil.useSideNavigation(context)
          ? null
          : Padding(
              // 底栏浮在内容上，按钮让开它的高度。
              padding:
                  EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
              child: PublishFab(
                visible: _fabVisible,
                tooltip: '发布',
                onPressed: () =>
                    _openMarketPublish(_defaultPublishTypeForCurrentView),
              ),
            ),
      body: Consumer<PostProvider>(
        builder: (context, postProvider, child) {
          final allPosts = postProvider.postsFor(
            2,
            type: _selectedServerType,
            sort: _sortType,
          );
          final marketPosts = _buildMarketPosts(
            _searchQuery.isNotEmpty ? _searchResults : allPosts,
          );
          final isLoading = postProvider.isLoadingFor(
            2,
            type: _selectedServerType,
            sort: _sortType,
          );
          final hasLoaded = postProvider.hasLoadedFor(
            2,
            type: _selectedServerType,
            sort: _sortType,
          );
          final feedError = postProvider.errorFor(
            2,
            type: _selectedServerType,
            sort: _sortType,
          );

          if (isLoading && allPosts.isEmpty && !hasLoaded) {
            return const Center(child: CircularProgressIndicator());
          }

          final initialError =
              _searchQuery.isEmpty && allPosts.isEmpty && feedError != null;

          return Column(
            children: [
              PhotoHeaderBackdrop(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                      16, MediaQuery.paddingOf(context).top + 8, 16, 10),
                  child: _searchOpen
                      ? _buildSearchBar()
                      : _buildHeader(
                          themeProvider,
                          total: _searchQuery.isEmpty &&
                                  marketPosts.isNotEmpty &&
                                  !postProvider.hasMoreFor(
                                    2,
                                    type: _selectedServerType,
                                    sort: _sortType,
                                  )
                              ? marketPosts.length
                              : null,
                        ),
                ),
              ),
              Expanded(
                child: NotificationListener<UserScrollNotification>(
                  onNotification: (notification) =>
                      PublishFab.handleScroll(_fabVisible, notification),
                  child: AppRefreshIndicator(
                    onRefresh: _refreshCurrent,
                    child: CustomScrollView(
                      controller: _scrollController,
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      slivers: [
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(0, 0, 0, 12),
                          sliver: SliverList(
                            delegate: SliverChildListDelegate([
                              _buildCategoryRow(),
                              if (_searchQuery.isEmpty &&
                                  feedError != null &&
                                  allPosts.isNotEmpty)
                                _buildStaleErrorBanner(
                                  isDark,
                                  feedError,
                                ),
                            ]),
                          ),
                        ),
                        if (_isSearching)
                          const SliverFillRemaining(
                            child: Center(child: CircularProgressIndicator()),
                          )
                        else if (initialError)
                          SliverToBoxAdapter(
                            child: _buildInitialErrorState(
                              isDark,
                              feedError,
                            ),
                          )
                        else if (marketPosts.isEmpty)
                          SliverToBoxAdapter(
                            child: _buildEmptyState(isDark),
                          )
                        else if (themeProvider.marketIsListView)
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                                12,
                                0,
                                12,
                                marketPosts.length <= 2
                                    ? 12.0
                                    : AppLayout.listBottomPadding),
                            sliver: SliverList(
                              delegate: SliverChildBuilderDelegate(
                                (context, index) =>
                                    _buildMarketCard(marketPosts[index], false),
                                childCount: marketPosts.length,
                              ),
                            ),
                          )
                        else
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                                12,
                                0,
                                12,
                                marketPosts.length <= 2
                                    ? 12.0
                                    : AppLayout.listBottomPadding),
                            sliver: SliverLayoutBuilder(
                              builder: (context, constraints) =>
                                  SliverMasonryGrid.count(
                                crossAxisCount: ResponsiveUtil.gridColumnCount(
                                  constraints.crossAxisExtent,
                                  spacing: 10,
                                ),
                                mainAxisSpacing: 10,
                                crossAxisSpacing: 10,
                                childCount: marketPosts.length,
                                itemBuilder: (context, index) =>
                                    _buildMarketCard(marketPosts[index], true),
                              ),
                            ),
                          ),
                        if (_searchQuery.isEmpty &&
                            !_isSearching &&
                            marketPosts.isNotEmpty &&
                            (isLoading || feedError != null))
                          SliverToBoxAdapter(
                            child: _buildPaginationFooter(
                              isDark,
                              isLoading: isLoading,
                              error: feedError,
                            ),
                          ),
                        if (!_isSearching &&
                            _searchQuery.isEmpty &&
                            marketPosts.isNotEmpty &&
                            marketPosts.length <= 2)
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(
                                16, 0, 16, AppLayout.listBottomPadding),
                            sliver: SliverToBoxAdapter(
                                child: _buildSparseGuidance(isDark)),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openMarketPublish(String defaultPostType) async {
    final authProvider = context.read<AuthProvider>();
    if (!authProvider.isLoggedIn) {
      AppFeedback.info('请先登录', context: context);
      Navigator.pushNamed(context, '/login');
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CreatePostScreen(
          boardId: 2,
          defaultPostType: defaultPostType,
          allowedPostTypes: widget.onlyPostTypes,
        ),
      ),
    );
    if (mounted) {
      await _refreshCurrent();
    }
  }

  Widget _buildSparseGuidance(bool isDark) {
    final showBuy = _allowedTypes.contains('buy');
    final showProxy = _allowedTypes.contains('proxy');
    if (!showBuy && !showProxy) return const SizedBox.shrink();
    return AppCardSurface(
      followCardOpacity: false,
      applyCardStyle: true,
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      decoration: BoxDecoration(
        color: _MarketTokens.cardBg(context),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _MarketTokens.borderColor(context)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '还没找到想要的？',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: _MarketTokens.titleColor(context),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '发布求购或办事，让同学主动联系你',
                style: TextStyle(
                  fontSize: 11,
                  color: _MarketTokens.subColor(context),
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (showBuy)
                _buildGuidanceChip(
                    '发布求购', isDark, () => _openMarketPublish('buy')),
              if (showProxy)
                _buildGuidanceChip(
                    '发布办事', isDark, () => _openMarketPublish('proxy')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildGuidanceChip(
    String label,
    bool isDark,
    VoidCallback onTap,
  ) {
    return Material(
      color: _MarketTokens.accentSoft(context, isDark),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: _MarketTokens.accentLabel(context, isDark),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeProvider themeProvider, {required int? total}) {
    final tokens = AppThemeTokens.of(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                total == null ? '二手、求购、招领和办事' : '$total 条在架',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: tokens.textSecondary),
              ),
              Text(
                widget.titleOverride ?? '集市',
                style: AppThemeStyle.of(context).title(TextStyle(
                  fontSize: 28,
                  height: 1.25,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                )),
              ),
            ],
          ),
        ),
        GlassCapsule(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              GlassCapsuleButton(
                tooltip: '搜索',
                icon: const Icon(Icons.search_rounded, size: 23),
                onPressed: () => setState(() => _searchOpen = true),
              ),
              SizedBox.square(
                dimension: 44,
                child: AppActionPopupMenu(
                  tooltip: '排序',
                  icon: const Icon(Icons.swap_vert_rounded, size: 23),
                  onSelected: (value) {
                    if (value == 'grid' || value == 'list') {
                      themeProvider.setMarketIsListView(value == 'list');
                    } else if (value != _sortType) {
                      _changeSort(value);
                    }
                  },
                  entries: [
                    for (final (value, label, icon) in const [
                      ('time', '最新发布', Icons.schedule_rounded),
                      ('price', '价格从低到高', Icons.north_rounded),
                      ('price_desc', '价格从高到低', Icons.south_rounded),
                      ('score', '综合排序', Icons.auto_awesome_rounded),
                    ])
                      AppPopupAction(
                        value: value,
                        label: label,
                        icon: icon,
                        selected: value == _sortType,
                      ),
                    const Divider(),
                    AppPopupAction(
                      value: 'grid',
                      label: '双列看图',
                      icon: Icons.grid_view_rounded,
                      selected: !themeProvider.marketIsListView,
                    ),
                    AppPopupAction(
                      value: 'list',
                      label: '列表',
                      icon: Icons.view_list_rounded,
                      selected: themeProvider.marketIsListView,
                    ),
                  ],
                ),
              ),
              GlassCapsuleButton(
                tooltip: '筛选',
                icon: Icon(
                  Icons.tune_rounded,
                  size: 22,
                  color: _tradeTag == null ? null : tokens.primary,
                ),
                onPressed: _showFilterSheet,
              ),
              // 宽屏没有悬浮按钮，发布放进顶栏。
              if (ResponsiveUtil.useSideNavigation(context))
                GlassCapsuleButton(
                  tooltip: '发布',
                  icon:
                      Icon(Icons.add_rounded, size: 25, color: tokens.primary),
                  onPressed: () =>
                      _openMarketPublish(_defaultPublishTypeForCurrentView),
                ),
            ],
          ),
        ),
      ],
    );
  }

  void _closeSearch() {
    setState(() => _searchOpen = false);
    if (_searchController.text.isEmpty && _searchQuery.isEmpty) return;
    _searchDebounce?.cancel();
    _searchController.clear();
    _runSearch('');
  }

  Widget _buildSearchBar() {
    final tokens = AppThemeTokens.of(context);
    return SizedBox(
      height: 54,
      child: Row(
        children: [
          Expanded(
            child: GlassCapsule(
              child: TextField(
                controller: _searchController,
                autofocus: true,
                textAlignVertical: TextAlignVertical.center,
                onChanged: _onSearchChanged,
                onSubmitted: _runSearch,
                textInputAction: TextInputAction.search,
                style: TextStyle(fontSize: 15, color: tokens.textPrimary),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  isDense: true,
                  filled: false,
                  contentPadding: EdgeInsets.zero,
                  hintText: '搜索商品、用户或关键词',
                  hintStyle:
                      TextStyle(fontSize: 15, color: tokens.textSecondary),
                  prefixIcon: Icon(Icons.search_rounded,
                      size: 21, color: tokens.textSecondary),
                  prefixIconConstraints:
                      const BoxConstraints(minWidth: 42, minHeight: 44),
                  suffixIconConstraints:
                      const BoxConstraints(minWidth: 44, minHeight: 44),
                  suffixIcon: _searchController.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除',
                          icon: const Icon(Icons.close_rounded, size: 18),
                          color: tokens.textSecondary,
                          onPressed: () {
                            _searchController.clear();
                            _runSearch('');
                          },
                        ),
                ),
              ),
            ),
          ),
          TextButton(
            onPressed: _closeSearch,
            child: const Text('取消', style: TextStyle(fontSize: 16)),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryRow() {
    final tokens = AppThemeTokens.of(context);
    return SizedBox(
      height: 36,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        scrollDirection: Axis.horizontal,
        itemCount: _visibleCategoryOptions.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final entry = _visibleCategoryOptions[index];
          final selected = _typeFilter == entry.key;
          return Semantics(
            button: true,
            selected: selected,
            child: GestureDetector(
              onTap: () => _changeTypeFilter(entry.key),
              child: TweenAnimationBuilder<Color?>(
                duration: AppMotion.duration(context, AppMotion.fast),
                tween: ColorTween(
                    end: selected ? tokens.textPrimary : tokens.card),
                builder: (context, color, child) => AppCardSurface(
                  padding: const EdgeInsets.symmetric(horizontal: 15),
                  alignment: Alignment.center,
                  followCardOpacity: !selected,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: child,
                ),
                child: Text(
                  entry.value,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                    color: selected ? tokens.background : tokens.textPrimary,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildMarketCard(Post post, [bool inGrid = false]) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 0),
      child: MarketPostCard(
        post: post,
        compact: inGrid,
        onAuthorTap: (userId) => AppNavigation.openUserHome<void>(
          context,
          userId: userId,
          openRoute: _detailNavigationKey.currentState!.open,
        ),
        onTap: () => AppNavigation.openPostDetail<void>(
          context,
          post: post,
          isMarket: true,
          openRoute: _detailNavigationKey.currentState!.open,
        ),
      ),
    );
  }

  Widget _buildInitialErrorState(bool isDark, String error) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 48, 16, 0),
      child: AppCardSurface(
        followCardOpacity: false,
        applyCardStyle: true,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        decoration: BoxDecoration(
          color: _MarketTokens.cardBg(context),
          borderRadius: BorderRadius.circular(_MarketTokens.cardRadius),
          border: Border.all(color: _MarketTokens.borderColor(context)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.cloud_off_rounded,
              size: 40,
              color: AppThemeTokens.of(context).textSecondary,
            ),
            const SizedBox(height: 12),
            Text(
              '集市加载失败',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: _MarketTokens.titleColor(context),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              error,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: _MarketTokens.subColor(context),
              ),
            ),
            const SizedBox(height: 20),
            OutlinedButton.icon(
              onPressed: () => context.read<PostProvider>().refresh(
                    boardId: 2,
                    type: _selectedServerType,
                    sort: _sortType,
                  ),
              icon: const Icon(Icons.refresh),
              label: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStaleErrorBanner(bool isDark, String error) {
    return AppCardSurface(
      followCardOpacity: false,
      themeArt: false,
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isDark
            ? Color.alphaBlend(
                AppThemeTokens.of(context).warning.withValues(alpha: 0.12),
                _MarketTokens.cardBg(context))
            : const Color(0xFFFFF4E5), // theme: fixed 刷新失败警告色
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark
              ? AppThemeTokens.of(context).warning.withValues(alpha: 0.25)
              : const Color(0xFFF5C27A), // theme: fixed 刷新失败警告色
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline,
              size: 18, color: AppThemeTokens.of(context).warning),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '刷新失败，仍显示上次内容：$error',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: isDark
                    ? Colors.orange[100]
                    : AppThemeTokens.of(context).warning,
              ),
            ),
          ),
          TextButton(
            onPressed: () => context.read<PostProvider>().refresh(
                  boardId: 2,
                  type: _selectedServerType,
                  sort: _sortType,
                ),
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }

  Widget _buildPaginationFooter(
    bool isDark, {
    required bool isLoading,
    required String? error,
  }) {
    if (isLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (error == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      child: Center(
        child: FilledButton.tonalIcon(
          style: AppThemeTokens.of(context).tonalButton,
          onPressed: () => context.read<PostProvider>().loadPosts(
                boardId: 2,
                type: _selectedServerType,
                sort: _sortType,
              ),
          icon: const Icon(Icons.refresh, size: 18),
          label: const Text('加载更多失败，点击重试'),
        ),
      ),
    );
  }

  Widget _buildEmptyState(bool isDark) {
    final title = _emptyTitle();
    final subtitle = _emptySubtitle();
    final defaultType = _defaultPublishTypeForCurrentView;
    final accent = _MarketTokens.accent(context, isDark);
    final isNoResults = title.contains('没有找到');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 48, 16, 0),
      child: AppCardSurface(
        followCardOpacity: false,
        applyCardStyle: true,
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 36),
        decoration: BoxDecoration(
          color: _MarketTokens.cardBg(context),
          borderRadius: BorderRadius.circular(_MarketTokens.cardRadius),
          border: Border.all(color: _MarketTokens.borderColor(context)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ThemeStateArt(
              size: 120,
              fallback: Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: _MarketTokens.accentSoft(context, isDark),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.inventory_2_outlined,
                  size: 34,
                  color: accent.withValues(alpha: 0.8),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              title,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: _MarketTokens.titleColor(context),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: _MarketTokens.subColor(context),
                height: 1.4,
              ),
            ),
            if (!isNoResults) ...[
              const SizedBox(height: 24),
              SizedBox(
                width: 200,
                height: 44,
                child: ElevatedButton.icon(
                  onPressed: () => _openMarketPublish(defaultType),
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(
                    _publishLabel(defaultType),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppThemeTokens.of(context).primaryFill,
                    foregroundColor: _MarketTokens.onAccent(context),
                    elevation: 0,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
