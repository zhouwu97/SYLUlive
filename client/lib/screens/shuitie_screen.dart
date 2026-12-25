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
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_bootstrap.dart';
import '../config/api_constants.dart';
import '../models/water_section.dart';
import '../config/water_post_taxonomy.dart';
import '../widgets/water_section/section_avatar.dart';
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

import '../models/announcement.dart' as model;
import '../models/post.dart';
import '../models/unread_reply_notification.dart';
import '../providers/auth_provider.dart';
import '../services/announcement_reader.dart';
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
import '../widgets/glass_capsule.dart';
import '../widgets/post_media/post_media_view.dart';
import '../widgets/feed/feed_exposure_tracker.dart';
import '../widgets/feed/feed_post_action_menu.dart';
import '../widgets/report_sheet.dart';
import '../widgets/reply_notification_reminder.dart';
import 'poll/poll_center_screen.dart';
import 'announcement_screen.dart';
import 'create_post_screen.dart';
import 'poll/poll_composer_screen.dart';
import 'check_in_calendar_screen.dart';
import 'competition_center_screen.dart';
import 'edu_grade_screen.dart';
import 'exam_schedule_screen.dart';
import 'feedback/feedback_center_screen.dart';
import 'login_screen.dart';
import 'post_detail_screen.dart';
import 'poll/poll_detail_screen.dart';
import 'notifications_screen.dart';
import 'search_results_screen.dart';
import 'water_section_directory_screen.dart';
import 'toolbox_screen.dart';
import 'user_home_screen.dart';
import 'water_category_feed_route.dart';
import '../features/community/community_repository.dart';
import '../theme/app_haptics.dart';
import 'package:shenliyuan/widgets/motion/loading_motion.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';

part 'shuitie/controller.dart';
part 'shuitie/service_drawer.dart';
part 'shuitie/split_detail.dart';
part 'shuitie/post_actions.dart';
part 'shuitie/feed_toolbar.dart';
part 'shuitie/following.dart';
part 'shuitie/feed_header.dart';
part 'shuitie/feed_list.dart';
part 'shuitie/check_in_success_dialog.dart';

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

