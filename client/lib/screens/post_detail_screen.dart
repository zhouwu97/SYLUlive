import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shenliyuan/widgets/app_bottom_sheet.dart';
import 'package:shenliyuan/widgets/app_dialog.dart';

import '../config/api_constants.dart';
import '../config/market_contact_type.dart';
import '../config/team_recruitment_availability.dart';
import '../config/water_post_taxonomy.dart';
import '../controllers/post_reply_composer_controller.dart';
import '../models/browsing_history_item.dart';
import '../models/post.dart';
import '../models/reply.dart';
import '../models/startup_destination.dart';
import '../models/user.dart';
import '../models/water_section.dart';
import '../providers/auth_provider.dart';
import '../providers/post_provider.dart';
import '../providers/theme_provider.dart';
import '../providers/water_moderation_provider.dart';
import '../providers/water_moderator_provider.dart';
import '../providers/water_section_provider.dart';
import '../repositories/browsing_history_repository.dart';
import '../services/emoji_favorite_service.dart';
import '../services/post_reply_cache.dart';
import '../services/post_reply_service.dart';
import '../services/post_reply_reads.dart';
import '../services/reply_like_state.dart';
import '../services/publish_session_scope.dart';
import '../services/reply_notification_session.dart';
import '../services/root_page_state_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_motion.dart';
import '../theme/app_radius.dart';
import '../theme/app_theme_tokens.dart';
import '../utils/app_feedback.dart';
import '../utils/app_navigation.dart';
import '../utils/app_navigator.dart';
import '../utils/image_decode_size.dart';
import '../utils/post_clipboard.dart';
import '../utils/post_media_access.dart';
import '../utils/responsive_util.dart';
import '../widgets/ai_bot_identity.dart';
import '../widgets/app_action_popup_menu.dart';
import '../widgets/app_card.dart';
import '../widgets/cached_avatar.dart';
import '../widgets/emoji/sticker_catalog.dart';
import '../widgets/global_background_wrapper.dart';
import '../widgets/post_content_link_text.dart';
import '../widgets/post_media/post_media_view.dart';
import '../widgets/post_reply/post_reply_list.dart';
import '../widgets/post_reply/post_reply_thread_frame.dart';
import '../widgets/post_reply/reply_image_media.dart';
import '../widgets/post_reply/visible_reply_body.dart';
import '../widgets/post_reply_composer.dart';
import '../widgets/post_status_surface.dart';
import '../widgets/report_sheet.dart';
import '../widgets/responsive_content.dart';
import 'create_post_screen.dart';
import 'image_viewer_screen.dart';
import 'poll/poll_detail_screen.dart';
import 'team/team_recruitment_center_screen.dart';
import 'team/team_recruitment_detail_screen.dart';
import 'water_category_feed_route.dart';

part 'post_detail/market_actions.dart';
part 'post_detail/market_detail.dart';
part 'post_detail/market_image_overlap.dart';
part 'post_detail/moderation_banner.dart';
part 'post_detail/post_collaboration.dart';
part 'post_detail/post_dialogs.dart';
part 'post_detail/post_menu.dart';
part 'post_detail/post_moderation.dart';
part 'post_detail/reply_actions.dart';
part 'post_detail/reply_composer.dart';
part 'post_detail/reply_content.dart';
part 'post_detail/reply_list.dart';
part 'post_detail/reply_navigation.dart';
part 'post_detail/reply_thread.dart';
part 'post_detail/reply_thread_content.dart';
part 'post_detail/reply_timeline.dart';
part 'post_detail/water_detail.dart';

class PostDetailScreen extends StatefulWidget {
  final int postId;
  final bool isMarket;
  final Post? initialPost;
  final int? targetReplyId;
  final bool isDesktopSplitMode;
  final bool hideBackButton;
  final VoidCallback? onBack;
  final VoidCallback? onDeleted;
  final bool focusReplyComposer;
  final bool scrollToReplies;
  final ValueChanged<int>? onAuthorTap;

  const PostDetailScreen({
    super.key,
    required this.postId,
    this.isMarket = false,
    this.initialPost,
    this.targetReplyId,
    this.isDesktopSplitMode = false,
    this.hideBackButton = false,
    this.onBack,
    this.onDeleted,
    this.focusReplyComposer = false,
    this.scrollToReplies = false,
    this.onAuthorTap,
  });

  @override
  State<PostDetailScreen> createState() => _PostDetailSession();
}

(int?, int) _detailSession(AuthProvider auth) {
  final session = ReplyNotificationSession.capture(auth);
  return (session.accountId, session.accountEpoch);
}

