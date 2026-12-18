part of '../shuitie_screen.dart';

class _ShuitieController extends ChangeNotifier {
  _ShuitieController(
      this._auth, this._posts, this._feedScrollControllers, this._runSearch) {
    final authProvider = _auth();
    _wasLoggedIn = authProvider.isLoggedIn;
    _lastAccountId = authProvider.user?.id;
    _lastAccountSessionEpoch = _safeAccountSessionEpoch(authProvider);
  }
  final AuthProvider Function() _auth;
  final PostProvider Function() _posts;
  final Map<String, ScrollController> _feedScrollControllers;
  final Future<void> Function(String) _runSearch;
  bool _active = true;

  @override
  void dispose() {
    _active = false;
    super.dispose();
  }

  void _change(VoidCallback update) {
    update();
    notifyListeners();
  }

  // 后台新鲜度探测：列表未在顶部时不直接覆写，显示“内容有更新”浮条。
  bool freshnessBannerVisible = false;
  String freshnessBannerLabel = '内容有更新';
  int? _lastAccountId;
  int _lastAccountSessionEpoch = 0;
  VoidCallback? onCheckinStatusUpdated;
  static const double _freshnessNearTopThreshold = 160;
  bool _refreshVisibleStateInFlight = false;
  List<model.Announcement> announcements = [];
  List<model.Announcement> unreadAnnouncements = [];
  List<UnreadReplyNotification> unreadReplyNotifications = [];
  int unreadReplyCount = 0;
  final Set<int> _openingUnreadReplyIds = <int>{};
  int _unreadReplyLoadSerial = 0;
  bool _wasLoggedIn = false;
  bool checkinStatusLoaded = false;
  bool checkinStatusLoading = false;
  bool checkinStatusError = false;
  String feedMode = kFeedModes[kDefaultFeedModeIndex].key; // 'all'
  String searchQuery = '';
  List<Post> searchResults = [];
  bool checkedIn = false;
  int streakDays = 0;
  FeedModeConfig get currentConfig =>
      kFeedModes.firstWhere((m) => m.key == feedMode);

  int get currentModeIndex => kFeedModes.indexWhere((m) => m.key == feedMode);

  String? get currentRemoteSort => currentConfig.remoteSort;

  bool get showCheckInDot => checkinStatusLoaded && !checkedIn;

