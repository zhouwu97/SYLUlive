import '../features/competition/competition_repository.dart';
import '../theme/app_theme_tokens.dart';
import 'package:shenliyuan/widgets/app_dialog.dart';
import 'package:shenliyuan/widgets/app_glass_button_style.dart';
import '../widgets/app_card.dart';
import 'package:flutter/material.dart';
import '../widgets/ai_bot_identity.dart';
import 'package:shenliyuan/utils/post_image_cache.dart';
import 'package:provider/provider.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:dio/dio.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_cropper/image_cropper.dart';
import '../widgets/app_page_background.dart';
import '../widgets/global_background_wrapper.dart';
import '../widgets/adaptive_detail_layout.dart';
import '../providers/auth_provider.dart';
import '../services/publish_session_scope.dart';
import '../providers/theme_provider.dart';
import '../config/api_constants.dart';
import '../config/private_chat_policy.dart';
import '../models/user.dart';
import '../models/post.dart';
import '../providers/social_provider.dart';
import '../providers/post_provider.dart';
import '../widgets/community_post_card.dart';
import '../widgets/poll/poll_post_card.dart';
import '../widgets/market_post_card.dart';
import '../widgets/cached_avatar.dart';
import 'social_list_screen.dart';
import 'image_viewer_screen.dart';
import 'chat_detail_screen.dart';
import 'competition/competition_award_screen.dart';

import '../widgets/level_progress_pill.dart';
import '../utils/app_navigation.dart';
import '../features/theme_pack/theme_store_repository.dart';
import '../features/theme_pack/theme_store_screen.dart';

class UserHomeScreen extends StatefulWidget {
  final int? userId;
  final BaseCacheManager? backgroundCacheManager;
  final VoidCallback? onBack;

  const UserHomeScreen(
      {super.key, this.userId, this.backgroundCacheManager, this.onBack});

  @override
  State<UserHomeScreen> createState() => _UserHomeScreenState();
}