class _PostDetailSession extends State<PostDetailScreen> {
  late final _initialSession = _detailSession(context.read<AuthProvider>());
  @override
  Widget build(BuildContext context) {
    final session = context.select<AuthProvider, (int?, int)>(_detailSession);
    return _PostDetailView(
        key: ValueKey((widget.postId, session)),
        options: widget,
        initialPost: session == _initialSession ? widget.initialPost : null);
  }
}

class _PostDetailView extends StatefulWidget {
  const _PostDetailView(
      {super.key, required this.options, required this.initialPost});
  final PostDetailScreen options;
  final Post? initialPost;

  @override
  State<_PostDetailView> createState() => _PostDetailScreenState();
}

class _PostDetailScreenState extends State<_PostDetailView> with RouteAware {
  PostDetailScreen get _screen => widget.options;
  Post? get _initialPost => widget.initialPost;
  late final _ReplyTimeline _timeline;
  late final PostReplyService _replyService;
  ModalRoute<void>? _threadRoute;
  void _redraw(VoidCallback update) => setState(update);
  void _onRepliesChanged() {
    setState(() {
      if (_post != null &&
          _timeline._serverTotal != null &&
          _post!.replyCount != _timeline.total) {
        _post = _post!.copyWith(replyCount: _timeline.total);
      }
    });
  }

  PageRoute<dynamic>? _subscribedRoute;
  late Dio _dio;
  PostReplyReads? _postReads;
  Post? _post;

  bool _isLoading = true;
  String? _errorMessage;
  final _replyComposerController = PostReplyComposerController();

  late final Listenable _replyComposerActivity;
  bool _isSending = false;
  bool _isRenewingMarketPost = false;

  bool _hasPendingFeaturedApp = false;

  int? _activeTargetReplyId;

  final Map<int, GlobalKey> _replyKeys = {};
  final GlobalKey _commentsSectionKey = GlobalKey();
  final GlobalKey _marketComposerKey = GlobalKey();
  final ScrollController _marketScrollController = ScrollController();
  bool _hasScrolledToTarget = false;
  bool _hasScrolledToReplies = false;
  int? _highlightedReplyId;
  Timer? _highlightTimer;