const double _homeFeedMaxWidth = 680;
const double _homeTopBarHeight = 52;
const double _homeControlsHeight = _homeTopBarHeight;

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

  /// 左右滑动或点标签时，从哪个列表滑到哪个列表；停稳后为空，只留当前列表。
  ({int from, int to})? _feedSlide;
  final _feedPagerKey = GlobalKey();
  double _feedVisualIndexValue = kDefaultFeedModeIndex.toDouble();
  late final ValueNotifier<double> _feedVisualIndexListenable;
  double _feedSwipeStartVisualIndex = kDefaultFeedModeIndex.toDouble();
  double _feedSwipeDx = 0;
  double? _pendingRestoredScrollOffset;

  // 桌面分屏模式：评论入口请求打开详情时滚到评论区。
  bool _selectedScrollToReplies = false;
  Timer? _announcementDelayTimer;
  VoidCallback? _unregisterResumeRefresh;
  bool _followingExpanded = false;

  /// 本次打开过的列表。
  final _openedFeedPages = <int>{};
  Post? _selectedPost;
  int? _selectedUserId;
  bool _detailHandlesBack = false;

  // FEED-3 桌面分屏：当前打开帖子的 open/dwell 归因上下文。
  _SplitOrigin? _splitOrigin;

  static const _feedTriggerDistance = 72.0;
  static const _feedTriggerVelocity = 520.0;

  double get _feedVisualIndex => _feedVisualIndexValue;

  void _setFeedVisualIndex(double value) {
    _feedVisualIndexValue =
        value.clamp(0.0, (kFeedModes.length - 1).toDouble());
    _feedVisualIndexListenable.value = _feedVisualIndexValue;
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

    _feed = _ShuitieController(() => context.read<AuthProvider>(),
        () => context.read<PostProvider>(), _feedScrollControllers)
      ..addListener(_onFeedChanged);
    _feedImagePrefetchCoordinator = ImagePrefetchCoordinator();
    _feedVisualIndexListenable =
        ValueNotifier<double>(_feed.currentModeIndex.toDouble());

    WidgetsBinding.instance.addObserver(this);
    currentHomeTabIndex.addListener(_handleHomeTabVisibilityChanged);
    _unregisterResumeRefresh =
        AppResumeCoordinator.instance.registerVisibleRefresh(
      _feed.refreshVisibleState,
      isVisible: () => currentHomeTabIndex.value == 0,
    );
    ReplyNotificationState.instance
        .addListener(_feed.handleReplyNotificationStateChanged);
    _feedSwitchController = AnimationController(
      vsync: this,
      duration: AppMotion.tab,
    )..addListener(_handleFeedSettleTick);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _restoreCommunityState();
      if (!mounted) return;

      _feed.loadInitial();

      // 预热水帖版块缓存，供服务抽屉使用
      context.read<WaterSectionProvider>().loadSections();

      // 延迟加载其他非核心数据
      _announcementDelayTimer = Timer(const Duration(seconds: 3), () {
        if (mounted && currentHomeTabIndex.value == 0) {
          unawaited(_feed.loadAnnouncements());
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
    unawaited(_feed.refreshVisibleState());
  }

  Future<void> _restoreCommunityState() async {
    final validModes = kFeedModes.map((mode) => mode.key).toSet();
    final state = await RootPageStateStore.instance.readCommunityFeedState(
      validModes: validModes,
    );
    if (!mounted || state == null || !_feed.canLoadFeedMode(state.mode)) {
      return;
    }
    setState(() {
      _feed.feedMode = state.mode;
      _pendingRestoredScrollOffset = state.scrollOffset;
    });
    _setFeedVisualIndex(_feed.currentModeIndex.toDouble());
    _scheduleRestoredScroll();
  }

  Future<void> _persistCommunityState({String? mode}) async {
    final currentMode = mode ?? _feed.feedMode;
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
      final controller = _feedScrollControllers[_feed.feedMode];
      if (controller?.hasClients != true) return;
      final position = controller!.position;
      if (offset > 0 && position.maxScrollExtent <= 0) return;
      controller.jumpTo(offset.clamp(0, position.maxScrollExtent).toDouble());
      _pendingRestoredScrollOffset = null;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    currentHomeTabIndex.removeListener(_handleHomeTabVisibilityChanged);
    _unregisterResumeRefresh?.call();
    ReplyNotificationState.instance
        .removeListener(_feed.handleReplyNotificationStateChanged);
    _announcementDelayTimer?.cancel();
    _announcementDelayTimer = null;
    _feedImagePrefetchCoordinator.invalidate();
    unawaited(_persistCommunityState());

    for (final controller in _feedScrollControllers.values) {
      controller.dispose();
    }

    _feedSwitchController
      ..removeListener(_handleFeedSettleTick)
      ..dispose();
    _feedVisualIndexListenable.dispose();
    _feedEventService.dispose();

    _feed.dispose();
    super.dispose();
  }

  void _handleFeedSettleTick() {
    final animation = _feedSettleAnimation;
    if (animation == null || !mounted) return;
    _setFeedVisualIndex(animation.value);
  }

  /// 顶部指示条和列表共用这一个位置。
  Future<void> _animateFeedIndicatorTo(
    int targetIndex, {
    double? begin,
  }) async {
    final start = (begin ?? _feedVisualIndex).clamp(
      0.0,
      (kFeedModes.length - 1).toDouble(),
    );
    final distance = (targetIndex - start).abs();
    if (MediaQuery.disableAnimationsOf(context) || distance < .001) {
      _feedSwitchController.stop();
      _feedSettleAnimation = null;
      _setFeedVisualIndex(targetIndex.toDouble());
      _endFeedSlide();
      return;
    }
    _feedSwitchController.stop();
    // 手已经拖过一段时按剩余距离缩短，接得上松手前的速度。
    _feedSwitchController.duration = _feedSlide == null
        ? AppMotion.tab
        : AppMotion.page * distance.clamp(.5, 1.0);
    final animation = Tween<double>(
      begin: start,
      end: targetIndex.toDouble(),
    ).animate(CurvedAnimation(
      parent: _feedSwitchController,
      curve: AppMotion.standard,
    ));
    _feedSettleAnimation = animation;
    _setFeedVisualIndex(start);
    try {
      await _feedSwitchController.forward(from: 0).orCancel;
    } on TickerCanceled {
      return;
    }
    if (!mounted || !identical(animation, _feedSettleAnimation)) return;
    _setFeedVisualIndex(targetIndex.toDouble());
    _endFeedSlide();
  }

  void _endFeedSlide() {
    if (_feedSlide != null) setState(() => _feedSlide = null);
  }

  double get _feedPagerWidth =>
      _feedPagerKey.currentContext?.size?.width ??
      MediaQuery.sizeOf(context).width;

  Future<void> _changeFeedMode(String mode) async {
    if (_feed.feedMode == mode) return;
    final newIndex = kFeedModes.indexWhere((m) => m.key == mode);
    if (newIndex < 0) return;
    AppHaptics.tick();
    final startVisual = _feedVisualIndex;
    final oldIndex = _feed.currentModeIndex;
    // 惯性还没停就点标签：停在眼前的位置，切回来才对得上。
    final leaving = _feedScrollControllers[_feed.feedMode]!;
    if (leaving.hasClients) leaving.jumpTo(leaving.offset);
    unawaited(_persistCommunityState());

    _feed.switchMode(mode);
    _feedImagePrefetchCoordinator.invalidate();
    setState(() {
      _feedSlide = (from: oldIndex, to: newIndex);
      _feedTargetIndex = null;
      _feedPrefetchNearViewport = false;
    });

    await _animateFeedIndicatorTo(newIndex, begin: startVisual);
    unawaited(_persistCommunityState());
  }

  Future<void> _handleUnreadReplyReminderPressed() async {
    final items =
        List<UnreadReplyNotification>.of(_feed.unreadReplyNotifications);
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
      totalCount: _feed.unreadReplyCount,
      onMarkAllRead: () => _feed.markAllUnreadRepliesRead(auth, session),
      onSelected: (item) {
        if (!session.owns(
            userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
          return;
        }

        unawaited(_feed.openUnreadReply(item, (post) async {
          await Navigator.of(context)
              .push(buildPostDetailRoute(post, targetReplyId: item.relatedId));
        },
            (message, {isError = false}) =>
                AppFeedback.showSnackBar(context, message, isError: isError)));
      },
    );
  }

  void _handleFeedSwipeStart(DragStartDetails details) {
    _feedSwitchController.stop();
    _feedSwipeStartVisualIndex = _feed.currentModeIndex.toDouble();
    // 上一次切换还没停稳就又按住：从现在的位置接着拖。
    final rest = _feedVisualIndex - _feedSwipeStartVisualIndex;
    _feedSwipeDx = rest.abs() < 1 ? -rest * _feedPagerWidth : 0;
    _dragFeedTo(_feedSwipeDx);
  }

  void _handleFeedSwipeUpdate(DragUpdateDetails details) {
    _feedSwipeDx += details.primaryDelta ?? 0;
    _dragFeedTo(_feedSwipeDx);
  }

  void _dragFeedTo(double dx) {
    final targetIndex = _targetFeedIndexForDx(dx);
    _feedTargetIndex = targetIndex;
    if (targetIndex == null) {
      _setFeedVisualIndex(_feedSwipeStartVisualIndex);
      _endFeedSlide();
      return;
    }
    final slide = (from: _feed.currentModeIndex, to: targetIndex);
    if (_feedSlide != slide) setState(() => _feedSlide = slide);
    _setFeedVisualIndex(
      _feedSwipeStartVisualIndex - (dx / _feedPagerWidth).clamp(-1.0, 1.0),
    );
  }

  Future<void> _handleFeedSwipe(DragEndDetails details) async {
    final velocity = details.primaryVelocity ?? 0;
    final nextIndex = _targetFeedIndexForDx(_feedSwipeDx);
    // 甩动以方向为准：拖过去又往回甩就是不换。
    final shouldSwitch = nextIndex != null &&
        (velocity.abs() >= _feedTriggerVelocity
            ? velocity.sign == _feedSwipeDx.sign
            : _feedSwipeDx.abs() >= _feedTriggerDistance);
    _feedSwipeDx = 0;

    if (shouldSwitch) {
      await _changeFeedMode(kFeedModes[nextIndex].key);
    } else {
      await _animateFeedIndicatorTo(_feed.currentModeIndex);
      _feedTargetIndex = null;
    }
  }

  int? _targetFeedIndexForDx(double dx) {
    if (dx == 0) return null;
    final currentIndex = _feed.currentModeIndex;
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
    if (commit &&
        targetIndex != null &&
        targetIndex != _feed.currentModeIndex) {
      await _changeFeedMode(kFeedModes[targetIndex].key);
      return;
    }
    await _animateFeedIndicatorTo(_feed.currentModeIndex);
    _feedTargetIndex = null;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final authProvider = context.watch<AuthProvider>();
    final themeProvider = context.watch<ThemeProvider>();
    final showCustomBackground = themeProvider.hasSeeThroughBackground ||
        themeProvider.hasImmersiveHero('home');

    if (_feed.syncAccount(authProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _feed.reloadAccount();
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

  late final _ShuitieController _feed;
  void _onFeedChanged() => setState(() {});
  void _redraw(VoidCallback update) => setState(update);
}