class _UserHomeScreenState extends State<UserHomeScreen>
    with SingleTickerProviderStateMixin {
  final _detailNavigationKey = GlobalKey<AdaptiveDetailLayoutState>();
  late TabController _tabController;
  final ScrollController _scrollController = ScrollController();
  User? _user;
  List<Post> _posts = [];
  List<Post> _marketPosts = [];
  List<ThemeCatalogItem> _publishedThemes = [];
  int _marketTotal = 0;
  int _marketSoldCount = 0;
  int _currentTabIndex = 0;
  bool _isLoading = true;
  String? _errorMessage;
  int _accountSessionEpoch = -1;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (!mounted) return;
      if (_currentTabIndex != _tabController.index) {
        setState(() => _currentTabIndex = _tabController.index);
      }
    });
    if (widget.userId == null) {
      _user = context.read<AuthProvider>().user;
    }
  }

  int _loadGeneration = 0;
  bool _postsLoading = false;
  String? _postsError;
  bool _marketLoading = false;
  String? _marketError;

  Future<void> _loadData() async {
    final generation = ++_loadGeneration;
    final auth = context.read<AuthProvider>();
    final targetId = widget.userId ?? auth.user?.id;
    if (targetId == null) return;

    if (mounted) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
        _postsLoading = true;
        _postsError = null;
        _marketLoading = true;
        _marketError = null;
      });
    }

    await Future.wait([
      _loadProfilePartition(generation, targetId),
      _loadPostsPartition(generation, targetId),
      _loadMarketPartition(generation, targetId),
      _loadThemesPartition(generation, targetId),
    ]);

    if (mounted && generation == _loadGeneration) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _loadProfilePartition(int generation, int targetId) async {
    final auth = context.read<AuthProvider>();
    final requestEpoch = auth.accountSessionEpoch;
    final requestViewerId = auth.user?.id;
    final isSelf = targetId == auth.user?.id;

    try {
      User? loadedUser;
      if (isSelf) {
        await auth.refreshUser();
        loadedUser = auth.user;
      } else {
        loadedUser =
            await context.read<SocialProvider>().getUserProfile(targetId);
      }
      if (!mounted ||
          generation != _loadGeneration ||
          auth.accountSessionEpoch != requestEpoch ||
          auth.user?.id != requestViewerId) {
        return;
      }
      setState(() {
        _user = loadedUser;
        // 资料分区有结果后即可解除整页空壳门禁，帖子/商品继续独立加载。
        _isLoading = false;
      });
    } catch (e) {
      if (mounted &&
          generation == _loadGeneration &&
          auth.accountSessionEpoch == requestEpoch &&
          auth.user?.id == requestViewerId) {
        setState(() {
          _isLoading = false;
          if (_user == null) _errorMessage = '加载用户信息失败';
        });
      }
    }
  }

  Future<void> _loadPostsPartition(int generation, int targetId) async {
    final auth = context.read<AuthProvider>();
    final requestEpoch = auth.accountSessionEpoch;
    final requestViewerId = auth.user?.id;

    try {
      final posts = await context.read<SocialProvider>().getUserPosts(targetId);
      if (!mounted ||
          generation != _loadGeneration ||
          auth.accountSessionEpoch != requestEpoch ||
          auth.user?.id != requestViewerId) {
        return;
      }
      setState(() {
        _posts = posts.where((post) => !_isMarketPost(post)).toList();
        _postsLoading = false;
        _postsError = null;
      });
    } catch (e) {
      if (mounted &&
          generation == _loadGeneration &&
          auth.accountSessionEpoch == requestEpoch &&
          auth.user?.id == requestViewerId) {
        setState(() {
          _postsLoading = false;
          _postsError = '动态加载失败';
        });
      }
    }
  }

  Future<void> _loadMarketPartition(int generation, int targetId) async {
    final auth = context.read<AuthProvider>();
    final requestEpoch = auth.accountSessionEpoch;
    final requestViewerId = auth.user?.id;

    try {
      final marketResult =
          await context.read<SocialProvider>().getUserMarketPosts(targetId);
      if (!mounted ||
          generation != _loadGeneration ||
          auth.accountSessionEpoch != requestEpoch ||
          auth.user?.id != requestViewerId) {
        return;
      }
      setState(() {
        _marketPosts = marketResult.items;
        _marketTotal = marketResult.total;
        _marketSoldCount = marketResult.sold;
        _marketLoading = false;
        _marketError = null;
      });
    } catch (e) {
      if (mounted &&
          generation == _loadGeneration &&
          auth.accountSessionEpoch == requestEpoch &&
          auth.user?.id == requestViewerId) {
        setState(() {
          _marketLoading = false;
          _marketError = '商品加载失败';
        });
      }
    }
  }

  Future<void> _loadThemesPartition(int generation, int targetId) async {
    final auth = context.read<AuthProvider>();
    final requestEpoch = auth.accountSessionEpoch;
    final requestViewerId = auth.user?.id;
    try {
      final items =
          await ThemeStoreRepository(auth.dio).listUserThemes(targetId);
      if (!mounted ||
          generation != _loadGeneration ||
          auth.accountSessionEpoch != requestEpoch ||
          auth.user?.id != requestViewerId) {
        return;
      }
      setState(() => _publishedThemes = items);
    } catch (_) {
      // 主题商城离线或关闭时不阻断个人主页展示。
    }
  }

  Future<void> _refreshPostsSilently(int generation) async {
    final auth = context.read<AuthProvider>();
    final requestEpoch = auth.accountSessionEpoch;
    final requestViewerId = auth.user?.id;
    final targetId = widget.userId ?? auth.user?.id;
    if (targetId == null) return;
    try {
      final posts = await context.read<SocialProvider>().getUserPosts(targetId);
      if (!mounted ||
          generation != _loadGeneration ||
          auth.accountSessionEpoch != requestEpoch ||
          auth.user?.id != requestViewerId) {
        return;
      }
      setState(() {
        _posts = posts.where((post) => !_isMarketPost(post)).toList();
        _postsError = null;
      });
    } catch (_) {}
  }

  Future<void> _refreshMarketSilently(int generation) async {
    final auth = context.read<AuthProvider>();
    final requestEpoch = auth.accountSessionEpoch;
    final requestViewerId = auth.user?.id;
    final targetId = widget.userId ?? auth.user?.id;
    if (targetId == null) return;
    try {
      final marketResult =
          await context.read<SocialProvider>().getUserMarketPosts(targetId);
      if (!mounted ||
          generation != _loadGeneration ||
          auth.accountSessionEpoch != requestEpoch ||
          auth.user?.id != requestViewerId) {
        return;
      }
      setState(() {
        _marketPosts = marketResult.items;
        _marketTotal = marketResult.total;
        _marketSoldCount = marketResult.sold;
        _marketError = null;
      });
    } catch (_) {}
  }

  void _onProfileSaved() {
    if (!mounted) return;
    setState(() {
      _user = context.read<AuthProvider>().user;
    });
  }

  bool _isMarketPost(Post post) {
    return post.boardId == 2 ||
        post.postType == 'market' ||
        post.postType == 'sell' ||
        post.postType == 'buy' ||
        post.postType == 'service' ||
        post.marketTags.isNotEmpty;
  }

  /// 当前主页用户的 id，作为详情页作者跳转的来源锚点。
  int? get _profileUserId {
    return _user?.id ?? widget.userId ?? context.read<AuthProvider>().user?.id;
  }

  /// 从个人主页统一打开帖子/商品详情。
  ///
  /// 进入详情后点头像的行为由来源决定：
  /// - 点到当前主页用户自己：maybePop 返回来源主页，避免 UserHome(A)->Detail(A)->UserHome(A) 套娃。
  /// - 点到其他用户：pushReplacement 进入对方主页，栈深度不增长，返回时回到来源主页。
  Future<void> _openProfilePostDetail(
    Post post, {
    bool isMarket = false,
  }) async {
    final currentGen = _loadGeneration;
    await AppNavigation.openPostDetail(
      context,
      post: post,
      isMarket: isMarket,
      sourceUserId: _profileUserId,
      openRoute: _openPage,
    );

    if (mounted) {
      if (isMarket) {
        await _refreshMarketSilently(currentGen);
      } else {
        await _refreshPostsSilently(currentGen);
      }
    }
  }

  String get _marketTabText {
    if (_currentTabIndex == 1) {
      return '售出 $_marketSoldCount单';
    }
    return '商品 $_marketTotal';
  }

  @override
  void dispose() {
    _tabController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    // 已有局部路由时沿用它，避免在同一详情栏叠出两套返回拦截。
    if (SharedPageBackground.of(context) &&
        Navigator.of(context) != Navigator.of(context, rootNavigator: true)) {
      return AppPageBackground(builder: _buildPageWithBackground);
    }
    return AppPageBackground(
      builder: (context) => AdaptiveDetailLayout(
        key: _detailNavigationKey,
        navigationScope: (
          auth.user?.id,
          auth.accountSessionEpoch,
          auth.user?.role,
          widget.userId,
        ),
        isActive: TickerMode.valuesOf(context).enabled &&
            (ModalRoute.isCurrentOf(context) ?? true),
        embedded: SharedPageBackground.of(context),
        expandMasterWhenEmpty: true,
        paneKeyPrefix: 'user-home',
        master: Builder(builder: _buildPageWithBackground),
      ),
    );
  }

  Future<T?> _openPage<T extends Object?>(Route<T> route) =>
      _detailNavigationKey.currentState?.open(route) ??
      Navigator.of(context).push(route);

  Widget _buildPageWithBackground(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final authUser = context.watch<AuthProvider>().user;
    final auth = context.read<AuthProvider>();
    if (_accountSessionEpoch != auth.accountSessionEpoch) {
      _accountSessionEpoch = auth.accountSessionEpoch;
      _posts = [];
      _marketPosts = [];
      _publishedThemes = [];
      _marketTotal = 0;
      _marketSoldCount = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadData();
      });
    }
    final isSelfProfile =
        widget.userId == null || widget.userId == authUser?.id;
    final displayedUser = isSelfProfile ? authUser ?? _user : _user;

    if (displayedUser == null) {
      if (_isLoading) {
        return Scaffold(
          appBar: widget.onBack == null
              ? null
              : AppBar(leading: BackButton(onPressed: widget.onBack)),
          body: const Center(child: CircularProgressIndicator()),
        );
      }
      return Scaffold(
        appBar: AppBar(
            title: const Text('错误'),
            leading: widget.onBack == null
                ? null
                : BackButton(onPressed: widget.onBack)),
        body: Center(
            child:
                AppContentSurface.reading(child: Text(_errorMessage ?? '用户不存在或加载失败'))),
      );
    }

    final user = displayedUser;
    final isMe = isSelfProfile;

    final pageBackground = AppThemeTokens.of(context).background;

    // 标签栏和内容区共用的面板色
    final panelColor = AppThemeTokens.of(context).surface;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        if (width >= 820) {
          return _buildWideProfileLayout(
            context,
            user,
            isMe,
            isDark,
            pageBackground,
            panelColor,
            width,
          );
        }
        return _buildCompactProfileLayout(
          context,
          user,
          isMe,
          isDark,
          pageBackground,
          panelColor,
          width,
        );
      },
    );
  }

  Widget _buildWideProfileLayout(
    BuildContext context,
    User user,
    bool isMe,
    bool isDark,
    Color pageBackground,
    Color panelColor,
    double width,
  ) {
    final contentPadding = EdgeInsets.symmetric(
      horizontal: SharedPageBackground.of(context) ? 0 : 16,
      vertical: 16,
    );
    return Scaffold(
      backgroundColor: AppPageBackground.color(context, pageBackground),
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 左侧资料栏
          SizedBox(
            width: width >= 1000 ? 380 : 320,
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: Container(
                        color: panelColor,
                        child: Column(
                          children: [
                            // 顶部背景和资料堆叠
                            SizedBox(
                              height: 480,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  _buildProfileBackground(context, user),

                                  // 渐变遮罩
                                  const DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        stops: [0.0, 0.42, 1.0],
                                        colors: [
                                          Colors.transparent,
                                          Color(
                                              0x22000000), // theme: fixed 用户封面固定遮罩
                                          Color(
                                              0xDD000000), // theme: fixed 用户封面固定遮罩
                                        ],
                                      ),
                                    ),
                                  ),

                                  // 左上角返回
                                  Positioned(
                                    top: 12,
                                    left: 12,
                                    child: _buildCircleButton(
                                      icon: Icons.arrow_back,
                                      onTap: widget.onBack ??
                                          () => Navigator.maybePop(context),
                                    ),
                                  ),

                                  // 底部覆盖资料
                                  Positioned(
                                    left: 20,
                                    right: 20,
                                    bottom: 24,
                                    child: _buildProfileOverlay(
                                        context, user, isMe),
                                  ),
                                ],
                              ),
                            ),
                            if (_publishedThemes.isNotEmpty)
                              _buildPublishedThemesStrip(
                                context,
                                horizontalPadding: 16,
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

          // 右侧帖子区域
          Expanded(
            child: AppCardSurface(
              margin: const EdgeInsets.only(top: 16, right: 16, bottom: 16),
              decoration: BoxDecoration(
                color: panelColor,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Column(
                children: [
                  TabBar(
                    controller: _tabController,
                    indicatorSize: TabBarIndicatorSize.label,
                    indicatorWeight: 3,
                    indicatorColor: Theme.of(context).colorScheme.primary,
                    labelColor: Theme.of(context).colorScheme.primary,
                    unselectedLabelColor:
                        AppThemeTokens.of(context).textSecondary,
                    tabs: [
                      Tab(text: '帖子 ${_posts.length}'),
                      Tab(text: _marketTabText),
                    ],
                  ),
                  Expanded(
                    child: TabBarView(
                      controller: _tabController,
                      children: [
                        _buildPostsList(
                          padding: contentPadding,
                        ),
                        _buildMarketPostsList(
                          padding: contentPadding,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactProfileLayout(
    BuildContext context,
    User user,
    bool isMe,
    bool isDark,
    Color pageBackground,
    Color panelColor,
    double screenWidth,
  ) {
    final heroHeight = (screenWidth * 1.03).clamp(390.0, 480.0);
    final tabHeight =
        (MediaQuery.textScalerOf(context).scale(16) * 1.5 + 20)
            .clamp(46.0, double.infinity);
    // 分栏内的卡片与标签栏共用左右边界，个人封面仍按原来的方式展示。
    final horizontalInset = SharedPageBackground.of(context) ? 0.0 : 12.0;
    final contentPadding =
        EdgeInsets.fromLTRB(horizontalInset, 8, horizontalInset, 24);
    return Scaffold(
      backgroundColor: AppPageBackground.color(context, panelColor),
      body: RefreshIndicator(
        onRefresh: () async {
          await _loadData();
        },
        child: NestedScrollView(
          controller: _scrollController,
          headerSliverBuilder: (BuildContext context, bool innerBoxIsScrolled) {
            return <Widget>[
              SliverAppBar(
                expandedHeight: heroHeight,
                pinned: true,
                floating: false,
                elevation: 0,
                scrolledUnderElevation: 0,
                surfaceTintColor: Colors.transparent,
                backgroundColor: pageBackground,
                toolbarHeight: 0,
                automaticallyImplyLeading: false,
                flexibleSpace: FlexibleSpaceBar(
                  collapseMode: CollapseMode.parallax,
                  background: Builder(
                    builder: (context) {
                      final settings =
                          context.dependOnInheritedWidgetOfExactType<
                              FlexibleSpaceBarSettings>()!;
                      // 抵消 FlexibleSpaceBar 的 1/4 视差，仅固定图片与遮罩；
                      // 资料和按钮仍随原有折叠效果移动。
                      final backgroundOffset =
                          (settings.maxExtent - settings.currentExtent).clamp(
                                0.0,
                                settings.maxExtent - settings.minExtent,
                              ) /
                              4;
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          // 背景图
                          Transform.translate(
                            offset: Offset(0, backgroundOffset),
                            child: _buildProfileBackground(context, user),
                          ),

                          // 下部渐暗遮罩
                          Transform.translate(
                            offset: Offset(0, backgroundOffset),
                            child: const DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  stops: [0.0, 0.42, 1.0],
                                  colors: [
                                    Colors.transparent,
                                    Color(0x22000000), // theme: fixed 用户封面固定遮罩
                                    Color(0xDD000000), // theme: fixed 用户封面固定遮罩
                                  ],
                                ),
                              ),
                            ),
                          ),

                          // 顶部按钮行（返回 + 私信）
                          Positioned(
                            top: MediaQuery.of(context).padding.top + 8,
                            left: 12,
                            right: 12,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                _buildCircleButton(
                                  icon: Icons.arrow_back,
                                  onTap: widget.onBack ??
                                      () => Navigator.maybePop(context),
                                ),
                                if (!isMe && PrivateChatPolicy.enabled)
                                  _buildCircleButton(
                                    icon: Icons.mail_outline,
                                    onTap: () {
                                      _openPage(
                                        MaterialPageRoute(
                                          builder: (_) => ChatDetailScreen(
                                            targetUser: user,
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                              ],
                            ),
                          ),

                          // 所有资料覆盖在背景图下半部分
                          Positioned(
                            left: 20,
                            right: 20,
                            bottom: tabHeight + 18,
                            child: _buildProfileOverlay(context, user, isMe),
                          ),
                        ],
                      );
                    },
                  ),
                ),

                bottom: PreferredSize(
                  preferredSize: Size.fromHeight(tabHeight),
                  child: Builder(
                    builder: (context) {
                      final settings = context.dependOnInheritedWidgetOfExactType<
                          FlexibleSpaceBarSettings>()!;
                      final collapsed =
                          settings.currentExtent <= settings.minExtent + 1;
                      final tokens = AppThemeTokens.of(context);
                      return Material(
                        key: const ValueKey('user-home-compact-tabs'),
                        color: panelColor,
                        borderRadius: collapsed
                            ? BorderRadius.zero
                            : const BorderRadius.vertical(
                                top: Radius.circular(22),
                              ),
                        clipBehavior: Clip.antiAlias,
                        child: TabBar(
                          controller: _tabController,
                          dividerColor: Colors.transparent,
                          indicatorSize: TabBarIndicatorSize.tab,
                          indicatorWeight: 0,
                          indicatorPadding:
                              const EdgeInsets.fromLTRB(12, 6, 12, 6),
                          indicator: BoxDecoration(
                            color: tokens.primaryContainer,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          labelColor: tokens.onPrimaryContainer,
                          unselectedLabelColor: tokens.textSecondary,
                          labelStyle: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                          unselectedLabelStyle: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                          tabs: [
                            Tab(height: tabHeight, text: '帖子 ${_posts.length}'),
                            Tab(height: tabHeight, text: _marketTabText),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
              if (_publishedThemes.isNotEmpty)
                SliverToBoxAdapter(
                  child: _buildPublishedThemesStrip(
                    context,
                    horizontalPadding:
                        horizontalInset == 0 ? 12 : horizontalInset,
                  ),
                ),
            ];
          },
          body: Stack(
            fit: StackFit.expand,
            children: [
              if (_publishedThemes.isEmpty)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: 20,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            panelColor,
                            panelColor.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              TabBarView(
                controller: _tabController,
                children: [
                  _buildPostsList(padding: contentPadding),
                  _buildMarketPostsList(padding: contentPadding),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPostsList({required EdgeInsets padding}) {
    if (_postsLoading && _posts.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_postsError != null && _posts.isEmpty) {
      return Center(
        child: AppContentSurface.reading(
            child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_postsError!,
                style:
                    TextStyle(color: AppThemeTokens.of(context).textSecondary)),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () {
                final auth = context.read<AuthProvider>();
                final targetId = widget.userId ?? auth.user?.id;
                if (targetId != null) {
                  setState(() {
                    _postsLoading = true;
                    _postsError = null;
                  });
                  _loadPostsPartition(_loadGeneration, targetId);
                }
              },
              child: const Text('重试'),
            ),
          ],
        )),
      );
    }

    if (_posts.isEmpty) {
      return const Center(child: AppContentSurface.reading(child: Text('暂无帖子')));
    }

    return ListView.builder(
      addRepaintBoundaries: false,
      padding: padding,
      itemCount: _posts.length,
      itemBuilder: (context, index) {
        return CommunityPostCard(
          post: _posts[index],
          disableAuthorNavigation: true,
          pollVariant: PollCardVariant.profileCompact,
          onTap: () => _openProfilePostDetail(
            _posts[index],
            isMarket: false,
          ),
        );
      },
    );
  }

  Widget _buildMarketPostsList({required EdgeInsets padding}) {
    if (_marketLoading && _marketPosts.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_marketError != null && _marketPosts.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_marketError!,
                style:
                    TextStyle(color: AppThemeTokens.of(context).textSecondary)),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () {
                final auth = context.read<AuthProvider>();
                final targetId = widget.userId ?? auth.user?.id;
                if (targetId != null) {
                  setState(() {
                    _marketLoading = true;
                    _marketError = null;
                  });
                  _loadMarketPartition(_loadGeneration, targetId);
                }
              },
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }

    if (_marketPosts.isEmpty) {
      return const Center(child: AppContentSurface.reading(child: Text('暂无集市记录')));
    }

    return ListView.builder(
      addRepaintBoundaries: false,
      padding: padding,
      itemCount: _marketPosts.length,
      itemBuilder: (context, index) {
        final post = _marketPosts[index];
        return MarketPostCard(
          post: post,
          compact: false,
          onAuthorTap: (_) {},
          onTap: () => _openProfilePostDetail(post, isMarket: true),
        );
      },
    );
  }

  Widget _buildPublishedThemesStrip(
    BuildContext context, {
    required double horizontalPadding,
  }) {
    final tokens = AppThemeTokens.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.fromLTRB(horizontalPadding, 12, horizontalPadding, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.palette_outlined,
                size: 16,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Text(
                '主题作品 ${_publishedThemes.length}',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 124,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _publishedThemes.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, index) {
                final item = _publishedThemes[index];
                final previewPath = isDark
                    ? (item.previewDark.isNotEmpty
                        ? item.previewDark
                        : item.previewLight)
                    : (item.previewLight.isNotEmpty
                        ? item.previewLight
                        : item.previewDark);
                return SizedBox(
                  width: 96,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      _openPage(
                        MaterialPageRoute<void>(
                          builder: (_) => ThemeDetailScreen(
                            familyId: item.familyId,
                            initialItem: item,
                          ),
                        ),
                      );
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: previewPath.isNotEmpty
                                ? Image.network(
                                    ApiConstants.fullUrl(previewPath),
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => ColoredBox(
                                      color: tokens.surfaceMuted,
                                      child: const Icon(
                                        Icons.palette_outlined,
                                        size: 20,
                                      ),
                                    ),
                                  )
                                : ColoredBox(
                                    color: tokens.surfaceMuted,
                                    child: const Icon(
                                      Icons.palette_outlined,
                                      size: 20,
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // ============ 顶部圆形按钮 ============

  Widget _buildCircleButton({
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        decoration: const BoxDecoration(
          color: Colors.black26,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, color: Colors.white, size: 20),
      ),
    );
  }

  // ============ 主页背景图（单层原图，cover 裁切，无模糊）============

  Widget _buildProfileBackground(BuildContext context, User user) {
    if (user.background.isEmpty) {
      return Image.asset(
        'assets/images/morenbeijing.jpeg',
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
      );
    }

    final originalUrl = ApiConstants.fullUrl(user.background);
    final previewUrl = user.backgroundPreviewUrl.isNotEmpty
        ? ApiConstants.fullUrl(user.backgroundPreviewUrl)
        : originalUrl;
    final imageWidth = (MediaQuery.sizeOf(context).width *
            MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(200, 1920);

    Widget buildImage(String imageUrl, {bool allowOriginalFallback = false}) {
      return CachedNetworkImage(
        imageUrl: imageUrl,
        cacheManager: widget.backgroundCacheManager ?? PostImageCache.manager,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        memCacheWidth: imageWidth,
        alignment: Alignment.center,
        placeholder: (_, __) => Container(
          color: AppThemeTokens.of(context).surfaceMuted,
        ),
        errorWidget: (_, __, ___) {
          if (allowOriginalFallback) {
            return buildImage(originalUrl);
          }
          return Image.asset(
            'assets/images/morenbeijing.jpeg',
            fit: BoxFit.cover,
          );
        },
      );
    }

    return GestureDetector(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ImageViewerScreen(
              imageUrls: [
                ApiConstants.fullUrl(user.background),
              ],
            ),
          ),
        );
      },
      child: ClipRect(
        child: buildImage(previewUrl,
            allowOriginalFallback: previewUrl != originalUrl),
      ),
    );
  }

  // ============ 覆盖在背景上的个人资料 ============

  Widget _buildProfileOverlay(BuildContext context, User user, bool isMe) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 第一行：头像 + 编辑/关注按钮
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            GestureDetector(
              onTap: () {
                if (user.avatar.isNotEmpty) {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ImageViewerScreen(
                        items: [avatarViewerItem(user.avatar)],
                        initialIndex: 0,
                      ),
                    ),
                  );
                }
              },
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.9),
                    width: 2,
                  ),
                ),
                child: CachedAvatar(
                  imageUrl: user.avatar.isNotEmpty
                      ? ApiConstants.fullUrl(user.avatar)
                      : null,
                  animationUrl: user.avatarAnimationUrl,
                  radius: 38,
                  fallbackText: user.nickname,
                ),
              ),
            ),
            const Spacer(),
            if (isMe)
              _buildOverlayButton(
                text: '编辑资料',
                onPressed: () => _showEditSheet(context, user),
              )
            else
              _buildFollowButton(context, user),
          ],
        ),

        // 第二行：昵称 + 等级
        const SizedBox(height: 16),
        Row(
          children: [
            Flexible(
              child: Text(
                user.nickname,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (!user.isAiBot) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: Color(user.levelColorValue),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  user.levelLabel,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),

        AiBotIdentity(user: user),
        // 第三行：性别和公开用户 ID
        const SizedBox(height: 8),
        Row(
          children: [
            if (user.gender == 'female') ...[
              const Icon(Icons.female, size: 15, color: Colors.pinkAccent),
              const SizedBox(width: 5),
            ] else if (user.gender == 'male') ...[
              const Icon(
                Icons.male,
                size: 15,
                color: Colors.lightBlueAccent,
              ),
              const SizedBox(width: 5),
            ],
            Flexible(
              child: Text(
                user.publicIdLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
          ],
        ),

        // 统计数据：获赞、关注、粉丝
        const SizedBox(height: 14),
        Row(
          children: [
            _buildOverlayStat(user.totalLikesReceived.toString(), '获赞', null),
            const SizedBox(width: 28),
            _buildOverlayStat(
              user.followingCount.toString(),
              '关注',
              isMe
                  ? () {
                      _openPage(
                        MaterialPageRoute(
                          builder: (_) => SocialListScreen(
                            userId: user.id,
                            initialIndex: 0,
                          ),
                        ),
                      );
                    }
                  : null,
            ),
            const SizedBox(width: 28),
            _buildOverlayStat(
              user.followersCount.toString(),
              '粉丝',
              isMe
                  ? () {
                      _openPage(
                        MaterialPageRoute(
                          builder: (_) => SocialListScreen(
                            userId: user.id,
                            initialIndex: 1,
                          ),
                        ),
                      );
                    }
                  : null,
            ),
          ],
        ),

        // 等级进度胶囊
        const SizedBox(height: 14),
        LevelProgressPill(
          levelLabel: user.levelLabel,
          expText: '${user.exp}/${user.expToNextLevel}',
          progress: user.levelProgress,
          accentColor: Color(user.levelColorValue),
          darkOnImage: true,
        ),
      ],
    );
  }

  // ============ 覆盖层辅助组件 ============

  Widget _buildOverlayButton({
    required String text,
    required VoidCallback onPressed,
  }) {
    return Material(
      color: Colors.white.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(22),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
          child: Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFollowButton(BuildContext context, User user) {
    if (user.isFollowing) {
      return _buildOverlayButton(
        text: '已关注',
        onPressed: () async {
          final success = await context.read<SocialProvider>().unfollow(
                user.id,
              );
          if (success && mounted && context.mounted) {
            setState(() {
              _user!.isFollowing = false;
              _user!.followersCount = (_user!.followersCount - 1).clamp(
                0,
                999999,
              );
            });
            context.read<AuthProvider>().refreshUser();
            context.read<PostProvider>().invalidateFollowingFeed();
          }
        },
      );
    } else {
      final colors = Theme.of(context).colorScheme;
      return Material(
        color: colors.primary,
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          onTap: () async {
            final success = await context.read<SocialProvider>().follow(
                  user.id,
                );
            if (success && mounted && context.mounted) {
              setState(() {
                _user!.isFollowing = true;
                _user!.followersCount++;
              });
              context.read<AuthProvider>().refreshUser();
              context.read<PostProvider>().invalidateFollowingFeed();
            }
          },
          borderRadius: BorderRadius.circular(22),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 9),
            child: Text(
              '关注',
              style: TextStyle(
                color: colors.onPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      );
    }
  }

  Widget _buildOverlayStat(String count, String label, VoidCallback? onTap) {
    return InkWell(
      onTap: onTap,
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: count,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            TextSpan(
              text: ' $label',
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------- 编辑资料悬浮窗 ----------------
  void _showEditSheet(BuildContext context, User user) {
    showAppDialog(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: _EditProfileSheet(
            user: user,
            onCompetitionAwards: () {
              final auth = context.read<AuthProvider>();
              final accountID = auth.user?.id;
              if (accountID == null) return;
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => CompetitionAwardScreen(
                    repository: CompetitionRepository(auth.dio),
                    accountKey: accountID,
                  ),
                ),
              );
            },
            onSaved: () async {
              _onProfileSaved();
            }),
      ),
    );
  }
}

class AnimatedCount extends StatelessWidget {
  final int count;
  final TextStyle style;

  const AnimatedCount({super.key, required this.count, required this.style});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: count.toDouble()),
      duration: const Duration(milliseconds: 800),
      curve: Curves.easeOutQuart,
      builder: (context, value, child) {
        return Text(value.toInt().toString(), style: style);
      },
    );
  }
}

class _EditProfileSheet extends StatefulWidget {
  final User user;
  final Future<void> Function() onSaved;
  final VoidCallback onCompetitionAwards;

  const _EditProfileSheet({
    required this.user,
    required this.onSaved,
    required this.onCompetitionAwards,
  });

  @override
  State<_EditProfileSheet> createState() => _EditProfileSheetState();
}

class _EditProfileSheetState extends State<_EditProfileSheet> {
  late TextEditingController _nicknameController;
  late String _selectedGender;
  bool _isSaving = false;
  late final PublishSessionScope _editingSession;

  @override
  void initState() {
    super.initState();
    _nicknameController = TextEditingController(text: widget.user.nickname);
    _editingSession = PublishSessionScope(
        accountId: widget.user.id,
        accountSessionEpoch: context.read<AuthProvider>().accountSessionEpoch);
    _selectedGender = switch (widget.user.gender) {
      'male' || 'female' => widget.user.gender,
      _ => '',
    };
  }

  @override
  void dispose() {
    _nicknameController.dispose();
    super.dispose();
  }

  Future<void> _pickAndUploadBackground() async {
    final auth = context.read<AuthProvider>();
    if (!_canEdit(auth)) return;
    final session = _editingSession;
    final picker = ImagePicker();
    final picked = await picker.pickImage(source: ImageSource.gallery);
    if (picked == null ||
        !mounted ||
        !session.owns(
            userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
      return;
    }

    final cropped = await ImageCropper().cropImage(
      sourcePath: picked.path,
      maxWidth: 1920,
      maxHeight: 1920,
      compressQuality: 85,
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: '调整背景图',
          toolbarColor: Colors.black,
          toolbarWidgetColor: Colors.white,
          statusBarLight: false,
          backgroundColor: Colors.black,
          lockAspectRatio: false,
        ),
        IOSUiSettings(
          title: '调整背景图',
          aspectRatioLockEnabled: false,
          resetAspectRatioEnabled: true,
        ),
      ],
    );

    if (cropped == null) return;

    if (!mounted ||
        !session.owns(
            userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
      return;
    }

    try {
      setState(() => _isSaving = true);
      final croppedBytes = await cropped.readAsBytes();
      session.ensure(
          userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch);
      final croppedName =
          'background_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final formData = FormData.fromMap({
        'file': MultipartFile.fromBytes(
          croppedBytes,
          filename: croppedName,
          contentType: DioMediaType('image', 'jpeg'),
        ),
      });
      final uploadRes = await auth.dio.post('/upload',
          data: formData, options: Options(extra: session.requestExtra));
      session.ensure(
          userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch);
      if (uploadRes.statusCode == 200 && uploadRes.data['url'] != null) {
        final url = uploadRes.data['url'] as String;
        final response = await auth.dio.put('/user/background',
            data: {'background': url},
            options: Options(extra: session.requestExtra));
        session.ensure(
            userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch);

        await auth.applyProfileResponse(
          Map<String, dynamic>.from(response.data),
          request: response.requestOptions,
        );
        session.ensure(
            userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch);
        await widget.onSaved();
        if (mounted &&
            session.owns(
                userId: auth.user?.id,
                sessionEpoch: auth.accountSessionEpoch)) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('背景更换成功')));
        }
      } else {
        debugPrint('上传失败 (${uploadRes.statusCode})');
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(
            const SnackBar(content: Text('背景图上传失败，请稍后重试')),
          );
        }
      }
    } on DioException catch (e) {
      debugPrint(
        '背景上传 DioException: type=${e.type}, status=${e.response?.statusCode}',
      );
      if (mounted &&
          session.owns(
              userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(
          const SnackBar(content: Text('背景图上传失败，请稍后重试')),
        );
      }
    } catch (e) {
      debugPrint('背景上传异常: ${e.runtimeType}');
      if (mounted &&
          session.owns(
              userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(
          const SnackBar(content: Text('背景图上传失败，请稍后重试')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _saveProfile() async {
    final newNickname = _nicknameController.text.trim();
    if (newNickname.isEmpty) return;
    final auth = context.read<AuthProvider>();
    if (!_canEdit(auth)) return;
    final session = _editingSession;

    setState(() => _isSaving = true);
    try {
      final response = await auth.dio.put(
        '/user/profile',
        data: {'nickname': newNickname, 'gender': _selectedGender},
        options: Options(extra: session.requestExtra),
      );
      session.ensure(
          userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch);

      await auth.applyProfileResponse(
        Map<String, dynamic>.from(response.data),
        request: response.requestOptions,
      );
      session.ensure(
          userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch);
      await widget.onSaved();
      if (mounted &&
          session.owns(
              userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
        Navigator.pop(context);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('资料已保存')));
      }
    } catch (e) {
      if (mounted &&
          session.owns(
              userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('保存失败: $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  bool _canEdit(AuthProvider auth) {
    if (auth.isLoggedIn &&
        _editingSession.owns(
            userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
      return true;
    }
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(const SnackBar(content: Text('登录状态已变化，请关闭后重新编辑资料')));
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: 420,
        maxHeight: MediaQuery.sizeOf(context).height * 0.82,
      ),
      child: AppCardSurface(
        key: const ValueKey('edit-profile-surface'),
        decoration: BoxDecoration(
          color: AppThemeTokens.of(context).surfaceElevated,
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.1),
              blurRadius: 20,
              spreadRadius: 5,
            ),
          ],
        ),
        child: SingleChildScrollView(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 12,
            bottom: MediaQuery.of(context).viewInsets.bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 拖动条
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppThemeTokens.of(context).textTertiary,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                '编辑资料',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: AppThemeTokens.of(context).textPrimary,
                ),
              ),
              const SizedBox(height: 24),

              // 更改背景
              InkWell(
                onTap: _isSaving ? null : _pickAndUploadBackground,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
                  decoration: BoxDecoration(
                    color: context
                                .watch<ThemeProvider?>()
                                ?.shouldShowCustomBackground ==
                            true
                        ? Colors.transparent
                        : AppThemeTokens.of(context).surfaceMuted,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.image, color: Colors.blue),
                      const SizedBox(width: 12),
                      const Expanded(child: Text('更改主页背景图')),
                      Icon(Icons.chevron_right,
                          color: AppThemeTokens.of(context).textTertiary),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // 竞赛经历是私有档案入口，不在公开主页直接展示。
              InkWell(
                key: const Key('profile-competition-award-entry'),
                onTap: _isSaving
                    ? null
                    : () {
                        Navigator.pop(context);
                        widget.onCompetitionAwards();
                      },
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
                  decoration: BoxDecoration(
                    color: context
                                .watch<ThemeProvider?>()
                                ?.shouldShowCustomBackground ==
                            true
                        ? Colors.transparent
                        : AppThemeTokens.of(context).surfaceMuted,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.workspace_premium_outlined,
                        color: Colors.blue,
                      ),
                      const SizedBox(width: 12),
                      const Expanded(child: Text('竞赛经历')),
                      Icon(Icons.chevron_right,
                          color: AppThemeTokens.of(context).textTertiary),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // 昵称
              TextField(
                controller: _nicknameController,
                decoration: InputDecoration(
                  labelText: '昵称',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  prefixIcon: const Icon(Icons.person_outline),
                ),
              ),
              const SizedBox(height: 16),

              // 性别：上下布局，三段按钮独占整行，避免系统显示缩放时被挤换行。
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '性别',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: 'male', label: Text('男生')),
                        ButtonSegment(value: 'female', label: Text('女生')),
                        ButtonSegment(value: '', label: Text('保密')),
                      ],
                      selected: {_selectedGender},
                      onSelectionChanged: (Set<String> newSelection) {
                        setState(() {
                          _selectedGender = newSelection.first;
                        });
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),

              // 保存按钮
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _isSaving ? null : _saveProfile,
                  style: appGlassButtonStyle(
                      context,
                      ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      )),
                  child: _isSaving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text(
                          '保存',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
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
}