  // 评论输入激活后，沿用私信页的手势语义：下滑累计达到阈值即收起输入。
  bool _dragStartedWithInputPanel = false;
  double _keyboardDownDrag = 0;
  static const double _keyboardDismissDragTrigger = 56;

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
  void initState() {
    super.initState();
    _replyComposerActivity = Listenable.merge([
      _replyComposerController,
      _replyComposerController.focusNode,
    ]);
    final auth = context.read<AuthProvider>();
    _dio = auth.dio;

    _timeline = _ReplyTimeline(auth, _screen.postId)
      ..addListener(_onRepliesChanged);
    _replyService = context.read<PostReplyService?>() ?? PostReplyService(_dio);

    if (auth.isLoggedIn && auth.user != null) {
      _postReads = PostReplyReads(auth, _screen.postId,
          targetReplyId: _screen.targetReplyId);
    }
    if (_initialPost != null) {
      _post = _initialPost;
      _isLoading = false;
    }
    _activeTargetReplyId = _screen.targetReplyId;
    if (_post?.isPoll != true) _loadPost(forceReplies: false);
    if (_screen.scrollToReplies && _initialPost != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scheduleScrollToReplies();
      });
    }
    if (_screen.focusReplyComposer) {
      // 等详情页首帧完成后再展开评论输入框并聚焦，
      // 避免在路由/键盘尚未就绪时“碰运气”等待。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (!context.read<AuthProvider>().isLoggedIn) return;
        _replyComposerController.open();
      });
    }
  }

  /// 仅在 `lastPage` 模式下，把当前帖子详情保存为 lastPage。
  /// 最佳努力：读取失败（如测试用 Fake Provider）时静默跳过，不打断页面。
  void _saveCurrentPageAsLastPage() {
    try {
      final theme = context.read<ThemeProvider>();
      if (theme.startupDestination != StartupDestinationMode.lastPage) return;
      final accountId = context.read<AuthProvider>().user?.id;
      if (accountId == null || accountId <= 0 || _screen.postId <= 0) return;
      unawaited(RootPageStateStore.instance.saveLastPage(
        RestorablePageState(
          type: RestorablePageType.post,
          arguments: <String, dynamic>{
            'postId': _screen.postId,
            'underlyingRootTab': currentHomeTabIndex.value,
          },
          accountId: accountId,
        ),
      ));
    } catch (_) {
      // 忽略：不影响正常浏览。
    }
  }

  Future<void> _loadWaterSectionPermission({bool forceRefresh = false}) async {
    final post = _post ?? _initialPost;
    if (post == null || post.boardId != 1 || post.postType.isEmpty) return;
    if (!mounted) return;
    await context
        .read<WaterModeratorProvider>()
        .loadMyPermission(post.postType, forceRefresh: forceRefresh);
  }

  @override
  void dispose() {
    if (_subscribedRoute != null) {
      appRouteObserver.unsubscribe(this);
    }

    _timeline.dispose();
    final route = _threadRoute;
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }

    _replyComposerController.dispose();
    _postReads?.dispose();
    _marketScrollController.dispose();
    _highlightTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadPost({bool forceReplies = true}) async {
    final visitUserId = _timeline.session.$1?.toString();
    final cachedReplyCount = _timeline.cachedCount;

    // 评论与正文并行读取；重复打开优先复用首屏，不等待正文往返。
    final repliesRequest =
        _loadReplies(sort: _timeline.sort, forceRefresh: forceReplies);
    // 有 initialPost 时首帧已经显示完整帖子：刷新在后台进行，
    // 不再把 _isLoading 切回 true 遮住已有内容（stale-while-refresh）。
    final hasInitialPost = _post != null;
    if (mounted) {
      _redraw(() {
        if (!hasInitialPost) _isLoading = true;
        _errorMessage = null;
      });
    }
    try {
      final response = await _dio.get('/posts/${_screen.postId}',
          queryParameters: {'capabilities': 'poll_v1'});
      final fetchedPost = Post.fromJson(response.data);
      if (!mounted) return;

      if (!_timeline.isCurrent) return;

      // 历史记录、通知和仅有帖子 ID 的入口也必须恢复投票详情。
      if (fetchedPost.isPoll) {
        _redraw(() {
          _post = fetchedPost;
          _isLoading = false;
        });
        context.read<PostProvider>().updatePostInCache(fetchedPost);
        return;
      }
      final recruitmentId = fetchedPost.teamRecruitment?.recruitmentId;
      if (recruitmentId != null && recruitmentId > 0 && mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => teamRecruitmentAvailable
                ? TeamRecruitmentDetailScreen(recruitmentId: recruitmentId)
                : const TeamRecruitmentUnavailableScreen(),
          ),
        );
        return;
      }

      // 精华申请状态只影响菜单角标，不应阻塞帖子主体上屏，改为独立后台请求。
      _loadFeaturedApplicationStatus();

      final fallbackPost = _initialPost;
      final mergedPost = fallbackPost != null &&
              fallbackPost.images.length > fetchedPost.images.length
          ? fetchedPost.copyWith(images: fallbackPost.images)
          : fetchedPost;
      if (mounted) {
        _redraw(() {
          _post = mergedPost;
          _isLoading = false;
        });

        BrowsingHistoryRepository().recordVisit(
          userId: visitUserId,
          targetId: _screen.postId.toString(),
          type: BrowsingHistoryType.post,
          title: mergedPost.title.isNotEmpty
              ? mergedPost.title
              : (mergedPost.content.length > 50
                  ? '${mergedPost.content.substring(0, 50)}...'
                  : mergedPost.content),
          author: mergedPost.author?.nickname,
          cover:
              mergedPost.images.isNotEmpty ? mergedPost.images.first.url : null,
        );
      }
      if (_screen.scrollToReplies && !_hasScrolledToReplies) {
        // 帖子主体已经完成布局即可定位，不必等待权限等后台请求。
        _scheduleScrollToReplies();
      }
      // 同步到外部列表以更新浏览量等数据
      if (mounted) {
        context.read<PostProvider>().updatePostInCache(_post!);
      }
      // 评论区独立加载：切换 Hot/Latest 只刷新回复，不重复拉帖子详情。
      await repliesRequest;

      if (!mounted || !_timeline.isCurrent) return;

      // 正文已报告评论数量变化时，突破短缓存窗口获取新评论。
      if (mounted &&
          !forceReplies &&
          cachedReplyCount != null &&
          cachedReplyCount != fetchedPost.replyCount) {
        await _loadReplies(sort: _timeline.sort);
      }

      if (!mounted) return;

      await _loadWaterSectionPermission(forceRefresh: true);
      if (_activeTargetReplyId != null && !_hasScrolledToTarget) {
        await _prepareTargetReplyAndScroll();
      }
    } on DioException catch (e) {
      final msg = AppFeedback.dioErrorMessage(e, fallback: '加载帖子失败');
      if (mounted) {
        _redraw(() {
          _isLoading = false;
          if (!hasInitialPost) {
            _errorMessage = msg;
          }
        });
        if (hasInitialPost) {
          // 保留已有帖子内容 + 局部失败提示，弱网下不把整页换成错误页。
          AppFeedback.showSnackBar(context, '内容刷新失败', isError: true);
        }
      }
    } catch (_) {
      if (!mounted || !_timeline.isCurrent) return;
      _redraw(() {
        _isLoading = false;
        if (!hasInitialPost) _errorMessage = '加载帖子失败';
      });
      if (hasInitialPost) {
        AppFeedback.showSnackBar(context, '内容刷新失败', isError: true);
      }
    }
  }

  Future<void> _loadFeaturedApplicationStatus() async {
    try {
      final statusResponse = await _dio
          .get('/posts/${_screen.postId}/featured-application-status');
      if (mounted) {
        _redraw(() {
          _hasPendingFeaturedApp = statusResponse.data['has_pending'] == true;
        });
      }
    } catch (e) {
      // ignore status check failure
    }
  }

  Future<void> _toggleLike() async {
    if (!context.read<AuthProvider>().isLoggedIn) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先登录')));
      return;
    }
    final current = _post;
    if (current == null) return;
    if (current.status == 'moderated_hidden' ||
        current.viewerPermissions?.canLike == false) {
      AppFeedback.showSnackBar(context, '该帖子已被限制展示，暂不可点赞', isError: true);
      return;
    }
    final provider = context.read<PostProvider>();
    if (provider.isLikePending(current.id)) return;
    final result = await provider.toggleLikeOptimistic(current);
    if (!mounted) return;
    _redraw(() {
      _post = switch (result.status) {
        LikeMutationStatus.success => result.optimisticPost,
        LikeMutationStatus.conflict =>
          result.reconciledPost ?? result.optimisticPost,
        LikeMutationStatus.failed ||
        LikeMutationStatus.pending =>
          result.originalPost,
      };
      if (_post != null) {
        // 保持与当前回复列表一致，避免 count 被乐观副本覆盖。
        final replyTotal =
            _timeline.total > 0 ? _timeline.total : _timeline.replies.length;
        _post = _post!.copyWith(replyCount: replyTotal);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pollPost = _post;
    if (pollPost?.isPoll == true) {
      return PollDetailScreen(
        key: ValueKey('post-poll-${pollPost!.id}'),
        pollId: pollPost.pollMeta!.id,
        initialPost: pollPost,
        targetReplyId: _screen.targetReplyId,
        isDesktopSplitMode: _screen.isDesktopSplitMode,
        hideBackButton: _screen.hideBackButton,
        onBack: _screen.onBack,
        onDeleted: _screen.onDeleted,
        onAuthorTap: _screen.onAuthorTap,
      );
    }
    final backgroundSettings = context.watch<ThemeProvider?>();
    final customBackground =
        backgroundSettings?.hasSeeThroughBackground == true;
    final currentUser = context.watch<AuthProvider>().user;
    final canDelete = _post != null &&
        currentUser != null &&
        (currentUser.id == _post!.authorId || currentUser.isAdmin);
    final canEdit = _isCurrentUserPostOwner();
    final isOwn = _isCurrentUserPostOwner();
    final isAdmin = currentUser?.isAdmin ?? false;
    final overlayStyle =
        (!isDark ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light)
            .copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    );

    // 桌面分栏模式：复用外层共享背景，同时保留顶栏分类入口与更多菜单。
    final bool transparentMode = _screen.isDesktopSplitMode;

    final page = PopScope(
      canPop: true,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlayStyle,
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          backgroundColor: transparentMode || customBackground
              ? Colors.transparent
              : AppThemeTokens.of(context).background,
          appBar: _screen.isMarket
              ? _buildMarketAppBar(
                  isDark,
                  canEdit: canEdit,
                  canDelete: canDelete,
                  isOwn: isOwn,
                  isAdmin: isAdmin,
                  transparentBackground: transparentMode,
                )
              : _buildWaterAppBar(
                  isDark,
                  canEdit: canEdit,
                  canDelete: canDelete,
                  isOwn: isOwn,
                  isAdmin: isAdmin,
                  transparentBackground: transparentMode,
                ),
          body: Stack(
            children: [
              if (_isLoading || _errorMessage != null || _post == null)
                SafeArea(
                  child: PostStatusSurface(
                    isLoading: _isLoading,
                    error: _errorMessage,
                    onRetry: _loadPost,
                  ),
                )
              else
                _buildKeyboardAwareDetail(
                  child: _screen.isMarket
                      ? _buildMarketDetail(isDark)
                      : Column(
                          children: [
                            Expanded(
                              child: _buildInputDismissRegion(
                                child: _buildWaterDetail(isDark),
                              ),
                            ),
                            _buildWaterReplyBar(isDark),
                          ],
                        ),
                ),
            ],
          ),
        ),
      ),
    );
    return ChangeNotifierProvider<PostReplyReads?>.value(
      value: _postReads,
      child: backgroundSettings == null || transparentMode
          ? page
          : GlobalBackgroundWrapper(child: page),
    );
  }

  /// Scaffold 不随 IME resize 时，由详情页自己为 Composer 预留键盘 viewport。
  ///
  /// Emoji 面板已经是 Composer 的自定义底部面板，此时不能再叠加系统
  /// viewInsets；Emoji → Keyboard handoff 会在 IME 稳定后由 controller 接管。
  Widget _buildKeyboardAwareDetail({required Widget child}) {
    return AnimatedBuilder(
      animation: _replyComposerActivity,
      child: child,
      builder: (context, child) {
        final mediaInset = MediaQuery.viewInsetsOf(context).bottom;
        final composerInset = _replyComposerController.keyboardInset;
        final rawInset =
            mediaInset > composerInset ? mediaInset : composerInset;
        final bottomInset =
            _replyComposerController.showEmojiPanel ? 0.0 : rawInset;
        return Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: child,
        );
      },
    );
  }

  Widget _buildInputDismissRegion({required Widget child}) {
    return NotificationListener<ScrollNotification>(
      onNotification: _handleDetailScrollNotification,
      child: child,
    );
  }

  /// 为帖子正文及媒体内容区域提供点击收起输入层的包装。
  ///
  /// 仅在输入激活（获得焦点或输入面板可见）时生效，
  /// 不跨越到评论列表上方，避免阻断用户直接点击评论项切换回复对象。
  Widget _buildPostContentDismissWrapper({required Widget child}) {
    return AnimatedBuilder(
      animation: _replyComposerActivity,
      child: child,
      builder: (context, child) {
        final active = _replyComposerController.focusNode.hasFocus ||
            _replyComposerController.isInputPanelVisible;

        return Stack(
          children: [
            child!,
            Positioned.fill(
              child: IgnorePointer(
                ignoring: !active,
                child: ExcludeSemantics(
                  excluding: !active,
                  child: Semantics(
                    button: true,
                    enabled: active,
                    label: '收起评论输入',
                    onTap: active
                        ? () =>
                            _replyComposerController.close(reason: 'content')
                        : null,
                    child: GestureDetector(
                      key: const ValueKey('post-detail-input-dismiss-layer'),
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      onTap: () =>
                          _replyComposerController.close(reason: 'content'),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// 评论输入激活时，下滑达到 56dp 收起键盘/表情面板但保留草稿。
  /// 严格限制为用户手势（dragDetails != null），忽略布局调整或系统自动滚动导致的位移。
  bool _handleDetailScrollNotification(ScrollNotification notification) {
    final panelVisible = _replyComposerController.isInputPanelVisible;
    if (notification is ScrollStartNotification) {
      _keyboardDownDrag = 0;
      _dragStartedWithInputPanel = panelVisible;
    } else if (notification is ScrollUpdateNotification ||
        notification is OverscrollNotification) {
      final dy = (notification is ScrollUpdateNotification
              ? notification.dragDetails?.primaryDelta
              : (notification as OverscrollNotification)
                  .dragDetails
                  ?.primaryDelta) ??
          0.0;
      if (_dragStartedWithInputPanel && panelVisible) {
        if (dy > 0) {
          _keyboardDownDrag += dy;
          if (_keyboardDownDrag >= _keyboardDismissDragTrigger) {
            _dragStartedWithInputPanel = false;
            _keyboardDownDrag = 0;
            _replyComposerController.close(reason: 'scroll');
          }
        } else if (dy < 0) {
          _keyboardDownDrag = 0;
        }
      }
    } else if (notification is ScrollEndNotification) {
      _keyboardDownDrag = 0;
      _dragStartedWithInputPanel = false;
    }
    return false;
  }

  void _openMention(Reply reply, String term) {
    final userId = reply.mentionUserId(term);
    if (userId != null) _openAuthorHome(userId);
  }

  void _openAuthorHome(int userId) {
    final handler = _screen.onAuthorTap;
    if (handler != null) {
      handler(userId);
      return;
    }
    AppNavigation.openUserHome(context, userId: userId);
  }

  String _formatTime(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前';
    if (diff.inHours < 24) return '${diff.inHours}小时前';
    if (diff.inDays < 7) return '${diff.inDays}天前';
    return '${dt.month}/${dt.day}';
  }
}
