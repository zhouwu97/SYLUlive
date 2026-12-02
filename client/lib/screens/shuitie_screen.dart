import 'package:shenliyuan/widgets/app_surface_transition.dart';
import 'package:shenliyuan/widgets/app_dialog.dart';
import '../features/theme_pack/theme_presentation.dart';
import '../features/theme_pack/theme_hero_layer.dart';
import '../theme/app_theme_style.dart';
import '../widgets/global_background_wrapper.dart';
import '../widgets/app_card.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_bootstrap.dart';
import '../config/api_constants.dart';
import '../config/private_chat_policy.dart';
import '../models/water_section.dart';
import '../config/water_post_taxonomy.dart';
import '../widgets/water_section/section_avatar.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme_tokens.dart';
import '../theme/app_motion.dart';
import '../theme/app_palette.dart';
import '../theme/app_spacing.dart';
import '../utils/responsive_util.dart';
import '../utils/app_feedback.dart';
import '../utils/app_navigator.dart' show currentHomeTabIndex;
import '../utils/image_decode_size.dart';
import '../utils/image_prefetch_coordinator.dart';
import '../utils/post_image_cache.dart';
import '../utils/post_route.dart';
import '../utils/search_focus_gate.dart';

import '../models/announcement.dart' as model;
import '../models/post.dart';
import '../models/unread_reply_notification.dart';
import '../providers/auth_provider.dart';
import '../services/announcement_reader.dart';
import '../providers/message_provider.dart';
import '../providers/post_provider.dart';
import '../providers/theme_provider.dart';
import '../providers/water_section_provider.dart';
import '../services/feed_event_service.dart';
import '../services/feed_session_service.dart';
import '../services/post_cache_service.dart';
import '../services/root_page_state_service.dart';
import '../services/reply_notification_service.dart';
import '../services/reply_notification_session.dart';
import '../services/reply_notification_state.dart';
import '../services/publish_session_scope.dart';
import '../services/app_resume_coordinator.dart';
import '../widgets/home_service_drawer.dart';
import '../widgets/pinned_post_summary_bar.dart';
import '../widgets/community_post_card.dart';
import '../widgets/post_card.dart';
import '../widgets/post_media/post_media_view.dart';
import '../widgets/feed/feed_exposure_tracker.dart';
import '../widgets/feed/feed_post_action_menu.dart';
import '../widgets/report_sheet.dart';
import '../widgets/reply_notification_reminder.dart';
import 'announcement_screen.dart';
import 'chat_list_screen.dart';
import 'create_post_screen.dart';
import 'poll/poll_composer_screen.dart';
import 'check_in_calendar_screen.dart';
import 'competition_center_screen.dart';
import 'court_hub_screen.dart';
import 'edu_grade_screen.dart';
import 'exam_schedule_screen.dart';
import 'feedback/feedback_center_screen.dart';
import 'login_screen.dart';
import 'post_detail_screen.dart';
import 'poll/poll_detail_screen.dart';
import 'search_results_screen.dart';
import 'water_section_directory_screen.dart';
import 'toolbox_screen.dart';
import 'user_home_screen.dart';
import 'water_category_feed_route.dart';

// ---- Feed Mode 统一配置 ----

class FeedModeConfig {
  final String key;
  final String label;

  /// 远程排序参数。为 null 表示该模式不支持远程加载。
  final String? remoteSort;

  /// 是否支持远程加载帖子。
  final bool supportsRemoteLoading;

  const FeedModeConfig({
    required this.key,
    required this.label,
    required this.remoteSort,
    required this.supportsRemoteLoading,
  });
}

/// 标签显示顺序：最新、综合、精华、关注
/// 默认选中：综合 (index 1)
const List<FeedModeConfig> kFeedModes = [
  FeedModeConfig(
    key: 'new',
    label: '最新',
    remoteSort: 'time',
    supportsRemoteLoading: true,
  ),
  FeedModeConfig(
    key: 'all',
    label: '综合',
    remoteSort: 'all',
    supportsRemoteLoading: true,
  ),
  FeedModeConfig(
    key: 'featured',
    label: '精华',
    remoteSort: 'featured',
    supportsRemoteLoading: true,
  ),
  FeedModeConfig(
    key: 'following',
    label: '关注',
    remoteSort: 'following',
    supportsRemoteLoading: true,
  ),
];

const int kDefaultFeedModeIndex = 1; // 综合

class ShuitieScreen extends StatefulWidget {
  /// 可选注入仅用于测试；生产环境创建内部实例。
  final FeedSessionService? feedSessionService;
  final FeedEventService? feedEventService;

  /// 平板侧栏模式下的首页发布入口，由外层主壳统一打开与手机一致的发布选择弹层。
  final VoidCallback? onPublish;

  const ShuitieScreen({
    super.key,
    this.feedSessionService,
    this.feedEventService,
    this.onPublish,
  });

  @override
  State<ShuitieScreen> createState() => _ShuitieScreenState();
}