  bool canLoadFeedMode(String mode) {
    if (mode != 'following') return true;
    return _auth().isLoggedIn;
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

  bool syncAccount(AuthProvider authProvider) {
    final accountId = authProvider.user?.id;
    final accountSessionEpoch = _safeAccountSessionEpoch(authProvider);
    final accountChanged = (authProvider.isLoggedIn != _wasLoggedIn ||
        accountId != _lastAccountId ||
        accountSessionEpoch != _lastAccountSessionEpoch);

    if (accountChanged) {
      _wasLoggedIn = authProvider.isLoggedIn;
      _lastAccountId = accountId;
      _lastAccountSessionEpoch = accountSessionEpoch;
      checkinStatusLoaded = false;
      checkinStatusError = false;
      if (!authProvider.isLoggedIn) {
        checkedIn = false;
        streakDays = 0;
      }
    }
    return accountChanged;
  }

  void reloadAccount() {
    // 登录/退出时清除关注信息流，避免跨账号数据残留
    _posts().invalidateFollowingFeed();
    if (currentConfig.supportsRemoteLoading && canLoadFeedMode(feedMode)) {
      refresh();
    }
    ensureCheckinStatusLoaded();
    loadAnnouncements();
    unawaited(_loadUnreadReplyNotifications());
  }

  void loadInitial() {
    final postProvider = _posts();
    final initialSort = currentRemoteSort;
    if (initialSort != null && canLoadFeedMode(feedMode)) {
      unawaited(postProvider
          .ensureInitialFeed(sort: initialSort)
          .whenComplete(postProvider.markInitialFeedDone));
    } else {
      postProvider.markInitialFeedDone();
    }
    ensureCheckinStatusLoaded();
    unawaited(_loadUnreadReplyNotifications());
  }

  void switchMode(String mode) {
    // 切换信息流时丢弃上一模式的暂存探测结果与浮条。
    final previousSort = currentRemoteSort;
    if (previousSort != null) {
      _posts().clearPendingFreshSnapshot(boardId: 1, sort: previousSort);
    }
    _refreshFeedMode(mode);
    feedMode = mode;
    freshnessBannerVisible = false;
  }

  void loadNext(String mode, String sort) {
    if (canLoadFeedMode(mode)) _posts().loadPosts(boardId: 1, sort: sort);
  }

  Future<void> refreshVisibleState() async {
    if (!_active ||
        currentHomeTabIndex.value != 0 ||
        _refreshVisibleStateInFlight) {
      return;
    }
    _refreshVisibleStateInFlight = true;
    try {
      if (currentConfig.supportsRemoteLoading && canLoadFeedMode(feedMode)) {
        await _probeFeedFreshness();
      }
      if (!_active || currentHomeTabIndex.value != 0) return;
      await Future.wait([
        loadAnnouncements(),
        _loadUnreadReplyNotifications(),
        ensureCheckinStatusLoaded(force: true),
      ]);
    } finally {
      _refreshVisibleStateInFlight = false;
    }
  }

  void handleReplyNotificationStateChanged() {
    final change = ReplyNotificationState.instance.lastChange;
    if (change == null) return;
    final authProvider = _auth();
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

  Future<void> loadAnnouncements() async {
    final authProvider = _auth();
    final sessionGeneration = authProvider.sessionGeneration;
    final unreadFuture = readUnreadAnnouncements(authProvider);
    try {
      final all = await readAnnouncements(authProvider.dio);
      final loadedUnread = await unreadFuture;
      final unread = authProvider.isLoggedIn &&
              authProvider.sessionGeneration == sessionGeneration
          ? loadedUnread
          : <model.Announcement>[];
      if (!_active) return;
      _change(() {
        announcements = all;
        unreadAnnouncements = unread;
      });
    } catch (e) {
      debugPrint('加载公告失败: $e');
    }
  }

  void _refreshFeedMode(String mode) {
    if (!canLoadFeedMode(mode)) return;

    final config = kFeedModes.firstWhere((m) => m.key == mode);
    if (!config.supportsRemoteLoading || config.remoteSort == null) return;
    final sort = config.remoteSort!;
    final postProvider = _posts();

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

  List<Post> resolveVisiblePosts(List<Post> posts, String mode) {
    if (searchQuery.isNotEmpty) return searchResults;

    // UX-2.8：排序/过滤权威在服务端（sort=time/all/featured/following）。
    // 客户端只做原样透传，不再做 3 天过滤、take(12) 或 createdAt 二次排序，
    // 避免“最新”时间线与服务端不一致。
    return posts;
  }

  Future<void> refresh() async {
    if (!currentConfig.supportsRemoteLoading) return;
    if (!canLoadFeedMode(feedMode)) return;
    final modeAtStart = feedMode;
    final sortAtStart = currentRemoteSort;
    if (sortAtStart == null) return;
    final postProvider = _posts();
    await Future.wait([
      postProvider.refresh(boardId: 1, sort: sortAtStart),
      _loadUnreadReplyNotifications(),
    ]);
    if (!_active) return;
    // 如果在刷新期间用户已切换了模式，丢弃本次结果，避免数据污染
    if (feedMode != modeAtStart) return;
    if (searchQuery.isNotEmpty) {
      await _runSearch(searchQuery);
    }
  }

  Future<void> _loadUnreadReplyNotifications() async {
    final requestSerial = ++_unreadReplyLoadSerial;
    final authProvider = _auth();
    if (!authProvider.isLoggedIn) {
      if (_active &&
          (unreadReplyNotifications.isNotEmpty || unreadReplyCount != 0)) {
        _change(() {
          unreadReplyNotifications = [];
          unreadReplyCount = 0;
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
      if (!_active ||
          requestSerial != _unreadReplyLoadSerial ||
          !session.isCurrent(authProvider) ||
          ReplyNotificationState.instance.version != syncVersion) {
        return;
      }
      _change(() {
        unreadReplyNotifications = page.items;
        unreadReplyCount = page.count;
      });
    } catch (error) {
      debugPrint('加载未读回复失败: $error');
      // 保留上一次成功状态。首次加载若失败则保持空状态，无需额外清空。
    }
  }

  void _removeUnreadReply(int notificationId) {
    if (!_active) return;
    final nextItems = unreadReplyNotifications
        .where((item) => item.id != notificationId)
        .toList(growable: false);
    final wasPresent = nextItems.length != unreadReplyNotifications.length;
    if (!wasPresent) {
      // 重复进入已读历史不能再扣减其他回复；分页外的通知向服务端校准。
      if (unreadReplyCount > 0) unawaited(_loadUnreadReplyNotifications());
      return;
    }
    _change(() {
      unreadReplyNotifications = nextItems;
      unreadReplyCount = unreadReplyCount > 0 ? unreadReplyCount - 1 : 0;
    });
  }

  void _clearUnreadReplies() {
    if (!_active ||
        (unreadReplyNotifications.isEmpty && unreadReplyCount == 0)) {
      return;
    }
    _change(() {
      unreadReplyNotifications = [];
      unreadReplyCount = 0;
    });
  }

  Future<void> markAllUnreadRepliesRead(
    AuthProvider auth,
    PublishSessionScope session,
  ) async {
    if (!_active || !auth.isLoggedIn) {
      throw const PublishSessionChanged();
    }
    session.ensure(
        userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch);
    await ReplyNotificationService(auth.dio,
            recipientUserId: session.accountId,
            isCurrentSession: () => session.owns(
                userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch))
        .markAllRead(repliesOnly: true, session: session);
    if (!_active ||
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

  Future<void> openUnreadReply(
      UnreadReplyNotification item,
      Future<void> Function(Post) open,
      void Function(String, {bool isError}) feedback) async {
    if (_openingUnreadReplyIds.contains(item.id)) return;
    _openingUnreadReplyIds.add(item.id);
    final authProvider = _auth();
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
      final response =
          await CommunityRepository(authProvider.dio).replyTarget(item.postId);
      if (!notificationSession.isCurrent(authProvider)) {
        return;
      }
      if (response.statusCode != 200 ||
          response.data is! Map<String, dynamic>) {
        throw StateError('帖子响应格式错误');
      }
      final post = Post.fromJson(response.data as Map<String, dynamic>);
      if (!_active) return;
      await open(post);
      if (_active) unawaited(_loadUnreadReplyNotifications());
    } on DioException catch (error) {
      if (!(_active && notificationSession.isCurrent(authProvider))) {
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
          if (!(_active && notificationSession.isCurrent(authProvider))) {
            return;
          }
          ReplyNotificationState.instance.markRead(
            accountId: accountId,
            sessionGeneration: authProvider.sessionGeneration,
            notificationId: item.id,
          );
          if (_active) {
            feedback('原帖已删除，已移除提醒');
          }
        } catch (markError) {
          debugPrint('消费失效回复通知失败: $markError');
          if ((_active && notificationSession.isCurrent(authProvider))) {
            feedback('原帖已删除，但提醒清理失败', isError: true);
          }
        }
      } else {
        feedback('打开帖子失败，请稍后重试', isError: true);
      }
    } catch (error) {
      debugPrint('打开回复所属帖子失败: $error');
      if (_active) {
        feedback('打开帖子失败，请稍后重试', isError: true);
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
    return _active &&
        authProvider.isLoggedIn &&
        authProvider.user?.id == accountId &&
        authProvider.sessionGeneration == sessionGeneration;
  }

  /// 后台自动刷新语义：先探测，不打断阅读。
  ///
  /// 用户接近顶部时温和应用（与手动刷新同一条路径）；
  /// 已向下浏览时只暂存快照并显示“内容有更新”浮条，由用户决定何时应用。
  Future<void> _probeFeedFreshness() async {
    if (!currentConfig.supportsRemoteLoading) return;
    if (!canLoadFeedMode(feedMode)) return;
    final modeAtStart = feedMode;
    final sortAtStart = currentRemoteSort;
    if (sortAtStart == null) return;
    final postProvider = _posts();

    final controller = _feedScrollControllers[modeAtStart];
    final nearTop = controller?.hasClients != true ||
        controller!.offset < _freshnessNearTopThreshold;
    if (nearTop) {
      await refresh();
      return;
    }

    final result = await postProvider.probeFreshness(
      boardId: 1,
      sort: sortAtStart,
    );
    if (!_active || result == null) return;
    if (feedMode != modeAtStart) {
      // 探测期间用户切换了信息流：丢弃暂存，避免陈旧快照被误应用。
      postProvider.clearPendingFreshSnapshot(boardId: 1, sort: sortAtStart);
      return;
    }
    _change(() {
      freshnessBannerVisible = true;
      // “最新”信息流的新增数量可信；其它排序可能变化，保守只提示有更新。
      freshnessBannerLabel = modeAtStart == 'new' && result.newPostCount > 0
          ? '有 ${result.newPostCount} 条新内容'
          : '内容有更新';
    });
  }

  Future<void> applyFreshnessBanner() async {
    final sortAtStart = currentRemoteSort;
    if (sortAtStart == null) return;
    final postProvider = _posts();
    final applied = await postProvider.applyPendingFreshSnapshot(
      boardId: 1,
      sort: sortAtStart,
    );
    if (!_active) return;
    if (applied) {
      final controller = _feedScrollControllers[feedMode];
      if (controller?.hasClients == true) {
        controller!.jumpTo(0);
      }
    }
    _change(() {
      freshnessBannerVisible = false;
    });
  }

  Future<void> ensureCheckinStatusLoaded({bool force = false}) async {
    if (checkinStatusLoading) return;
    if (!force && checkinStatusLoaded) return;

    checkinStatusLoading = true;
    checkinStatusError = false;
    onCheckinStatusUpdated?.call();
    try {
      final succeeded = await _loadCheckinStatus();
      if (_active) {
        if (succeeded) {
          checkinStatusLoaded = true;
          checkinStatusError = false;
        } else {
          checkinStatusLoaded = false;
          checkinStatusError = true;
        }
      }
    } finally {
      checkinStatusLoading = false;
      onCheckinStatusUpdated?.call();
    }
  }

  Future<bool> _loadCheckinStatus() async {
    final auth = _auth();
    if (!auth.isLoggedIn) return false;
    final accountEpoch = _safeAccountSessionEpoch(auth);
    final accountId = auth.user?.id;
    try {
      final resp = await CommunityRepository(auth.dio).checkInStatus();
      if (resp.statusCode != 200 || !_active) {
        return false;
      }
      if (_safeAccountSessionEpoch(auth) != accountEpoch ||
          auth.user?.id != accountId) {
        return false;
      }
      _change(() {
        checkedIn = resp.data['checked_in'] ?? false;
        streakDays = resp.data['streak_days'] ?? 0;
      });
      onCheckinStatusUpdated?.call();
      return true;
    } catch (_) {
      return false;
    }
  }
}
