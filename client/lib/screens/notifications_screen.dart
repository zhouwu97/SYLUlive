import 'package:shenliyuan/widgets/app_card.dart';
import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../widgets/app_page_background.dart';
import '../providers/auth_provider.dart';
import '../providers/theme_provider.dart';
import '../models/startup_destination.dart';
import '../services/root_page_state_service.dart';
import '../utils/app_navigator.dart';
import '../widgets/glass_container.dart';
import '../widgets/cached_avatar.dart';
import '../config/api_constants.dart';
import '../utils/app_feedback.dart';
import '../models/post.dart';
import '../utils/post_route.dart';
import '../services/reply_notification_service.dart';
import '../services/reply_notification_session.dart';
import '../services/reply_notification_state.dart';
import '../services/publish_session_scope.dart';
import 'my_content_screen.dart';
import 'post_detail_screen.dart';
import 'court_screen.dart';
import 'lottery_screen.dart';
import 'feedback/feedback_detail_screen.dart';
import '../features/theme_pack/admin_theme_review_screen.dart';
import '../features/theme_pack/theme_submission_screen.dart';
import '../features/campus_cats/campus_cats_screen.dart';

@visibleForTesting
bool canLoadMoreNotifications({
  required bool hasMore,
  required bool isLoading,
  required bool isRefreshing,
  required bool isLoadingMore,
  required String? nextCursor,
}) {
  return hasMore &&
      !isLoading &&
      !isRefreshing &&
      !isLoadingMore &&
      nextCursor != null;
}

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen>
    with RouteAware, WidgetsBindingObserver {
  PageRoute<dynamic>? _subscribedRoute;
  List<Map<String, dynamic>> _notifications = [];
  final Set<int> _openingNotificationIds = <int>{};
  final ScrollController _scrollController = ScrollController();
  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _isLoadingMore = false;
  bool _isMarkingAllRead = false;
  bool _hasMore = false;
  bool _hasServerUnread = false;
  int? _checkingUnreadFor;
  Timer? _unreadTimer;
  String? _nextCursor;
  String? _errorMessage;
  String? _loadMoreError;
  int _requestGeneration = 0;
  late final AuthProvider _auth;
  int? _notificationAccountId;
  int? _notificationAccountEpoch;

  bool get _hasLoadedUnread => _notifications.any((n) => n['is_read'] != true);
  bool get _showReadAction =>
      _isMarkingAllRead || _hasServerUnread || _hasLoadedUnread;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<dynamic> && !identical(route, _subscribedRoute)) {
      if (_subscribedRoute != null) {
        appRouteObserver.unsubscribe(this);
      }
      _subscribedRoute = route;
      appRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPush() {
    _saveCurrentPageAsLastPage();
  }

  @override
  void didPop() {
    final auth = context.read<AuthProvider>();
    final accountId = auth.user?.id;
    if (auth.isLoggedIn && accountId != null) {
      ReplyNotificationState.instance.requestRefresh(
        accountId: accountId,
        sessionGeneration: auth.sessionGeneration,
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _unreadTimer?.cancel();
    ReplyNotificationState.instance.removeListener(_onNotificationChange);
    _auth.removeListener(_handleAuthSessionChanged);
    _scrollController.dispose();
    if (_subscribedRoute != null) {
      appRouteObserver.unsubscribe(this);
    }
    super.dispose();
  }

  /// 仅在 `lastPage` 模式下，把通知中心保存为 lastPage。
  /// 最佳努力：读取失败（如测试用 Fake Provider）时静默跳过，不打断页面。
  void _saveCurrentPageAsLastPage() {
    try {
      final theme = context.read<ThemeProvider>();
      if (theme.startupDestination != StartupDestinationMode.lastPage) return;
      final accountId = context.read<AuthProvider>().user?.id;
      if (accountId == null || accountId <= 0) return;
      unawaited(RootPageStateStore.instance.saveLastPage(
        RestorablePageState(
          type: RestorablePageType.notification,
          arguments: <String, dynamic>{
            'underlyingRootTab': currentHomeTabIndex.value,
          },
          accountId: accountId,
        ),
      ));
    } catch (_) {
      // 忽略：不影响正常浏览。
    }
  }

  @override
  void initState() {
    super.initState();
    _auth = context.read<AuthProvider>();
    _notificationAccountId = _auth.user?.id;
    _notificationAccountEpoch = _auth.accountSessionEpoch;
    _auth.addListener(_handleAuthSessionChanged);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addObserver(this);
    ReplyNotificationState.instance.addListener(_onNotificationChange);
    // 未开启远程推送的账号也能发现新通知，仅在可见且缺少入口时查询轻量计数。
    _unreadTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _checkForNewNotifications(),
    );
    _loadReplies();
  }

  void _handleAuthSessionChanged() {
    if (_notificationAccountId == _auth.user?.id &&
        _notificationAccountEpoch == _auth.accountSessionEpoch) {
      return;
    }
    _notificationAccountId = _auth.user?.id;
    _notificationAccountEpoch = _auth.accountSessionEpoch;
    _requestGeneration++;
    setState(() {
      _notifications = [];
      _isMarkingAllRead = false;
      _hasServerUnread = false;
      _hasMore = false;
      _nextCursor = null;
    });
    unawaited(_loadReplies());
  }

  @override
  void didPopNext() => _checkForNewNotifications();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkForNewNotifications();
  }

  void _checkForNewNotifications() {
    if (!mounted ||
        _showReadAction ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        ModalRoute.isCurrentOf(context) != true ||
        !TickerMode.valuesOf(context).enabled) {
      return;
    }
    unawaited(_checkUnreadCount(refreshList: true));
  }

  void _onNotificationChange() {
    final change = ReplyNotificationState.instance.lastChange;
    if (change == null ||
        change.type != ReplyNotificationStateChangeType.refreshRequested ||
        change.accountId != _auth.user?.id ||
        change.sessionGeneration != _auth.sessionGeneration) {
      return;
    }
    _checkForNewNotifications();
  }

  Future<void> _checkUnreadCount({bool refreshList = false}) async {
    final generation = _requestGeneration;
    if (!_auth.isLoggedIn ||
        _isMarkingAllRead ||
        _checkingUnreadFor == generation) {
      return;
    }
    final session = ReplyNotificationSession.capture(_auth);
    _checkingUnreadFor = generation;
    try {
      final response = await _auth.dio.get('/user/notifications/unread_count');
      if (!mounted ||
          generation != _requestGeneration ||
          _isMarkingAllRead ||
          !_isCurrentSession(_auth, session)) {
        return;
      }
      final data = response.data;
      final count = data is Map ? _parseInt(data['count']) : null;
      if (count == null) return;
      final hasUnread = count > 0;
      final newlyDiscovered = hasUnread && !_showReadAction;
      if (_hasServerUnread != hasUnread) {
        setState(() => _hasServerUnread = hasUnread);
      }
      if (newlyDiscovered &&
          refreshList &&
          (!_scrollController.hasClients || _scrollController.offset <= 0)) {
        unawaited(_loadReplies());
      }
    } on DioException {
      // 计数暂不可用时，列表内已确认的未读仍可操作。
    } finally {
      if (_checkingUnreadFor == generation) _checkingUnreadFor = null;
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients ||
        !canLoadMoreNotifications(
          hasMore: _hasMore,
          isLoading: _isLoading,
          isRefreshing: _isRefreshing,
          isLoadingMore: _isLoadingMore,
          nextCursor: _nextCursor,
        )) {
      return;
    }
    if (_scrollController.position.extentAfter < 480) {
      unawaited(_loadReplies(loadMore: true));
    }
  }

  int? _notificationId(Map<String, dynamic> notification) {
    final raw = notification['id'];
    if (raw is int) return raw;
    return int.tryParse(raw?.toString() ?? '');
  }

  int? _parseInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }

  Future<void> _loadReplies({bool loadMore = false}) async {
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isRefreshing = false;
          _isLoadingMore = false;
          _notifications = [];
          _nextCursor = null;
          _hasMore = false;
          _errorMessage = null;
        });
      }
      return;
    }

    if (loadMore &&
        !canLoadMoreNotifications(
          hasMore: _hasMore,
          isLoading: _isLoading,
          isRefreshing: _isRefreshing,
          isLoadingMore: _isLoadingMore,
          nextCursor: _nextCursor,
        )) {
      return;
    }

    final session = ReplyNotificationSession.capture(auth);
    if (session.accountId == null) return;
    final requestGeneration = ++_requestGeneration;

    if (mounted) {
      setState(() {
        if (loadMore) {
          _isLoadingMore = true;
          _loadMoreError = null;
        } else {
          _isLoading = true;
          _isRefreshing = _notifications.isNotEmpty;
          _isLoadingMore = false;
          _errorMessage = null;
          _loadMoreError = null;
        }
      });
    }

    try {
      final response = await auth.dio.get(
        '/notifications',
        queryParameters: {
          'limit': 30,
          if (loadMore && _nextCursor != null) 'cursor': _nextCursor,
        },
      );
      if (!mounted ||
          requestGeneration != _requestGeneration ||
          !_isCurrentSession(auth, session)) {
        return;
      }

      final data = response.data;
      final rawItems = data is List
          ? data
          : data is Map
              ? data['items']
              : null;
      if (rawItems is! List) {
        throw const FormatException('通知接口返回格式错误');
      }
      final items = rawItems
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
      final next = data is Map ? data['next_cursor']?.toString() : null;
      final hasMore = data is Map
          ? data['has_more'] == true || (next != null && next.isNotEmpty)
          : false;

      setState(() {
        if (loadMore) {
          final knownIds =
              _notifications.map(_notificationId).whereType<int>().toSet();
          _notifications = [
            ..._notifications,
            ...items.where((item) {
              final id = _notificationId(item);
              return id == null || knownIds.add(id);
            }),
          ];
        } else {
          _notifications = items;
        }
        _nextCursor = next == null || next.isEmpty ? null : next;
        _hasMore = hasMore && _nextCursor != null;
        if (!_hasMore || _hasLoadedUnread) _hasServerUnread = false;
        _isLoading = false;
        _isRefreshing = false;
        _isLoadingMore = false;
        _loadMoreError = null;
        _errorMessage = null;
      });
      if (_hasMore && !_hasLoadedUnread) await _checkUnreadCount();
    } on DioException catch (e) {
      _handleLoadError(
        auth,
        session,
        requestGeneration,
        loadMore,
        AppFeedback.dioErrorMessage(e, fallback: '通知加载失败'),
      );
    } catch (e) {
      _handleLoadError(
        auth,
        session,
        requestGeneration,
        loadMore,
        '通知加载失败，请稍后重试',
      );
    }
  }

  void _handleLoadError(
    AuthProvider auth,
    ReplyNotificationSession session,
    int requestGeneration,
    bool loadMore,
    String message,
  ) {
    if (!mounted ||
        requestGeneration != _requestGeneration ||
        !_isCurrentSession(auth, session)) {
      return;
    }
    setState(() {
      if (loadMore) {
        _isLoadingMore = false;
        _loadMoreError = message;
      } else {
        _isLoading = false;
        _isRefreshing = false;
        if (_notifications.isEmpty) {
          _errorMessage = message;
        }
      }
    });
    if (_notifications.isNotEmpty) {
      AppFeedback.showSnackBar(context, message, isError: true);
    }
  }

  String _formatTime(DateTime dateTime) {
    final now = DateTime.now();
    final diff = now.difference(dateTime);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前';
    if (diff.inHours < 24) return '${diff.inHours}小时前';
    if (diff.inDays < 7) return '${diff.inDays}天前';
    return '${dateTime.year}-${dateTime.month.toString().padLeft(2, '0')}-${dateTime.day.toString().padLeft(2, '0')}';
  }

  Future<void> _markAllRead(PublishSessionScope writeSession) async {
    if (_isMarkingAllRead) return;
    final auth = context.read<AuthProvider>();
    final session = ReplyNotificationSession.capture(auth);
    final accountId = session.accountId;
    if (accountId == null) return;
    if (!writeSession.owns(
        userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
      return;
    }
    setState(() => _isMarkingAllRead = true);
    try {
      await ReplyNotificationService(auth.dio, recipientUserId: accountId, isCurrentSession: () => writeSession.owns(userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)).markAllRead(session: writeSession);
      if (!mounted || !_isCurrentSession(auth, session)) {
        return;
      }
      // 已读成功后丢弃先前的刷新/分页快照，避免旧响应把红点带回来。
      _requestGeneration++;
      setState(() {
        _isLoading = false;
        _isRefreshing = false;
        _isLoadingMore = false;
        _hasServerUnread = false;
        for (var item in _notifications) {
          item['is_read'] = true;
        }
      });
      ReplyNotificationState.instance.notifyAllRead(
        accountId: accountId,
        sessionGeneration: auth.sessionGeneration,
      );
      ReplyNotificationState.instance.requestRefresh(
        accountId: accountId,
        sessionGeneration: auth.sessionGeneration,
      );
      // 再向服务端校准：批量更新完成后新到达的通知仍应保留未读。
      unawaited(_loadReplies());
      AppFeedback.showSnackBar(context, '已全部标记为已读');
    } catch (e) {
      if (mounted && _isCurrentSession(auth, session)) {
        AppFeedback.showSnackBar(context, '操作失败', isError: true);
      }
    } finally {
      if (mounted &&
          writeSession.owns(
              userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
        setState(() => _isMarkingAllRead = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => AppPageBackground(builder: _buildPage);

  Widget _buildPage(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final auth = context.watch<AuthProvider>();
    final displayedSession = PublishSessionScope(
      accountId: auth.user?.id ?? 0,
      accountSessionEpoch: auth.accountSessionEpoch,
    );

    if (!auth.isLoggedIn) {
      return Scaffold(
        appBar: AppBar(title: const Text('通知'), elevation: 0),
        body: _buildLoginRequiredView(isDark),
      );
    }

    final notificationBody = _isLoading && _notifications.isEmpty
        ? const Center(child: CircularProgressIndicator())
        : _errorMessage != null && _notifications.isEmpty
            ? _buildErrorView(isDark)
            : _notifications.isEmpty
                ? _buildEmptyView(isDark)
                : RefreshIndicator(
                    onRefresh: () => _loadReplies(),
                    child: ListView.separated(
                      controller: _scrollController,
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      padding: const EdgeInsets.all(16),
                      itemCount: _notifications.length +
                          (_hasMore || _isLoadingMore || _loadMoreError != null
                              ? 1
                              : 0),
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        if (index >= _notifications.length) {
                          return _buildLoadMoreFooter(isDark);
                        }
                        final notification = _notifications[index];
                        return _buildNotificationCard(notification, isDark);
                      },
                    ),
                  );

    return Scaffold(
      appBar: AppBar(
        title: const Text('通知'),
        elevation: 0,
        actions: [
          if (_showReadAction)
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 44),
                visualDensity: VisualDensity.standard,
              ),
              onPressed: _isMarkingAllRead
                  ? null
                  : () => _markAllRead(displayedSession),
              child: Text(_isMarkingAllRead ? '处理中…' : '全部已读'),
            ),
        ],
      ),
      body: Column(
        children: [
          if (_isRefreshing) const LinearProgressIndicator(minHeight: 2),
          Expanded(child: notificationBody),
        ],
      ),
    );
  }

  Widget _buildLoadMoreFooter(bool isDark) {
    if (_isLoadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Center(
        child: TextButton.icon(
          onPressed: () => _loadReplies(loadMore: true),
          icon: Icon(
            _loadMoreError == null ? Icons.expand_more : Icons.refresh,
            size: 18,
          ),
          label: Text(_loadMoreError ?? '加载更多通知'),
          style: TextButton.styleFrom(
            foregroundColor: isDark ? Colors.white70 : Colors.black54,
          ),
        ),
      ),
    );
  }

  Widget _buildNotificationCard(
      Map<String, dynamic> notification, bool isDark) {
    final id = _notificationId(notification);
    final displayedSession = PublishSessionScope(
      accountId: _notificationAccountId ?? 0,
      accountSessionEpoch: _notificationAccountEpoch ?? -1,
    );
    final type = notification['type'] as String?;
    // 服务端对无帖通知（如食堂审核结果）返回 post_id=0，需视为无关联帖子。
    final rawPostId = notification['post_id'] as int?;
    final postId = (rawPostId != null && rawPostId > 0) ? rawPostId : null;
    final relatedId = _parseInt(notification['related_id']);
    var content = notification['content']?.toString() ?? '';
    final createdAt =
        DateTime.tryParse(notification['created_at'] ?? '') ?? DateTime.now();
    final fromUser = notification['from_user'] as Map<String, dynamic>?;
    final isRead = notification['is_read'] == true;

    String actionText = '';
    String titleText = '系统通知';
    if (type == 'reply') {
      // 服务端给被 @ 的人发 reply 通知，正文以固定前缀标识。
      const mentionPrefix = '@了你：';
      final isMention = content.startsWith(mentionPrefix);
      actionText = isMention ? '@了你' : '回复了您的帖子';
      if (isMention) content = content.substring(mentionPrefix.length);
      titleText = fromUser?['nickname'] ?? '匿名用户';
    } else if (type == 'featured_application') {
      actionText = '精华申请通知';
    } else if (type == 'market_post') {
      actionText = '集市上新';
    } else if (type == 'water_moderation') {
      actionText = '水帖管理通知';
    } else if (type == 'team_application') {
      actionText = '有人申请加入你的组队';
    } else if (type == 'team_application_result') {
      actionText = '组队申请结果';
    } else if (type == 'team_deadline_soon') {
      actionText = '组队即将截止';
    } else if (type == 'team_member_left') {
      actionText = '有成员退出了你的组队';
    } else if (type == 'team_member_removed') {
      actionText = '你已被移出组队';
    } else if (type == 'canteen_review_result') {
      actionText = '食堂审核结果';
    } else if (type == 'course_evaluation_result') {
      actionText = '学科评价审核结果';
    } else if (type == 'theme_pending') {
      actionText = '主题上线申请待审核';
    } else if (type == 'theme_review') {
      actionText = '主题审核结果';
    } else if (type == 'content_governed') {
      actionText = '内容处理通知';
    } else if (type == 'rectification_approved') {
      actionText = '整改复审通过';
    } else if (type == 'rectification_rejected') {
      actionText = '整改复审未通过';
    } else if (type == 'appeal_approved') {
      actionText = '申诉已通过';
    } else if (type == 'appeal_rejected') {
      actionText = '申诉未通过';
    } else if (type == 'appeal_created') {
      actionText = '申诉已创建';
    } else if (type == 'appeal_jury_assigned') {
      actionText = '公众法庭陪审邀请';
    } else if (type == 'appeal_deadline') {
      actionText = '公众法庭即将截止';
    } else if (type == 'appeal_review_required') {
      actionText = '公众法庭转人工复核';
    } else if (type == 'appeal_result') {
      actionText = '公众法庭结案结果';
    } else if (type == 'feedback_update') {
      actionText = '反馈工单有新回复';
    } else if (type == 'feedback_admin_update') {
      actionText = '有新的用户工单';
    } else if (type == 'lottery_won') {
      actionText = '恭喜中奖';
    } else if (type == 'campus_cat_result') {
      actionText = '校园猫进展';
    }

    return InkWell(
      onTap: () async {
        final auth = context.read<AuthProvider>();
        if (!displayedSession.owns(
            userId: auth.user?.id, sessionEpoch: auth.accountSessionEpoch)) {
          return;
        }
        final session = ReplyNotificationSession.capture(auth);
        if (!session.isCurrent(auth)) return;
        if (id != null && !_openingNotificationIds.add(id)) return;
        final opensReply = type == 'reply' &&
            postId != null &&
            relatedId != null &&
            relatedId > 0;
        Future<void> readNotification(int notificationId) async {
          final accountId = session.accountId;
          if (accountId == null) return;
          try {
            await ReplyNotificationService(auth.dio,
                recipientUserId: accountId,
                isCurrentSession: () => displayedSession.owns(
                    userId: auth.user?.id,
                    sessionEpoch: auth.accountSessionEpoch)).markRead(
              notificationId,
              replyId: type == 'reply' ? relatedId : null,
              session: displayedSession,
            );
            if (!_isCurrentSession(auth, session)) {
              return;
            }
            if (mounted) {
              setState(() {
                notification['is_read'] = true;
                _hasServerUnread = false;
              });
              if (_hasMore && !_hasLoadedUnread) unawaited(_checkUnreadCount());
            }
            if (type == 'reply') {
              ReplyNotificationState.instance.markRead(
                accountId: accountId,
                sessionGeneration: auth.sessionGeneration,
                notificationId: notificationId,
              );
            }
          } catch (error) {
            if (!mounted ||
                !displayedSession.owns(
                    userId: auth.user?.id,
                    sessionEpoch: auth.accountSessionEpoch)) {
              return;
            }
            AppFeedback.showSnackBar(
              context,
              '标记已读失败，请重试',
              isError: true,
            );
          }
        }

        try {
          if (!opensReply &&
              (type == 'reply' || !isRead) &&
              id != null &&
              type != 'feedback_update' &&
              type != 'feedback_admin_update') {
            await readNotification(id);
          }

          if (!_isCurrentSession(auth, session)) return;

          if ((type == 'content_governed' ||
                  type == 'rectification_approved' ||
                  type == 'rectification_rejected' ||
                  type == 'appeal_approved' ||
                  type == 'appeal_rejected') &&
              postId != null) {
            if (!mounted) return;
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => PostDetailScreen(postId: postId),
              ),
            );
          } else if ((type == 'appeal_jury_assigned' ||
                  type == 'appeal_created' ||
                  type == 'appeal_deadline' ||
                  type == 'appeal_review_required' ||
                  type == 'appeal_result') &&
              relatedId != null) {
            if (!mounted) return;
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => CourtScreen(appealId: relatedId),
              ),
            );
          } else if (type == 'theme_pending' || type == 'theme_review') {
            if (!mounted) return;
            if (type == 'theme_pending' && auth.user?.isAdmin != true) {
              AppFeedback.showSnackBar(context, '需要管理员权限', isError: true);
              return;
            }
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => type == 'theme_pending'
                    ? const AdminThemeReviewScreen()
                    : const MyThemeSubmissionsScreen(),
              ),
            );
          } else if (postId != null) {
            try {
              final response = await auth.dio.get('/posts/$postId');
              if (!mounted || !_isCurrentSession(auth, session)) return;
              final post = Post.fromJson(
                  Map<String, dynamic>.from(response.data as Map));
              await Navigator.push(
                  context,
                  buildPostDetailRoute(post,
                      targetReplyId: type == 'reply' ? relatedId : null));
              if (opensReply && mounted && _isCurrentSession(auth, session)) {
                await _loadReplies();
              }
            } on DioException catch (error) {
              if (!mounted || !_isCurrentSession(auth, session)) return;
              if (opensReply &&
                  id != null &&
                  error.response?.statusCode == 404) {
                await readNotification(id);
              }
              if (!mounted || !_isCurrentSession(auth, session)) return;
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text(
                      AppFeedback.dioErrorMessage(error, fallback: '打开帖子失败'))));
            }
          } else if (type == 'course_evaluation_result' && relatedId != null) {
            // 课程评价审核结果：按 related_id 深链到
            // "个人中心 → 我的内容 → 学科评价"，不得把 related_id 当作帖子 ID。
            if (!mounted) return;
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => MyContentScreen(
                  initialTabIndex: 2,
                  focusCourseEvaluationId: relatedId,
                ),
              ),
            );
          } else if ((type == 'feedback_update' ||
                  type == 'feedback_admin_update') &&
              relatedId != null) {
            if (!mounted) return;
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => FeedbackDetailScreen(
                  ticketId: relatedId,
                  isAdmin: type == 'feedback_admin_update',
                ),
              ),
            );
            if (mounted && _isCurrentSession(auth, session)) {
              await _loadReplies();
            }
          } else if (type == 'lottery_won') {
            if (!mounted) return;
            await Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const LotteryScreen()),
            );
          } else if (type == 'campus_cat_result') {
            if (!mounted) return;
            await Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) => CampusCatsScreen(dio: auth.dio)),
            );
          }
        } finally {
          if (id != null) _openingNotificationIds.remove(id);
        }
      },
      borderRadius: BorderRadius.circular(12),
      child: GlassContainer(
        padding: const EdgeInsets.all(12),
        borderRadius: 12,
        showHighlight: false,
        backgroundColor: isDark
            ? const Color(0xFF1E2226).withValues(alpha: 0.96)
            : Colors.white.withValues(alpha: 0.94),
        borderColor: isDark
            ? Colors.white.withValues(alpha: 0.08)
            : const Color(0xFFECEEF1),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (fromUser != null)
              CachedAvatar(
                radius: 20,
                imageUrl: fromUser['avatar']?.toString().isNotEmpty == true
                    ? ApiConstants.fullUrl(fromUser['avatar'].toString())
                    : null,
                fallbackText: fromUser['nickname']?.toString(),
              )
            else
              CircleAvatar(
                radius: 20,
                backgroundColor:
                    Theme.of(context).primaryColor.withValues(alpha: 0.1),
                child: Icon(
                  type == 'water_moderation'
                      ? Icons.admin_panel_settings_outlined
                      : type == 'course_evaluation_result'
                          ? Icons.rate_review_outlined
                          : type == 'lottery_won'
                              ? Icons.card_giftcard_rounded
                              : type == 'campus_cat_result'
                                  ? Icons.pets_rounded
                                  : Icons.notifications,
                  color: Theme.of(context).primaryColor,
                  size: 20,
                ),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        titleText,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!isRead)
                            Container(
                              margin: const EdgeInsets.only(right: 6),
                              width: 8,
                              height: 8,
                              decoration: const BoxDecoration(
                                color: Colors.redAccent,
                                shape: BoxShape.circle,
                              ),
                            ),
                          Text(
                            _formatTime(createdAt),
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white30 : Colors.black54,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    actionText,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).primaryColor,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    content,
                    style: TextStyle(
                      fontSize: 14,
                      color: isDark ? Colors.white70 : Colors.black87,
                      height: 1.4,
                    ),
                    maxLines: type == 'theme_pending' || type == 'theme_review'
                        ? null
                        : 3,
                    overflow: type == 'theme_pending' || type == 'theme_review'
                        ? TextOverflow.visible
                        : TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool _isCurrentSession(
    AuthProvider auth,
    ReplyNotificationSession session,
  ) {
    return mounted && session.isCurrent(auth);
  }

  Widget _buildEmptyView(bool isDark) {
    return Center(
      child: AppContentSurface.reading(child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.forum_outlined,
            size: 64,
            color: isDark ? Colors.white30 : Colors.grey[400],
          ),
          const SizedBox(height: 16),
          Text(
            '暂无通知',
            style: TextStyle(
              color: isDark ? Colors.white60 : Colors.grey[600],
              fontSize: 16,
            ),
          ),
        ],
      )),
    );
  }

  Widget _buildErrorView(bool isDark) {
    return Center(
      child: AppContentSurface.card(child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline,
              size: 64,
              color: isDark ? Colors.white30 : Colors.grey[400],
            ),
            const SizedBox(height: 16),
            Text(
              _errorMessage ?? '加载失败',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isDark ? Colors.white60 : Colors.grey[600],
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: _loadReplies,
              icon: const Icon(Icons.refresh),
              label: const Text('重试'),
            ),
          ],
        ),
      )),
    );
  }

  Widget _buildLoginRequiredView(bool isDark) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.lock_outline,
              size: 64,
              color: isDark ? Colors.white30 : Colors.grey[400],
            ),
            const SizedBox(height: 16),
            Text(
              '登录后查看通知\n评论回复、系统提醒、管理通知会显示在这里',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isDark ? Colors.white60 : Colors.grey[600],
                fontSize: 16,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: () async {
                await Navigator.pushNamed(context, '/login');
                if (mounted && context.read<AuthProvider>().isLoggedIn) {
                  _loadReplies();
                }
              },
              icon: const Icon(Icons.login),
              label: const Text('去登录'),
            ),
          ],
        ),
      ),
    );
  }
}