class _ShuitieScreenState extends State<ShuitieScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  bool _useSplitLayout = false;
  late final Map<String, ScrollController> _feedScrollControllers;
  late final ImagePrefetchCoordinator _feedImagePrefetchCoordinator;
  String? _feedPrefetchMode;
  int _feedPrefetchRevision = -1;
  int _feedPrefetchCursor = 0;
  bool _feedPrefetchNearViewport = false;

  // FEED-3：事件会话与批量上报（注入或内部默认）。
  late final FeedSessionService _feedSessionService;
  late final FeedEventService _feedEventService;

  late AnimationController _feedSwitchController;
  Animation<double>? _feedSettleAnimation;
  int? _feedTargetIndex;
  double _feedVisualIndexValue = kDefaultFeedModeIndex.toDouble();
  late final ValueNotifier<double> _feedVisualIndexListenable;
  double _feedSwipeStartVisualIndex = kDefaultFeedModeIndex.toDouble();
  double _feedSwipeDx = 0;
  double? _pendingRestoredScrollOffset;

  // 后台新鲜度探测：列表未在顶部时不直接覆写，显示“内容有更新”浮条。
  bool _freshnessBannerVisible = false;
  String _freshnessBannerLabel = '内容有更新';
  bool _authInitialized = false;
  int? _lastAccountId;
  int _lastAccountSessionEpoch = 0;
  VoidCallback? _onCheckinStatusUpdated;
  // 桌面分屏模式：评论入口请求打开详情时滚到评论区。
  bool _selectedScrollToReplies = false;
  static const double _freshnessNearTopThreshold = 160;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  Timer? _announcementDelayTimer;
  VoidCallback? _unregisterResumeRefresh;
  bool _refreshVisibleStateInFlight = false;
  List<model.Announcement> _announcements = [];
  List<model.Announcement> _unreadAnnouncements = [];
  List<UnreadReplyNotification> _unreadReplyNotifications = [];
  int _unreadReplyCount = 0;
  final Set<int> _openingUnreadReplyIds = <int>{};
  int _unreadReplyLoadSerial = 0;
  bool _wasLoggedIn = false;
  bool _checkinStatusLoaded = false;
  bool _checkinStatusLoading = false;
  bool _checkinStatusError = false;
  String _feedMode = kFeedModes[kDefaultFeedModeIndex].key; // 'all'
  String _searchQuery = '';
  List<Post> _searchResults = [];
  bool _checkedIn = false;
  int _streakDays = 0;
  bool _followingExpanded = false;
  Post? _selectedPost;
  int? _selectedUserId;
  bool _detailHandlesBack = false;

  // FEED-3 桌面分屏：当前打开帖子的 open/dwell 归因上下文。
  _SplitOrigin? _splitOrigin;

  static const _feedTriggerDistance = 72.0;
  static const _feedTriggerVelocity = 520.0;

  // ---- 配置辅助 ----
  FeedModeConfig get _currentConfig =>
      kFeedModes.firstWhere((m) => m.key == _feedMode);

  int get _currentModeIndex => kFeedModes.indexWhere((m) => m.key == _feedMode);

  double get _feedVisualIndex => _feedVisualIndexValue;

  void _setFeedVisualIndex(double value) {
    _feedVisualIndexValue =
        value.clamp(0.0, (kFeedModes.length - 1).toDouble());
    _feedVisualIndexListenable.value = _feedVisualIndexValue;
  }

  String? get _currentRemoteSort => _currentConfig.remoteSort;

  bool get _showCheckInDot => _checkinStatusLoaded && !_checkedIn;

  bool _canLoadFeedMode(String mode) {
    if (mode != 'following') return true;
    return context.read<AuthProvider>().isLoggedIn;
  }

  int _safeAccountSessionEpoch(AuthProvider auth) {
    try {
      return auth.accountSessionEpoch;
    } catch (_) {
      try {
        return auth.sessionGeneration;
      } catch (_) {
        return 0;
      }
    }
  }

  @override
  void initState() {
    super.initState();

    // FEED-3：首次进入 Feed 即开启一个事件会话。
    _feedSessionService = widget.feedSessionService ?? FeedSessionService();
    _feedSessionService.newSession();
    _feedEventService =
        widget.feedEventService ?? FeedEventService(getSharedDio());

    _feedScrollControllers = {
      for (final mode in kFeedModes)
        mode.key: ScrollController(keepScrollOffset: true),
    };
    _feedImagePrefetchCoordinator = ImagePrefetchCoordinator();
    _feedVisualIndexListenable =
        ValueNotifier<double>(_currentModeIndex.toDouble());

    WidgetsBinding.instance.addObserver(this);
    currentHomeTabIndex.addListener(_handleHomeTabVisibilityChanged);
    _unregisterResumeRefresh =
        AppResumeCoordinator.instance.registerVisibleRefresh(
      _refreshVisibleState,
      isVisible: () => currentHomeTabIndex.value == 0,
    );
    ReplyNotificationState.instance
        .addListener(_handleReplyNotificationStateChanged);
    _feedSwitchController = AnimationController(
      vsync: this,
      duration: AppMotion.tab,
    )..addListener(_handleFeedSettleTick);
    final authProvider = context.read<AuthProvider>();
    _wasLoggedIn = authProvider.isLoggedIn;
    _lastAccountId = authProvider.user?.id;
    _lastAccountSessionEpoch = _safeAccountSessionEpoch(authProvider);
    _authInitialized = true;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _restoreCommunityState();
      if (!mounted) return;
      final postProvider = context.read<PostProvider>();
      final initialSort = _currentRemoteSort;
      if (initialSort != null && _canLoadFeedMode(_feedMode)) {
        unawaited(postProvider
            .ensureInitialFeed(sort: initialSort)
            .whenComplete(postProvider.markInitialFeedDone));
      } else {
        postProvider.markInitialFeedDone();
      }
      _ensureCheckinStatusLoaded();
      unawaited(_loadUnreadReplyNotifications());

      // 预热水帖版块缓存，供服务抽屉使用
      context.read<WaterSectionProvider>().loadSections();

      // 延迟加载其他非核心数据
      _announcementDelayTimer = Timer(const Duration(seconds: 3), () {
        if (mounted && currentHomeTabIndex.value == 0) {
          unawaited(_loadAnnouncements());
        }
      });
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      unawaited(_persistCommunityState());
      _feedEventService.flushNow(); // 应用进入后台时尝试清空事件队列
    }
  }

  void _handleHomeTabVisibilityChanged() {
    if (!mounted || currentHomeTabIndex.value != 0) return;
    unawaited(_refreshVisibleState());
  }

  Future<void> _refreshVisibleState() async {
    if (!mounted ||
        currentHomeTabIndex.value != 0 ||
        _refreshVisibleStateInFlight) {
      return;
    }
    _refreshVisibleStateInFlight = true;
    try {
      if (_currentConfig.supportsRemoteLoading && _canLoadFeedMode(_feedMode)) {
        await _probeFeedFreshness();
      }
      if (!mounted || currentHomeTabIndex.value != 0) return;
      await Future.wait([
        _loadAnnouncements(),
        _loadUnreadReplyNotifications(),
        _ensureCheckinStatusLoaded(force: true),
      ]);
    } finally {
      _refreshVisibleStateInFlight = false;
    }
  }

  Future<void> _restoreCommunityState() async {
    final validModes = kFeedModes.map((mode) => mode.key).toSet();
    final state = await RootPageStateStore.instance.readCommunityFeedState(
      validModes: validModes,
    );
    if (!mounted || state == null || !_canLoadFeedMode(state.mode)) return;
    setState(() {
      _feedMode = state.mode;
      _pendingRestoredScrollOffset = state.scrollOffset;
    });
    _setFeedVisualIndex(_currentModeIndex.toDouble());
    _scheduleRestoredScroll();
  }

  Future<void> _persistCommunityState({String? mode}) async {
    final currentMode = mode ?? _feedMode;
    final controller = _feedScrollControllers[currentMode];
    final offset = controller?.hasClients == true ? controller!.offset : 0.0;
    await RootPageStateStore.instance.saveCommunityFeedState(
      mode: currentMode,
      scrollOffset: offset.isFinite && offset >= 0 ? offset : 0,
    );
  }

  void _scheduleRestoredScroll() {
    final offset = _pendingRestoredScrollOffset;
    if (offset == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _pendingRestoredScrollOffset == null) return;
      final controller = _feedScrollControllers[_feedMode];
      if (controller?.hasClients != true) return;
      final position = controller!.position;
      if (offset > 0 && position.maxScrollExtent <= 0) return;
      controller.jumpTo(offset.clamp(0, position.maxScrollExtent).toDouble());
      _pendingRestoredScrollOffset = null;
    });
  }

  void _handleReplyNotificationStateChanged() {
    final change = ReplyNotificationState.instance.lastChange;
    if (change == null) return;
    final authProvider = context.read<AuthProvider>();
    if (!_isCurrentReplyNotificationSession(
      authProvider,
      accountId: change.accountId,
      sessionGeneration: change.sessionGeneration,
    )) {
      return;
    }

    switch (change.type) {
      case ReplyNotificationStateChangeType.read:
        final notificationId = change.notificationId;
        if (notificationId != null) _removeUnreadReply(notificationId);
      case ReplyNotificationStateChangeType.allRead:
        _clearUnreadReplies();
      case ReplyNotificationStateChangeType.refreshRequested:
        unawaited(_loadUnreadReplyNotifications());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    currentHomeTabIndex.removeListener(_handleHomeTabVisibilityChanged);
    _unregisterResumeRefresh?.call();
    ReplyNotificationState.instance
        .removeListener(_handleReplyNotificationStateChanged);
    _announcementDelayTimer?.cancel();
    _announcementDelayTimer = null;
    _feedImagePrefetchCoordinator.invalidate();
    unawaited(_persistCommunityState());

    for (final controller in _feedScrollControllers.values) {
      controller.dispose();
    }

    _searchController.dispose();
    _searchFocusNode.dispose();
    _feedSwitchController
      ..removeListener(_handleFeedSettleTick)
      ..dispose();
    _feedVisualIndexListenable.dispose();
    _feedEventService.dispose();
    super.dispose();
  }

  Future<void> _loadAnnouncements() async {
    final authProvider = context.read<AuthProvider>();
    final sessionGeneration = authProvider.sessionGeneration;
    final unreadFuture = readUnreadAnnouncements(authProvider);
    try {
      final all = await readAnnouncements(authProvider.dio);
      final loadedUnread = await unreadFuture;
      final unread = authProvider.isLoggedIn &&
              authProvider.sessionGeneration == sessionGeneration
          ? loadedUnread
          : <model.Announcement>[];
      if (!mounted) return;
      setState(() {
        _announcements = all;
        _unreadAnnouncements = unread;
      });
    } catch (e) {
      debugPrint('加载公告失败: $e');
    }
  }

  Future<void> _runSearch(String raw) async {
    final query = raw.trim();
    if (query.isEmpty) return;

    _searchFocusNode.unfocus();
    _searchController.clear();
    if (mounted) {
      setState(() {
        _searchQuery = '';
        _searchResults = [];
      });
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SearchResultsScreen(query: query, boardId: 1),
      ),
    );
  }

  bool _exitSearchInputMode() {
    return consumeSearchInputExit(
      hasFocus: _searchFocusNode.hasFocus,
      unfocus: _searchFocusNode.unfocus,
    );
  }

  void _onSearchChanged(String value) {
    setState(() {});
  }

  void _handleFeedSettleTick() {
    final animation = _feedSettleAnimation;
    if (animation == null || !mounted) return;
    _setFeedVisualIndex(animation.value);
  }

  Future<void> _animateFeedIndicatorTo(
    int targetIndex, {
    double? begin,
    Duration duration = AppMotion.tab,
  }) async {
    final start = (begin ?? _feedVisualIndex).clamp(
      0.0,
      (kFeedModes.length - 1).toDouble(),
    );
    if (MediaQuery.disableAnimationsOf(context)) {
      _feedSwitchController.stop();
      _feedSettleAnimation = null;
      _setFeedVisualIndex(targetIndex.toDouble());
      return;
    }
    _feedSwitchController.stop();
    _feedSwitchController.duration = duration;
    final animation = Tween<double>(
      begin: start,
      end: targetIndex.toDouble(),
    ).animate(CurvedAnimation(
      parent: _feedSwitchController,
      curve: AppMotion.movement,
    ));
    _feedSettleAnimation = animation;
    _setFeedVisualIndex(start);
    try {
      await _feedSwitchController.forward(from: 0).orCancel;
    } on TickerCanceled {
      return;
    }
    if (mounted && identical(animation, _feedSettleAnimation)) {
      _setFeedVisualIndex(targetIndex.toDouble());
    }
  }

  Future<void> _changeFeedMode(String mode) async {
    if (_feedMode == mode) return;
    final newIndex = kFeedModes.indexWhere((m) => m.key == mode);
    if (newIndex < 0) return;
    final startVisual = _feedVisualIndex;
    unawaited(_persistCommunityState());

    // 切换信息流时丢弃上一模式的暂存探测结果与浮条。
    final previousSort = _currentRemoteSort;
    if (previousSort != null) {
      context
          .read<PostProvider>()
          .clearPendingFreshSnapshot(boardId: 1, sort: previousSort);
    }
    _refreshFeedMode(mode);
    _feedImagePrefetchCoordinator.invalidate();
    setState(() {
      _feedMode = mode;
      _feedTargetIndex = null;
      _freshnessBannerVisible = false;
      _feedPrefetchNearViewport = false;
    });

    // 内容立即换，只有顶部 indicator 使用 120ms 的可 retarget 过渡。
    await _animateFeedIndicatorTo(newIndex, begin: startVisual);
    unawaited(_persistCommunityState());
  }

  void _refreshFeedMode(String mode) {
    if (!_canLoadFeedMode(mode)) return;

    final config = kFeedModes.firstWhere((m) => m.key == mode);
    if (!config.supportsRemoteLoading || config.remoteSort == null) return;
    final sort = config.remoteSort!;
    final postProvider = context.read<PostProvider>();

    final now = DateTime.now();
    final lastRefresh = postProvider.lastSuccessfulRefreshAtFor(1, sort: sort);
    final hasLoaded = postProvider.hasLoadedFor(1, sort: sort);
    if (hasLoaded &&
        lastRefresh != null &&
        now.difference(lastRefresh) < const Duration(seconds: 60)) {
      return;
    }

    if (hasLoaded) {
      unawaited(postProvider.refresh(boardId: 1, sort: sort));
    } else {
      unawaited(postProvider.loadPosts(boardId: 1, sort: sort));
    }
  }

  List<Post> _resolveVisiblePosts(List<Post> posts, String mode) {
    if (_searchQuery.isNotEmpty) return _searchResults;

    // UX-2.8：排序/过滤权威在服务端（sort=time/all/featured/following）。
    // 客户端只做原样透传，不再做 3 天过滤、take(12) 或 createdAt 二次排序，
    // 避免“最新”时间线与服务端不一致。
    return posts;
  }

  Future<void> _refresh() async {
    if (!_currentConfig.supportsRemoteLoading) return;
    if (!_canLoadFeedMode(_feedMode)) return;
    final modeAtStart = _feedMode;
    final sortAtStart = _currentRemoteSort;
    if (sortAtStart == null) return;
    final postProvider = context.read<PostProvider>();
    await Future.wait([
      postProvider.refresh(boardId: 1, sort: sortAtStart),
      _loadUnreadReplyNotifications(),
    ]);
    if (!mounted) return;
    // 如果在刷新期间用户已切换了模式，丢弃本次结果，避免数据污染
    if (_feedMode != modeAtStart) return;
    if (_searchQuery.isNotEmpty) {
      await _runSearch(_searchQuery);
    }
  }

  Future<void> _loadUnreadReplyNotifications() async {
    final requestSerial = ++_unreadReplyLoadSerial;
    final authProvider = context.read<AuthProvider>();
    if (!authProvider.isLoggedIn) {
      if (mounted &&
          (_unreadReplyNotifications.isNotEmpty || _unreadReplyCount != 0)) {
        setState(() {
          _unreadReplyNotifications = [];
          _unreadReplyCount = 0;
        });
      }
      return;
    }

    final session = ReplyNotificationSession.capture(authProvider);
    final syncVersion = ReplyNotificationState.instance.version;
    try {
      final page = await ReplyNotificationService(authProvider.dio,
              recipientUserId: session.accountId,
              isCurrentSession: () => session.isCurrent(authProvider))
          .fetchUnread();
      if (!mounted ||
          requestSerial != _unreadReplyLoadSerial ||
          !session.isCurrent(authProvider) ||
          ReplyNotificationState.instance.version != syncVersion) {
        return;
      }
      setState(() {
        _unreadReplyNotifications = page.items;
        _unreadReplyCount = page.count;
      });
    } catch (error) {
      debugPrint('加载未读回复失败: $error');
      // 保留上一次成功状态。首次加载若失败则保持空状态，无需额外清空。
    }
  }

  void _removeUnreadReply(int notificationId) {
    if (!mounted) return;
    final nextItems = _unreadReplyNotifications
        .where((item) => item.id != notificationId)
        .toList(growable: false);
    final wasPresent = nextItems.length != _unreadReplyNotifications.length;
    if (!wasPresent) {
      // 重复进入已读历史不能再扣减其他回复；分页外的通知向服务端校准。
      if (_unreadReplyCount > 0) unawaited(_loadUnreadReplyNotifications());
      return;
    }
    setState(() {
      _unreadReplyNotifications = nextItems;
      _unreadReplyCount = _unreadReplyCount > 0 ? _unreadReplyCount - 1 : 0;
    });
  }

  void _clearUnreadReplies() {
    if (!mounted ||
        (_unreadReplyNotifications.isEmpty && _unreadReplyCount == 0)) {
      return;
    }
    setState(() {
      _unreadReplyNotifications = [];
      _unreadReplyCount = 0;
    });
  }

  Future<void> _handleUnreadReplyReminderPressed() async {
    final items = List<UnreadReplyNotification>.of(_unreadReplyNotifications);
    if (items.isEmpty) return;
    if (!mounted) return;
    final auth = context.read<AuthProvider>();
    final accountId = auth.user?.id;
    if (!auth.isLoggedIn || accountId == null) return;
    final session = PublishSessionScope(
      accountId: accountId,
      accountSessionEpoch: auth.accountSessionEpoch,
    );
    await showReplyNotificationList(
      context,
      items: items,
      totalCount: _unreadReplyCount,
      onMarkAllRead: () => _markAllUnreadRepliesRead(auth, session),
      onSelected: (item) {
        if (!session.owns(
            userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
          return;
        }
        unawaited(_openUnreadReply(item));
      },
    );
  }

  Future<void> _markAllUnreadRepliesRead(
    AuthProvider auth,
    PublishSessionScope session,
  ) async {
    if (!mounted || !auth.isLoggedIn) {
      throw const PublishSessionChanged();
    }
    session.ensure(
        userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch);
    await ReplyNotificationService(auth.dio,
            recipientUserId: session.accountId,
            isCurrentSession: () => session.owns(
                userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch))
        .markAllRead(repliesOnly: true, session: session);
    if (!mounted ||
        !session.owns(
            userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
      return;
    }
    ReplyNotificationState.instance.notifyAllRead(
      accountId: session.accountId,
      sessionGeneration: auth.sessionGeneration,
    );
    ReplyNotificationState.instance.requestRefresh(
      accountId: session.accountId,
      sessionGeneration: auth.sessionGeneration,
    );
  }

  Future<void> _openUnreadReply(UnreadReplyNotification item) async {
    if (_openingUnreadReplyIds.contains(item.id)) return;
    _openingUnreadReplyIds.add(item.id);
    final authProvider = context.read<AuthProvider>();
    final notificationSession = ReplyNotificationSession.capture(authProvider);
    final accountIdOrNull = notificationSession.accountId;
    if (!authProvider.isLoggedIn || accountIdOrNull == null) {
      _openingUnreadReplyIds.remove(item.id);
      return;
    }
    final accountId = accountIdOrNull;
    final session = PublishSessionScope(
      accountId: accountId,
      accountSessionEpoch: authProvider.accountSessionEpoch,
    );
    try {
      final response = await authProvider.dio.get('/posts/${item.postId}');
      if (!notificationSession.isCurrent(authProvider)) {
        return;
      }
      if (response.statusCode != 200 ||
          response.data is! Map<String, dynamic>) {
        throw StateError('帖子响应格式错误');
      }
      final post = Post.fromJson(response.data as Map<String, dynamic>);
      if (!mounted) return;
      await Navigator.of(context).push(
        buildPostDetailRoute(post, targetReplyId: item.relatedId),
      );
      if (mounted) unawaited(_loadUnreadReplyNotifications());
    } on DioException catch (error) {
      if (!(mounted && notificationSession.isCurrent(authProvider))) {
        return;
      }
      if (error.response?.statusCode == 404) {
        try {
          await ReplyNotificationService(authProvider.dio,
                  recipientUserId: accountId,
                  isCurrentSession: () => session.owns(
                      userId: authProvider.user?.id,
                      sessionEpoch: authProvider.accountSessionEpoch))
              .markRead(item.id, replyId: item.relatedId, session: session);
          if (!(mounted && notificationSession.isCurrent(authProvider))) {
            return;
          }
          ReplyNotificationState.instance.markRead(
            accountId: accountId,
            sessionGeneration: authProvider.sessionGeneration,
            notificationId: item.id,
          );
          if (mounted) {
            AppFeedback.showSnackBar(context, '原帖已删除，已移除提醒');
          }
        } catch (markError) {
          debugPrint('消费失效回复通知失败: $markError');
          if ((mounted && notificationSession.isCurrent(authProvider))) {
            AppFeedback.showSnackBar(context, '原帖已删除，但提醒清理失败', isError: true);
          }
        }
      } else {
        AppFeedback.showSnackBar(context, '打开帖子失败，请稍后重试', isError: true);
      }
    } catch (error) {
      debugPrint('打开回复所属帖子失败: $error');
      if (mounted) {
        AppFeedback.showSnackBar(context, '打开帖子失败，请稍后重试', isError: true);
      }
    } finally {
      _openingUnreadReplyIds.remove(item.id);
    }
  }

  bool _isCurrentReplyNotificationSession(
    AuthProvider authProvider, {
    required int accountId,
    required int sessionGeneration,
  }) {
    return mounted &&
        authProvider.isLoggedIn &&
        authProvider.user?.id == accountId &&
        authProvider.sessionGeneration == sessionGeneration;
  }

  /// 后台自动刷新语义：先探测，不打断阅读。
  ///
  /// 用户接近顶部时温和应用（与手动刷新同一条路径）；
  /// 已向下浏览时只暂存快照并显示“内容有更新”浮条，由用户决定何时应用。
  Future<void> _probeFeedFreshness() async {
    if (!_currentConfig.supportsRemoteLoading) return;
    if (!_canLoadFeedMode(_feedMode)) return;
    final modeAtStart = _feedMode;
    final sortAtStart = _currentRemoteSort;
    if (sortAtStart == null) return;
    final postProvider = context.read<PostProvider>();

    final controller = _feedScrollControllers[modeAtStart];
    final nearTop = controller?.hasClients != true ||
        controller!.offset < _freshnessNearTopThreshold;
    if (nearTop) {
      await _refresh();
      return;
    }

    final result = await postProvider.probeFreshness(
      boardId: 1,
      sort: sortAtStart,
    );
    if (!mounted || result == null) return;
    if (_feedMode != modeAtStart) {
      // 探测期间用户切换了信息流：丢弃暂存，避免陈旧快照被误应用。
      postProvider.clearPendingFreshSnapshot(boardId: 1, sort: sortAtStart);
      return;
    }
    setState(() {
      _freshnessBannerVisible = true;
      // “最新”信息流的新增数量可信；其它排序可能变化，保守只提示有更新。
      _freshnessBannerLabel = modeAtStart == 'new' && result.newPostCount > 0
          ? '有 ${result.newPostCount} 条新内容'
          : '内容有更新';
    });
  }

  Future<void> _applyFreshnessBanner() async {
    final sortAtStart = _currentRemoteSort;
    if (sortAtStart == null) return;
    final postProvider = context.read<PostProvider>();
    final applied = await postProvider.applyPendingFreshSnapshot(
      boardId: 1,
      sort: sortAtStart,
    );
    if (!mounted) return;
    if (applied) {
      final controller = _feedScrollControllers[_feedMode];
      if (controller?.hasClients == true) {
        controller!.jumpTo(0);
      }
    }
    setState(() {
      _freshnessBannerVisible = false;
    });
  }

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
          onTap: () => unawaited(_applyFreshnessBanner()),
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
                  _freshnessBannerLabel,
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

  Future<void> _ensureCheckinStatusLoaded({bool force = false}) async {
    if (_checkinStatusLoading) return;
    if (!force && _checkinStatusLoaded) return;

    _checkinStatusLoading = true;
    _checkinStatusError = false;
    _onCheckinStatusUpdated?.call();
    try {
      final succeeded = await _loadCheckinStatus();
      if (mounted) {
        if (succeeded) {
          _checkinStatusLoaded = true;
          _checkinStatusError = false;
        } else {
          _checkinStatusLoaded = false;
          _checkinStatusError = true;
        }
      }
    } finally {
      _checkinStatusLoading = false;
      _onCheckinStatusUpdated?.call();
    }
  }

  Future<bool> _loadCheckinStatus() async {
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn) return false;
    final accountEpoch = _safeAccountSessionEpoch(auth);
    final accountId = auth.user?.id;
    try {
      final resp = await auth.dio.get('/user/checkin/status');
      if (resp.statusCode != 200 || !mounted) {
        return false;
      }
      if (_safeAccountSessionEpoch(auth) != accountEpoch ||
          auth.user?.id != accountId) {
        return false;
      }
      setState(() {
        _checkedIn = resp.data['checked_in'] ?? false;
        _streakDays = resp.data['streak_days'] ?? 0;
      });
      _onCheckinStatusUpdated?.call();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _handleFeedSwipeStart(DragStartDetails details) {
    _feedSwitchController.stop();
    _feedSwipeDx = 0;
    _feedSwipeStartVisualIndex = _currentModeIndex.toDouble();
    _setFeedVisualIndex(_feedSwipeStartVisualIndex);
    setState(() {
      _feedTargetIndex = null;
    });
  }

  void _handleFeedSwipeUpdate(DragUpdateDetails details) {
    _feedSwipeDx += details.primaryDelta ?? 0;
    final targetIndex = _targetFeedIndexForDx(_feedSwipeDx);
    if (targetIndex == null) {
      _feedTargetIndex = null;
      _setFeedVisualIndex(_feedSwipeStartVisualIndex);
      return;
    }

    final width = MediaQuery.sizeOf(context).width;
    final progress = (_feedSwipeDx.abs() / width).clamp(0.0, 1.0);
    _feedTargetIndex = targetIndex;
    _setFeedVisualIndex(
      _feedSwipeStartVisualIndex + (_feedSwipeDx < 0 ? 1 : -1) * progress,
    );
  }

  Future<void> _handleFeedSwipe(DragEndDetails details) async {
    final velocity = details.primaryVelocity ?? 0;
    final nextIndex = _targetFeedIndexForDx(
      velocity.abs() >= _feedTriggerVelocity ? velocity : _feedSwipeDx,
    );
    final shouldSwitch = nextIndex != null &&
        (_feedSwipeDx.abs() >= _feedTriggerDistance ||
            velocity.abs() >= _feedTriggerVelocity);
    _feedSwipeDx = 0;

    if (shouldSwitch) {
      await _changeFeedMode(kFeedModes[nextIndex].key);
    } else {
      await _animateFeedIndicatorTo(_currentModeIndex);
      _feedTargetIndex = null;
    }
  }

  int? _targetFeedIndexForDx(double dx) {
    if (dx == 0) return null;
    final currentIndex = _currentModeIndex;
    if (currentIndex < 0) return null;
    final direction = dx < 0 ? 1 : -1;
    final targetIndex = currentIndex + direction;
    if (targetIndex < 0 || targetIndex >= kFeedModes.length) return null;
    return targetIndex;
  }

  Future<void> _settleFeedMode({
    int? targetIndex,
    required bool commit,
  }) async {
    if (commit && targetIndex != null && targetIndex != _currentModeIndex) {
      await _changeFeedMode(kFeedModes[targetIndex].key);
      return;
    }
    await _animateFeedIndicatorTo(_currentModeIndex);
    _feedTargetIndex = null;
  }

  void _openMessages() {
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn) {
      Navigator.pushNamed(context, '/login');
      return;
    }
    if (!PrivateChatPolicy.enabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text(PrivateChatPolicy.disabledHint)),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const ChatListScreen()),
    );
  }

  void _openWaterSectionDirectoryKeepingPanel() {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => const WaterSectionDirectoryScreen(),
      ),
    );
  }

  void _openWaterSectionKeepingPanel(WaterSection section) {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => WaterCategoryFeedRoute.fromSection(section),
      ),
    );
  }

  /// 打开页面但不关闭校园服务侧边栏：直接在 rootNavigator 上 push，
  /// 返回时露出下方仍在的侧边栏。与社区版块入口行为一致。
  void _openPageKeepingPanel(Widget page) {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(builder: (_) => page),
    );
  }

  void _openCheckInCalendar() {
    final auth = context.read<AuthProvider>();
    final page = auth.isLoggedIn
        ? CheckInCalendarScreen(autoCheckIn: !_checkedIn)
        : const LoginScreen();
    Navigator.of(context, rootNavigator: true)
        .push(MaterialPageRoute(builder: (_) => page))
        .then((_) {
      if (mounted && auth.isLoggedIn) {
        unawaited(_ensureCheckinStatusLoaded(force: true));
      }
    });
  }

  /// 打开成绩页（保留侧边栏），保留原有的渐入+轻位移+缩放动画与登录判断。
  void _openGradeKeepingPanel() {
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn || auth.user == null) {
      _openPageKeepingPanel(const LoginScreen());
      return;
    }

    Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 260),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (_, __, ___) => const EduGradeScreen(),
        transitionsBuilder: (_, animation, __, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: AppMotion.incoming,
            reverseCurve: AppMotion.outgoing,
          );
          return AppSurfaceFadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.035),
                end: Offset.zero,
              ).animate(curved),
              child: ScaleTransition(
                scale: Tween<double>(
                  begin: 0.995,
                  end: 1.0,
                ).animate(curved),
                child: child,
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _openHomeServicePanel() async {
    final auth = context.read<AuthProvider>();
    final needsCheckinLoad = auth.isLoggedIn && !_checkinStatusLoaded;
    if (needsCheckinLoad) {
      unawaited(_ensureCheckinStatusLoaded());
    }

    final themeProvider = context.read<ThemeProvider>();
    final isCustomMode = !themeProvider.isCleanBackgroundMode;
    final reduceMotion = AppMotion.reducedMotion(context);

    await showGeneralDialog(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      barrierLabel: '关闭校园服务',
      barrierColor: Colors.black.withValues(alpha: isCustomMode ? 0.22 : 0.28),
      transitionDuration: reduceMotion ? Duration.zero : AppMotion.overlay,
      pageBuilder: (dialogContext, animation, _) {
        final width = MediaQuery.sizeOf(dialogContext).width;

        final panel = Material(
          color: Colors.transparent,
          child: SizedBox(
            width: (width * 0.86).clamp(0.0, 390.0),
            height: double.infinity,
            child: StatefulBuilder(
              builder: (dialogCtx, setDialogState) {
                _onCheckinStatusUpdated = () {
                  if (dialogCtx.mounted) {
                    setDialogState(() {});
                  }
                };
                return HomeServiceDrawer(
                  checkedIn: _checkedIn,
                  streakDays: _streakDays,
                  checkInLoading: _checkinStatusLoading && auth.isLoggedIn,
                  checkInError: _checkinStatusError && auth.isLoggedIn,
                  onRetryCheckIn: () => _ensureCheckinStatusLoaded(force: true),
                  showCheckInDot: _showCheckInDot,
                  announcements: _announcements,
                  unreadAnnouncements: _unreadAnnouncements,
                  waterSections:
                      context.read<WaterSectionProvider>().activeSections,
                  onCheckIn: () {
                    _closePanelThenOpen(dialogContext, _openCheckInCalendar);
                  },
                  onOpenToolbox: () {
                    _openPageKeepingPanel(const ToolboxScreen());
                  },
                  onOpenAnnouncements: _openAnnouncements,
                  onOpenCompetitions: () {
                    _openPageKeepingPanel(const CompetitionCenterScreen());
                  },
                  onOpenGrades: () {
                    _openGradeKeepingPanel();
                  },
                  onOpenExamSchedule: () {
                    _openPageKeepingPanel(const ExamScheduleScreen());
                  },
                  onOpenFeedback: () {
                    _openPageKeepingPanel(const FeedbackCenterScreen());
                  },
                  onOpenCourt: () {
                    if (!context.read<AuthProvider>().isLoggedIn) {
                      _openPageKeepingPanel(const LoginScreen());
                    } else {
                      _openPageKeepingPanel(const CourtHubScreen());
                    }
                  },
                  onOpenWaterSectionDirectory: () {
                    _openWaterSectionDirectoryKeepingPanel();
                  },
                  onOpenWaterSection: (WaterSection section) {
                    _openWaterSectionKeepingPanel(section);
                  },
                );
              },
            ),
          ),
        );

        // 按侧栏自身宽度滑动，卡片材质在过渡中保持稳定。
        return Align(
          alignment: Alignment.centerLeft,
          child: reduceMotion
              ? panel
              : SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(-1, 0),
                    end: Offset.zero,
                  ).chain(CurveTween(curve: AppMotion.incoming)).animate(
                        animation,
                      ),
                  child: panel,
                ),
        );
      },
      transitionBuilder: (_, __, ___, child) => child,
    );
    _onCheckinStatusUpdated = null;
  }

  Future<void> _openAnnouncements() async {
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => AnnouncementScreen(
          onAnnouncementRead: _handleAnnouncementRead,
        ),
      ),
    );
    if (mounted) await _loadAnnouncements();
  }

  void _handleAnnouncementRead(int announcementId) {
    if (!mounted) return;
    setState(() {
      _unreadAnnouncements.removeWhere((item) => item.id == announcementId);
    });
  }

  void _closePanelThenOpen(BuildContext dialogContext, VoidCallback openPage) {
    Navigator.of(dialogContext, rootNavigator: true).pop();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) openPage();
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final authProvider = context.watch<AuthProvider>();
    final themeProvider = context.watch<ThemeProvider>();
    final showCustomBackground = themeProvider.hasSeeThroughBackground ||
        themeProvider.hasImmersiveHero('home');

    final accountId = authProvider.user?.id;
    final accountSessionEpoch = _safeAccountSessionEpoch(authProvider);
    final accountChanged = _authInitialized &&
        (authProvider.isLoggedIn != _wasLoggedIn ||
            accountId != _lastAccountId ||
            accountSessionEpoch != _lastAccountSessionEpoch);

    if (accountChanged) {
      _wasLoggedIn = authProvider.isLoggedIn;
      _lastAccountId = accountId;
      _lastAccountSessionEpoch = accountSessionEpoch;
      _checkinStatusLoaded = false;
      _checkinStatusError = false;
      if (!authProvider.isLoggedIn) {
        _checkedIn = false;
        _streakDays = 0;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        // 登录/退出时清除关注信息流，避免跨账号数据残留
        context.read<PostProvider>().invalidateFollowingFeed();
        if (_currentConfig.supportsRemoteLoading &&
            _canLoadFeedMode(_feedMode)) {
          _refresh();
        }
        _ensureCheckinStatusLoaded();
        _loadAnnouncements();
        unawaited(_loadUnreadReplyNotifications());
      });
    }

    return Scaffold(
      backgroundColor: showCustomBackground
          ? Colors.transparent
          : AppThemeTokens.of(context).background,
      extendBodyBehindAppBar: true,
      body: LayoutBuilder(
        builder: (context, constraints) {
          // 380px 主栏 + 至少 460px 详情；首页 rail 占宽后按剩余空间判断。
          _useSplitLayout = constraints.maxWidth >= 840;
          final hasDetail = _selectedPost != null || _selectedUserId != null;
          return PopScope(
            canPop: _useSplitLayout || !hasDetail,
            onPopInvokedWithResult: (didPop, result) {
              if (!didPop && !_detailHandlesBack) _closeNarrowDetail();
            },
            child:
                _buildResponsiveLayout(isDark, constraints.maxWidth, hasDetail),
          );
        },
      ),
    );
  }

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
                    color: appCardDividerColor(context, isDark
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
                                AppThemeTokens.of(context).primary,
                            elevation: 2,
                            shape: const CircleBorder(),
                            child: Icon(
                              Icons.edit_rounded,
                              color: AppThemeTokens.of(context).onPrimary,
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
    setState(() {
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
    setState(() {
      _selectedPost = post;
      _selectedUserId = null;
      _selectedScrollToReplies = scrollToReplies;
    });
    if (scrollToReplies) {
      // PostDetailScreen 在 initState 读取 scrollToReplies 后重置，
      // 避免同帖重复打开时再次滚动。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _selectedScrollToReplies) {
          setState(() => _selectedScrollToReplies = false);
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
    final kind = feedKind.isEmpty ? (_currentRemoteSort ?? 'all') : feedKind;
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
    setState(() {
      _selectedPost = null;
      _selectedUserId = userId;
    });
  }

  // ── FEED-3 卡片操作菜单 ──────────────────────────────────────────

  Future<void> _handlePostAction(Post post, FeedPostAction action) async {
    final postProvider = context.read<PostProvider>();
    switch (action) {
      case FeedPostAction.notInterested:
        final source = _currentRemoteSort ?? 'all';
        final undo = await postProvider.markPostNotInterestedOptimistic(
          post,
          source: source,
        );
        if (undo == null) {
          _showFeedSnack('操作失败，请重试');
          return;
        }
        _showUndoSnackBar(
          message: '已减少此帖推荐',
          onUndo: () => unawaited(_undoFeedVisibility(undo)),
        );
      case FeedPostAction.hideAuthor:
        final undo = await postProvider.hideAuthorOptimistic(post.authorId);
        if (undo == null) {
          _showFeedSnack('操作失败，请重试');
          return;
        }
        _showUndoSnackBar(
          message: '已不再展示该用户',
          onUndo: () => unawaited(_undoFeedVisibility(undo)),
        );
      case FeedPostAction.report:
        showReportSheet(context, targetId: post.id, targetType: 'post');
      case FeedPostAction.edit:
        await _openEditPost(post);
      case FeedPostAction.delete:
        await _confirmDeletePost(post);
    }
  }

  Future<void> _openEditPost(Post post) async {
    if (post.isPoll) {
      await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => PollComposerScreen(editingPost: post),
        ),
      );
      return;
    }
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CreatePostScreen(
          boardId: post.boardId,
          defaultPostType: post.postType,
          editingPost: post,
        ),
      ),
    );
  }

  Future<void> _confirmDeletePost(Post post) async {
    if (!mounted) return;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AppAlertDialog(
        title: const Text('删除帖子'),
        content: const Text('删除后不可恢复，确定删除吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除', style: TextStyle(color: AppColors.danger)),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await context.read<PostProvider>().deletePost(post.id);
    }
  }

  void _showUndoSnackBar({
    required String message,
    required VoidCallback onUndo,
  }) {
    if (!mounted) return;
    AppFeedback.action(
      message,
      context: context,
      actionLabel: '撤销',
      onAction: onUndo,
    );
  }

  void _showFeedSnack(String message) {
    if (!mounted) return;
    AppFeedback.error(message, context: context);
  }

  Future<void> _undoFeedVisibility(FeedVisibilityUndo undo) async {
    final restored =
        await context.read<PostProvider>().undoFeedVisibility(undo);
    if (!restored && mounted) {
      AppFeedback.error('撤销失败，当前隐藏状态未改变', context: context);
    }
  }

  Widget _buildEmptyDetailState(bool isDark) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.forum_outlined,
            size: 80,
            color: isDark ? Colors.white24 : Colors.black12,
          ),
          const SizedBox(height: 16),
          Text(
            '点击左侧帖子查看详情',
            style: TextStyle(
              fontSize: 16,
              color: AppThemeTokens.of(context).textSecondary,
            ),
          ),
        ],
      ),
    );
  }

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
                        selected: _feedMode == config.key,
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
                  if (_showCheckInDot || _unreadAnnouncements.isNotEmpty)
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
      value: statusStyle.copyWith(statusBarColor: Colors.transparent),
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
                  constraints: const BoxConstraints(maxWidth: _homeFeedMaxWidth),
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

  Widget _buildFollowingDashboard(
      bool isDark, List<Post> posts, bool isFeedLoading) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('关注动态',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: AppThemeTokens.of(context).textPrimary)),
              GestureDetector(
                onTap: () {
                  setState(() => _followingExpanded = true);
                },
                child: Row(
                  children: [
                    Text('全部',
                        style: TextStyle(
                            fontSize: 14,
                            color: AppThemeTokens.of(context).textSecondary)),
                    Icon(Icons.chevron_right,
                        size: 16,
                        color: AppThemeTokens.of(context).textSecondary),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          if (posts.isEmpty && !isFeedLoading)
            AppCardSurface(
              height: 100,
              width: double.infinity,
              decoration: BoxDecoration(
                color: AppThemeTokens.of(context).card,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.1)
                        : Colors.grey.withValues(alpha: 0.2)),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('还没有关注动态',
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: AppThemeTokens.of(context).textPrimary)),
                  const SizedBox(height: 4),
                  Text('关注的人和版块有新动态时，会显示在这里',
                      style: TextStyle(
                          fontSize: 13,
                          color: AppThemeTokens.of(context).textSecondary)),
                ],
              ),
            )
          else if (posts.isNotEmpty)
            ...posts.take(2).toList().asMap().entries.map((entry) {
              final post = entry.value;
              final position = entry.key;
              return Padding(
                padding: EdgeInsets.zero,
                child: CommunityPostCard(
                  post: post,
                  postVariant: PostCardVariant.homeFeed,
                  onAuthorTap: _openUserInSplit,
                  onPostAction: (action) => _handlePostAction(post, action),
                  allowNotInterested: false,
                  onTap: () {
                    if (_useSplitLayout) {
                      _openPostInSplit(post,
                          feedKind: 'following', position: position);
                    } else {
                      _openFeedDetail(post,
                          sort: 'following', position: position);
                    }
                  },
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildCommunitySectionsGrid(bool isDark) {
    final sections = context.watch<WaterSectionProvider>().sections;
    final displaySections = sections.isNotEmpty
        ? sections
        : kWaterPostCategories
            .map((c) => WaterSection.fromLegacyCategory(c))
            .toList();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('社区版块',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: AppThemeTokens.of(context).textPrimary)),
              GestureDetector(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const WaterSectionDirectoryScreen(),
                    ),
                  );
                },
                child: Row(
                  children: [
                    Text('全部',
                        style: TextStyle(
                            fontSize: 14,
                            color: AppThemeTokens.of(context).textSecondary)),
                    Icon(Icons.chevron_right,
                        size: 16,
                        color: AppThemeTokens.of(context).textSecondary),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisExtent: 74,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
            ),
            itemCount: displaySections.length,
            itemBuilder: (context, index) {
              final section = displaySections[index];
              return GestureDetector(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          WaterCategoryFeedRoute.fromSection(section),
                    ),
                  );
                },
                child: AppCardSurface(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: AppThemeTokens.of(context).card,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.08)
                            : Colors.grey.withValues(alpha: 0.15)),
                  ),
                  child: Row(
                    children: [
                      SectionAvatar(
                        section: section,
                        size: 36,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              section.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.bold,
                                color: AppThemeTokens.of(context).textPrimary,
                              ),
                            ),
                            if (section.subtitle.isNotEmpty)
                              Text(
                                section.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color:
                                      AppThemeTokens.of(context).textSecondary,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 30),
        ],
      ),
    );
  }

  Widget _buildExpandedFollowingHeader(bool isDark) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Row(
        children: [
          IconButton(
            icon: Icon(Icons.arrow_back,
                color: AppThemeTokens.of(context).textPrimary),
            onPressed: () => setState(() => _followingExpanded = false),
          ),
          const SizedBox(width: 4),
          Text('关注动态',
              style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: AppThemeTokens.of(context).textPrimary)),
        ],
      ),
    );
  }

  // ---- 关注模式未登录占位 ----
  Widget _buildFollowingPlaceholder(bool isDark) {
    final surface = AppThemeTokens.of(context).card;
    final border =
        AppThemeTokens.of(context).divider;
    return Center(
      child: AppCardSurface(
        padding: const EdgeInsets.all(24),
        margin: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(AppShape.of(context).lg),
          border: Border.all(color: border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.login_rounded,
              size: 64,
              color: AppThemeTokens.of(context).textTertiary,
            ),
            const SizedBox(height: 16),
            Text(
              '登录后查看关注动态',
              style: TextStyle(
                fontSize: 18,
                color: AppThemeTokens.of(context).textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '关注感兴趣的同学，他们发布的内容会显示在这里',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: AppThemeTokens.of(context).textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: () => Navigator.pushNamed(context, '/login'),
              icon: const Icon(Icons.login, size: 18),
              label: const Text('去登录'),
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---- 关注模式已登录但无帖子 ----
  Widget _buildFollowingEmptyState(bool isDark) {
    final surface = AppThemeTokens.of(context).card;
    final border =
        AppThemeTokens.of(context).divider;
    return Center(
      child: AppCardSurface(
        padding: const EdgeInsets.all(24),
        margin: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(AppShape.of(context).lg),
          border: Border.all(color: border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.people_outline_rounded,
              size: 64,
              color: AppThemeTokens.of(context).textTertiary,
            ),
            const SizedBox(height: 16),
            Text(
              '还没有关注动态',
              style: TextStyle(
                fontSize: 18,
                color: AppThemeTokens.of(context).textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '关注的人和版块有新动态时，会显示在这里',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: AppThemeTokens.of(context).textSecondary,
              ),
            ),
            const SizedBox(height: 24),
            OutlinedButton.icon(
              onPressed: () {
                _openHomeServicePanel();
              },
              icon: const Icon(Icons.explore_outlined, size: 18),
              label: const Text('探索版块'),
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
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

  static const double _homeFeedMaxWidth = 680;
  static const double _homeTopBarHeight = 56;
  static const double _immersiveSearchHeight = 50;
  static const double _homeControlsHeight =
      _homeTopBarHeight + _immersiveSearchHeight;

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

  Widget _buildFeedContent(bool isDark, {required bool immersive}) {
    _scheduleRestoredScroll();
    final config = _currentConfig;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: _handleFeedSwipeStart,
      onHorizontalDragUpdate: _handleFeedSwipeUpdate,
      onHorizontalDragEnd: _handleFeedSwipe,
      onHorizontalDragCancel: () {
        _feedSwipeDx = 0;
        unawaited(_settleFeedMode(
          targetIndex: _feedTargetIndex,
          commit: false,
        ));
      },
      child: RefreshIndicator(
        edgeOffset: immersive
            ? MediaQuery.paddingOf(context).top + _homeControlsHeight
            : 0,
        onRefresh: () async {
          await _refresh();
          await _loadAnnouncements();
        },
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _homeFeedMaxWidth),
            child: _buildFeedModeList(
              isDark,
              config.key,
              config,
              config.remoteSort ?? 'all',
              immersive: immersive,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFeedModeList(
    bool isDark,
    String mode,
    FeedModeConfig config,
    String sort, {
    required bool immersive,
  }) {
    final feedList = Selector<
        PostProvider,
        ({
          List<Post> posts,
          bool isLoading,
          bool hasMore,
          String? error,
          int revision
        })>(
      selector: (context, postProvider) {
        return (
          posts: postProvider.postsFor(1, sort: sort),
          isLoading: postProvider.isLoadingFor(1, sort: sort),
          hasMore: postProvider.hasMoreFor(1, sort: sort),
          error: postProvider.errorFor(1, sort: sort),
          revision: postProvider.revisionFor(1, sort: sort),
        );
      },
      builder: (context, data, child) {
        final posts = data.posts;
        final isFeedLoading = data.isLoading;
        final feedHasMore = data.hasMore;
        final feedError = data.error;
        final visiblePosts = _resolveVisiblePosts(posts, mode);

        final explicitPinnedPosts =
            context.read<PostProvider>().pinnedPostsFor(1, sort: sort);
        final legacyPinnedPosts =
            visiblePosts.where((post) => post.isActivePinned).toList();
        final pinnedPosts = explicitPinnedPosts.isNotEmpty
            ? explicitPinnedPosts
            : legacyPinnedPosts;
        final pinnedIds = pinnedPosts.map((post) => post.id).toSet();
        final normalPosts = visiblePosts
            .where((post) => !pinnedIds.contains(post.id))
            .where((post) => !post.isActivePinned)
            .toList();

        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _feedMode != mode) return;
          _prefetchFeedImages(
            mode: mode,
            revision: data.revision,
            posts: normalPosts,
            limit: 2,
          );
        });

        return Stack(
          alignment: Alignment.topCenter,
          children: [
            NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                final nearNextViewport = notification.metrics.extentAfter <=
                    notification.metrics.viewportDimension * 1.5;
                if (nearNextViewport && !_feedPrefetchNearViewport) {
                  _feedPrefetchNearViewport = true;
                  _prefetchFeedImages(
                    mode: mode,
                    revision: data.revision,
                    posts: normalPosts,
                    limit: 4,
                  );
                } else if (!nearNextViewport) {
                  _feedPrefetchNearViewport = false;
                }
                final canLoadMore = mode != 'following' ||
                    context.read<AuthProvider>().isLoggedIn;
                if (config.supportsRemoteLoading &&
                    notification.metrics.pixels >=
                        notification.metrics.maxScrollExtent - 500 &&
                    feedHasMore &&
                    !isFeedLoading &&
                    canLoadMore) {
                  context.read<PostProvider>().loadPosts(
                        boardId: 1,
                        sort: sort,
                      );
                }
                return false;
              },
              child: CustomScrollView(
                key: PageStorageKey<String>('home-feed-scroll-$mode'),
                controller: _feedScrollControllers[mode],
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                slivers: [
                  ..._buildHomeHeaderSlivers(
                    isDark,
                    config,
                    immersive: immersive,
                  ),
                  // 未读回复属于当前账号的跨排序提醒，不应因用户停留在“综合”而消失。
                  if (_unreadReplyNotifications.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.md,
                          AppSpacing.xs,
                          AppSpacing.md,
                          0,
                        ),
                        child: ReplyNotificationReminder(
                          items: _unreadReplyNotifications,
                          totalCount: _unreadReplyCount,
                          onPressed: _handleUnreadReplyReminderPressed,
                        ),
                      ),
                    ),
                  if (mode == 'following' && !_followingExpanded) ...[
                    if (!context.read<AuthProvider>().isLoggedIn)
                      SliverToBoxAdapter(
                        child: _buildFollowingPlaceholder(isDark),
                      )
                    else
                      SliverToBoxAdapter(
                        child: _buildFollowingDashboard(
                            isDark, normalPosts, isFeedLoading),
                      ),
                    SliverToBoxAdapter(
                      child: _buildCommunitySectionsGrid(isDark),
                    ),
                  ] else ...[
                    if (mode == 'following' && _followingExpanded)
                      SliverToBoxAdapter(
                        child: _buildExpandedFollowingHeader(isDark),
                      ),
                    if (mode == 'following' &&
                        !context.read<AuthProvider>().isLoggedIn)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _buildFollowingPlaceholder(isDark),
                      )
                    else if (isFeedLoading && posts.isEmpty)
                      SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) => Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: _buildFeedSkeleton(isDark),
                          ),
                          childCount: 3,
                        ),
                      )
                    else if (feedError != null && posts.isEmpty)
                      SliverFillRemaining(
                        child: _buildEmptyState(
                          isDark,
                          title: '帖子加载失败',
                          subtitle: '检查网络后再试',
                          onRetry: _refresh,
                        ),
                      )
                    else if (pinnedPosts.isEmpty && normalPosts.isEmpty)
                      SliverFillRemaining(
                        child: mode == 'following'
                            ? _buildFollowingEmptyState(isDark)
                            : _buildEmptyState(
                                isDark,
                                title: _searchQuery.isNotEmpty
                                    ? '没有找到匹配帖子'
                                    : '暂无帖子',
                                subtitle: _searchQuery.isNotEmpty
                                    ? '目前只按帖子标题搜索，换个标题关键词试试'
                                    : '发布第一条帖子吧',
                                onRetry: _refresh,
                              ),
                      )
                    else ...[
                      if (pinnedPosts.isNotEmpty)
                        SliverToBoxAdapter(
                          child: PinnedPostSummaryBar(
                            posts: pinnedPosts,
                            isDark: isDark,
                            label: '置顶',
                            onOpenPost: (post) {
                              if (_useSplitLayout) {
                                _openPostInSplit(post);
                              } else {
                                Navigator.push(
                                  context,
                                  buildPostDetailRoute(post),
                                );
                              }
                            },
                          ),
                        ),
                      SliverList(
                        delegate: SliverChildBuilderDelegate((context, index) {
                          final post = normalPosts[index];
                          final isSelected = _selectedPost?.id == post.id &&
                              _selectedUserId == null &&
                              _useSplitLayout;
                          return Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Container(
                              decoration: isSelected
                                  ? BoxDecoration(
                                      borderRadius: BorderRadius.circular(20),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Theme.of(context)
                                              .primaryColor
                                              .withValues(alpha: 0.15),
                                          blurRadius: 20,
                                          spreadRadius: 2,
                                        ),
                                      ],
                                    )
                                  : null,
                              child: FeedExposureTracker(
                                post: post,
                                feedKind: sort,
                                position: index,
                                algorithmVersion:
                                    PostCacheService.expectedAlgorithmVersion(
                                  boardId: 1,
                                  sort: sort,
                                ),
                                sessionService: _feedSessionService,
                                eventService: _feedEventService,
                                child: ThemeOrnamented(
                                  slot: 'postCard',
                                  child: CommunityPostCard(
                                  post: post,
                                  postVariant: PostCardVariant.homeFeed,
                                  onAuthorTap: _openUserInSplit,
                                  onPostAction: (action) =>
                                      _handlePostAction(post, action),
                                  allowNotInterested: sort == 'all',
                                  onCommentTap: (commentPost) {
                                    if (_useSplitLayout) {
                                      _openPostInSplit(commentPost,
                                          scrollToReplies: true);
                                    } else {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => PostDetailScreen(
                                            postId: commentPost.id,
                                            isMarket: false,
                                            initialPost: commentPost,
                                            scrollToReplies: true,
                                          ),
                                        ),
                                      );
                                    }
                                  },
                                  onTap: () {
                                    if (_exitSearchInputMode()) {
                                      return;
                                    }
                                    if (_useSplitLayout) {
                                      _openPostInSplit(post,
                                          feedKind: sort, position: index);
                                    } else {
                                      _openFeedDetail(post,
                                          sort: sort, position: index);
                                    }
                                  },
                                ),
                                ),
                              ),
                            ),
                          );
                        }, childCount: normalPosts.length),
                      ),
                    ],
                  ],
                  if (isFeedLoading && posts.isNotEmpty)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 18),
                        child: Center(
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    ),
                  SliverToBoxAdapter(
                    child: SizedBox(height: _feedBottomInset(context)),
                  ),
                ],
              ),
            ),
            Positioned(
              // 落在吸顶的状态栏条 + 顶栏 + 搜索框下方。
              top: MediaQuery.paddingOf(context).top + _homeControlsHeight + 2,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 160),
                reverseDuration: const Duration(milliseconds: 160),
                switchInCurve: Curves.easeOut,
                switchOutCurve: Curves.easeIn,
                transitionBuilder: (child, animation) {
                  return AppSurfaceFadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, -0.15),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  );
                },
                child: _freshnessBannerVisible
                    ? _buildFreshnessBanner()
                    : const SizedBox.shrink(),
              ),
            ),
          ],
        );
      },
    );

    // Feed 是高频筛选路径：内容立即替换，不对帖子逐条重播 reveal。
    return feedList;
  }

  /// 让最后一条帖子完整停在底栏与 FAB 之上，避免悬浮操作遮挡正文。
  double _feedBottomInset(BuildContext context) {
    final themeProvider = context.read<ThemeProvider>();
    final hasBottomNav = !ResponsiveUtil.useSideNavigation(context);
    final bottomSafe = MediaQuery.paddingOf(context).bottom;
    if (!hasBottomNav) {
      return widget.onPublish != null
          ? bottomSafe + 52 + AppSpacing.xxl
          : AppSpacing.xxl;
    }

    // 标准底栏约 64，悬浮 Dock 为 64 高加 8 的底部留白。
    final bottomNavHeight = themeProvider.floatingNavBar ? 72.0 : 64.0;
    return bottomNavHeight + bottomSafe + 52 + AppSpacing.xl;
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
                    setState(() {});
                  },
                ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(
    bool isDark, {
    required String title,
    required String subtitle,
    VoidCallback? onRetry,
  }) {
    final surface = AppThemeTokens.of(context).card;
    final border =
        AppThemeTokens.of(context).divider;
    return Center(
      child: AppCardSurface(
        padding: const EdgeInsets.all(AppSpacing.xxl),
        margin: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(AppShape.of(context).lg),
          border: Border.all(color: border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.chat_bubble_outline,
              size: 64,
              color: AppThemeTokens.of(context).textTertiary,
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: TextStyle(
                fontSize: 18,
                color: AppThemeTokens.of(context).textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: AppThemeTokens.of(context).textSecondary,
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('刷新试试'),
                style: OutlinedButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFeedSkeleton(bool isDark) {
    final fill = AppThemeTokens.of(context).surfaceMuted;
    final border =
        AppThemeTokens.of(context).divider;
    Widget bar(double width, {double height = 12}) {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(AppShape.of(context).sm),
        ),
      );
    }

    return AppCardSurface(
      key: const ValueKey('feed-skeleton-card'),
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppThemeTokens.of(context).card,
        borderRadius: BorderRadius.circular(AppShape.of(context).lg),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
              ),
              const SizedBox(width: AppSpacing.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  bar(92),
                  const SizedBox(height: 6),
                  bar(64, height: 10)
                ],
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          bar(220, height: 18),
          const SizedBox(height: AppSpacing.sm),
          bar(double.infinity),
          const SizedBox(height: 6),
          bar(180),
          const SizedBox(height: AppSpacing.sm),
          Container(
            width: double.infinity,
            height: 92,
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(AppShape.of(context).md),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              bar(38, height: 10),
              bar(38, height: 10),
              bar(38, height: 10),
              bar(38, height: 10)
            ],
          ),
        ],
      ),
    );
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
            if (t > 0)
              ColoredBox(color: bar.withValues(alpha: bar.a * t)),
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

class CheckInSuccessDialog extends StatelessWidget {
  final int streakDays;
  final int earnedExp;

  const CheckInSuccessDialog({
    super.key,
    required this.streakDays,
    required this.earnedExp,
  });

  String buildMilestoneText(int days) {
    const milestones = [7, 14, 30, 50, 100, 180, 365];

    final next = milestones.firstWhere(
      (value) => value > days,
      orElse: () => 0,
    );

    if (next == 0) {
      return '已完成全部签到里程碑';
    }

    return '距离连续签到 $next 天还差 ${next - days} 天';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Dialog(
      elevation: 0,
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 32),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 304),
        child: AppCardSurface(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 16),
          decoration: BoxDecoration(
            color: AppThemeTokens.of(context).surfaceElevated,
            borderRadius: BorderRadius.circular(22),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: isDark ? 0.28 : 0.12,
                ),
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF3A3020) // theme: fixed — 签到奖励或异常状态的识别色
                      : const Color(0xFFFFF3DC), // theme: fixed — 签到奖励或异常状态的识别色
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.celebration_rounded,
                  size: 24,
                  color: AppColors.warning,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '签到成功',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppThemeTokens.of(context).textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '已连续签到',
                style: TextStyle(
                  fontSize: 13,
                  color: AppThemeTokens.of(context).textSecondary,
                ),
              ),
              const SizedBox(height: 2),
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '$streakDays',
                      style: const TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        color: AppColors.warning,
                        height: 1.0,
                      ),
                    ),
                    TextSpan(
                      text: ' 天',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color:
                            AppThemeTokens.of(context).textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Container(
                height: 38,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF31291D) // theme: fixed — 签到奖励或异常状态的识别色
                      : const Color(0xFFFFF6E6), // theme: fixed — 签到奖励或异常状态的识别色
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.bolt_rounded,
                      size: 16,
                      color: AppColors.warning,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '+$earnedExp',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppColors.warning,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '经验已到账',
                      style: TextStyle(
                        fontSize: 13,
                        color:
                            AppThemeTokens.of(context).textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                buildMilestoneText(streakDays),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: AppThemeTokens.of(context).textSecondary,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 42,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppThemeTokens.of(context).primary,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: const Text(
                    '继续保持',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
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
