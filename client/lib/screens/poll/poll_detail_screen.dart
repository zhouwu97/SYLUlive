import 'dart:async';

import 'package:shenliyuan/widgets/app_dialog.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../controllers/post_reply_composer_controller.dart';
import '../../models/post.dart';
import '../../models/reply.dart';
import '../../providers/auth_provider.dart';
import '../../providers/poll_provider.dart';
import '../../providers/post_provider.dart';
import '../../providers/theme_provider.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/feed/post_detail_parts.dart';
import '../../widgets/feed/post_detail_scaffold.dart';
import '../../widgets/global_background_wrapper.dart';
import '../../services/poll_service.dart';
import '../../services/post_reply_service.dart';
import '../../services/post_reply_reads.dart';
import '../../services/reply_notification_session.dart';
import '../../services/publish_session_scope.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/app_action_popup_menu.dart';
import '../../widgets/motion/long_press_menu.dart';
import '../../widgets/post_reply/post_reply_list.dart';
import '../../widgets/post_reply/post_reply_thread_page.dart';
import '../../widgets/post_reply_composer.dart';
import '../../widgets/post_status_surface.dart';
import '../../widgets/poll/poll_post_card.dart';
import '../../widgets/report_sheet.dart';
import '../user_home_screen.dart';
import 'poll_composer_screen.dart';
import 'package:shenliyuan/widgets/motion/app_refresh_indicator.dart';
import 'package:shenliyuan/theme/app_haptics.dart';

class PollDetailScreen extends StatefulWidget {
  final int pollId;
  final Post? initialPost;
  final int? targetReplyId;
  final bool isDesktopSplitMode;
  final bool hideBackButton;
  final VoidCallback? onBack;
  final VoidCallback? onDeleted;
  final ValueChanged<int>? onAuthorTap;

  const PollDetailScreen({
    super.key,
    required this.pollId,
    this.initialPost,
    this.targetReplyId,
    this.isDesktopSplitMode = false,
    this.hideBackButton = false,
    this.onBack,
    this.onDeleted,
    this.onAuthorTap,
  });

  @override
  State<PollDetailScreen> createState() => _PollDetailScreenState();
}

class _PollDetailScreenState extends State<PollDetailScreen> {
  Post? _post;
  List<Reply> _replies = [];
  final _replyComposerController = PostReplyComposerController();
  bool _loading = true;
  String? _pollError;
  bool _pollNotFound = false;
  bool _repliesLoading = false;
  String? _repliesError;
  String? _repliesRefreshError;
  String? _repliesLoadMoreError;
  String? _repliesNextCursor;
  bool _repliesHasMore = false;
  bool _loadingMoreReplies = false;
  int _replyRequestVersion = 0;
  bool _sending = false;
  late final PollService _service;
  late final PostReplyService _replyService;
  final _replyAnchorKeys = <int, GlobalKey>{};
  PostReplyReads? _postReads;
  late final _likes = PostReplyLikes(_sendReplyLike);
  bool _targetLocated = false;
  bool _locatingTarget = false;
  late final ReplyNotificationSession _notificationSession;

  @override
  void initState() {
    super.initState();
    _post = widget.initialPost;
    if (_post != null) {
      _loading = false;
    }
    final auth = context.read<AuthProvider>();
    _notificationSession = ReplyNotificationSession.capture(auth);
    final dio = auth.dio;
    _service = PollService(dio);
    _replyService = context.read<PostReplyService?>() ?? PostReplyService(dio);
    _reload();
  }

  @override
  void dispose() {
    _postReads?.dispose();
    _replyComposerController.dispose();
    _likes.dispose();
    super.dispose();
  }

  /// 供回归测试触发与 RefreshIndicator 相同的完整刷新路径。
  @visibleForTesting
  Future<void> reloadForTesting() => _reload();

  Future<void> _reload() async {
    final existingPost = _post;
    if (existingPost != null) {
      await Future.wait([
        _loadReplies(existingPost.id),
        _loadPoll(),
      ]);
      return;
    }
    await _loadPoll();
    final loadedPost = _post;
    if (loadedPost != null) await _loadReplies(loadedPost.id);
  }

  Future<void> _loadPoll() async {
    if (mounted) {
      setState(() {
        _pollError = null;
        _pollNotFound = false;
      });
    }
    try {
      final post = await _service.getPoll(widget.pollId);
      if (!mounted) return;
      setState(() {
        _post = post;
        _loading = false;
        _pollNotFound = false;
      });
      context.read<PollProvider>().applyExternalPostUpdate(post);
      context.read<PostProvider>().applyExternalPostUpdate(post);
    } on PollApiException catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _pollError = error.message;
          _pollNotFound = error.statusCode == 404;
          if (_pollNotFound) _post = null;
        });
      }
    } on DioException catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _pollError = AppFeedback.dioErrorMessage(error, fallback: '加载投票失败');
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _pollError = '加载投票失败';
        });
      }
    }
  }

  Future<void> _loadReplies(int postId, {bool loadMore = false}) async {
    if (loadMore && (_loadingMoreReplies || !_repliesHasMore)) return;
    final auth = context.read<AuthProvider>();
    final readSession = ReplyNotificationSession.capture(auth);
    final requestVersion = ++_replyRequestVersion;
    final cursor = _repliesNextCursor;
    if (mounted) {
      setState(() {
        if (loadMore) {
          _loadingMoreReplies = true;
          _repliesLoadMoreError = null;
        } else {
          _repliesLoading = true;
          _repliesError = null;
          _repliesRefreshError = null;
          _loadingMoreReplies = false;
          _repliesLoadMoreError = null;
          _repliesNextCursor = null;
          _repliesHasMore = false;
        }
      });
    }
    try {
      final read = _likes.startRead();
      final response = await context.read<AuthProvider>().dio.get(
        '/posts/$postId/replies',
        queryParameters: {
          'limit': 20,
          if (loadMore && cursor != null) 'cursor': cursor,
        },
      );
      if (!mounted || requestVersion != _replyRequestVersion) return;
      // 分页重构后响应为 {replies, total, next_cursor} 对象。
      final data = response.data;
      final raw = data is Map ? data['replies'] : data;
      final replies = (raw is List ? raw : const [])
          .map((e) => Reply.fromJson(e as Map<String, dynamic>))
          .toList();
      _likes.observe(replies, read);
      setState(() {
        if (loadMore) {
          final knownIds = _replies.map((reply) => reply.id).toSet();
          _replies = [
            ..._replies,
            ...replies.where((reply) => !knownIds.contains(reply.id)),
          ];
        } else {
          _replies = replies;
        }
        final next = data is Map ? data['next_cursor']?.toString() : null;
        _repliesNextCursor = next == null || next.isEmpty ? null : next;
        _repliesHasMore = _repliesNextCursor != null;
        _repliesLoading = false;
        _loadingMoreReplies = false;
        _repliesError = null;
        _repliesRefreshError = null;
        _repliesLoadMoreError = null;
      });
      if (readSession.isCurrent(auth) &&
          (_replies.isNotEmpty || widget.targetReplyId != null)) {
        if (_postReads?.session.isCurrent(auth) != true) {
          _postReads?.dispose();
          _postReads = PostReplyReads(auth, postId,
              targetReplyId: _notificationSession.isCurrent(auth)
                  ? widget.targetReplyId
                  : null);
        }
        unawaited(_postReads!.refresh());
      }
      await _prepareNotificationReply(postId);
    } on DioException catch (error) {
      if (mounted && requestVersion == _replyRequestVersion) {
        final message = AppFeedback.dioErrorMessage(
          error,
          fallback: '加载回复失败',
        );
        setState(() {
          if (loadMore) {
            _loadingMoreReplies = false;
            _repliesLoadMoreError = message;
          } else {
            _repliesLoading = false;
            if (_replies.isEmpty) {
              _repliesError = message;
              _repliesRefreshError = null;
            } else {
              // 刷新失败时继续展示旧评论，错误通过轻提示反馈，避免内容闪空。
              _repliesError = null;
              _repliesRefreshError = message;
            }
          }
        });
        if (!loadMore && _replies.isNotEmpty && mounted) {
          AppFeedback.showSnackBar(context, message, isError: true);
        }
      }
    } catch (_) {
      if (mounted && requestVersion == _replyRequestVersion) {
        setState(() {
          if (loadMore) {
            _loadingMoreReplies = false;
            _repliesLoadMoreError = '加载更多回复失败';
          } else {
            _repliesLoading = false;
            const message = '加载回复失败';
            if (_replies.isEmpty) {
              _repliesError = message;
              _repliesRefreshError = null;
            } else {
              // 刷新失败时继续展示旧评论，错误通过轻提示反馈，避免内容闪空。
              _repliesError = null;
              _repliesRefreshError = message;
            }
          }
        });
        if (!loadMore && _replies.isNotEmpty && mounted) {
          AppFeedback.showSnackBar(context, '加载回复失败', isError: true);
        }
      }
    }
  }

  Future<void> _prepareNotificationReply(int postId) async {
    final targetId = widget.targetReplyId;
    final auth = context.read<AuthProvider>();
    final accountId = _notificationSession.accountId;
    bool current() => _notificationSession.isCurrent(auth);
    if (targetId == null ||
        targetId <= 0 ||
        accountId == null ||
        _targetLocated ||
        _locatingTarget ||
        !current()) {
      return;
    }
    _locatingTarget = true;
    try {
      var target = _replies.where((r) => r.id == targetId).firstOrNull;
      Reply? root;
      if (target == null) {
        final response =
            await auth.dio.get('/posts/$postId/replies/$targetId/context');
        if (!mounted || !current()) return;
        final data = response.data;
        if (data is! Map ||
            data['reply'] is! Map ||
            data['root_reply'] is! Map) {
          return;
        }
        target =
            Reply.fromJson(Map<String, dynamic>.from(data['reply'] as Map));
        root = Reply.fromJson(
            Map<String, dynamic>.from(data['root_reply'] as Map));
      }
      if (!mounted ||
          !current() ||
          target.id != targetId ||
          target.postId != postId ||
          (root != null && root.postId != postId)) {
        return;
      }
      final rootId = root?.id ?? target.parentReplyId ?? target.id;
      final located = target;
      setState(() {
        // 将目标线程放到首屏，子回复也会出现在现有摘要中，避免定位到不可见分页。
        _replies = [
          if (root != null && root.id != located.id) root,
          located,
          ..._replies.where((r) => r.id != located.id && r.id != root?.id)
        ];
        _replyAnchorKeys.putIfAbsent(rootId, GlobalKey.new);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final anchor = _replyAnchorKeys[rootId]?.currentContext;
        if (mounted && current() && anchor != null) {
          Scrollable.ensureVisible(anchor, alignment: .1);
        }
      });
      _targetLocated = true;
    } catch (_) {
      // 目标删除、网络失败或旧响应不消费其他通知；刷新详情后允许重试。
    } finally {
      _locatingTarget = false;
    }
  }

  Future<Reply?> _createReply(PostReplyDraft draft) async {
    final auth = context.read<AuthProvider>();
    if (draft.isEmpty || _sending || _post == null || !auth.isLoggedIn) {
      return null;
    }
    final accountId = auth.user?.id;
    final epoch = auth.accountSessionEpoch;
    bool current() =>
        mounted &&
        auth.user?.id == accountId &&
        auth.accountSessionEpoch == epoch;
    setState(() => _sending = true);
    try {
      final reply = await _replyService.submit(
        _post!.id,
        draft,
        confirmResend: () async =>
            mounted &&
            current() &&
            await PostReplyComposer.confirmResend(context) &&
            current(),
        session: PublishSessionScope(
            accountId: accountId!, accountSessionEpoch: epoch),
      );
      if (!mounted || !current()) return null;
      setState(() {
        _replies = _replies
            .map((existing) => existing.id == draft.parentReplyId
                ? existing.copyWith(
                    childReplyCount: existing.childReplyCount + 1)
                : existing)
            .toList();
        _replies.insert(0, reply);
        _repliesLoadMoreError = null;
        _post = _post!.copyWith(replyCount: _post!.replyCount + 1);
      });
      context.read<PostProvider>().applyExternalPostUpdate(_post!);
      context.read<PollProvider>().applyExternalPostUpdate(_post!);
      return reply;
    } on ReplyReviewRequired {
      return null;
    } on DioException catch (error) {
      if (mounted && current()) {
        AppFeedback.showSnackBar(
          context,
          AppFeedback.dioErrorMessage(error, fallback: '回复发送失败'),
          isError: true,
        );
      }
      return null;
    } catch (error) {
      if (mounted && current()) {
        AppFeedback.showSnackBar(
            context, error is FormatException ? '回复结果待核对，请刷新后查看' : '回复发送失败',
            isError: true);
      }
      return null;
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _openLogin() {
    Navigator.of(context).pushNamed('/login');
  }

  void _openReply(Reply reply) {
    if (reply.isDeleted) {
      AppFeedback.showSnackBar(context, '该回复已删除，无法回复', isError: true);
      return;
    }
    if (!context.read<AuthProvider>().isLoggedIn) {
      _openLogin();
      return;
    }
    _replyComposerController.openReply(
      parentReplyId: reply.parentReplyId ?? reply.id,
      replyToUserId: reply.authorId,
      replyToReplyId: reply.id,
      replyToName: reply.author?.nickname,
    );
  }

  Future<void> _openReplyThread(Reply parentReply, Reply? targetReply) async {
    _replyComposerController.close(reason: 'thread');
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (threadContext) =>
            ChangeNotifierProvider<PostReplyReads?>.value(
          value: _postReads,
          child: PostReplyThreadPage(
            parentReply: parentReply,
            initialTarget: targetReply,
            initialReplies: _replies
                .where((reply) => reply.parentReplyId == parentReply.id)
                .toList(),
            onSubmit: _createReply,
            onNeedLogin: _openLogin,
            onAuthorTap: (id) {
              // 分栏时个人主页在投票所在的那一栏打开，先回到投票。
              if (widget.onAuthorTap != null) Navigator.pop(threadContext);
              _openAuthor(id);
            },
            menuOf: _replyMenu,
            likes: _likes,
            postAuthorId: _post?.authorId,
          ),
        ),
      ),
    );
  }

  void _openAuthor(int id) {
    if (widget.onAuthorTap != null) {
      widget.onAuthorTap!(id);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => UserHomeScreen(userId: id)),
    );
  }

  /// 发完把自己的回复带到视野里。
  void _revealReply(int rootId) {
    setState(() => _replyAnchorKeys.putIfAbsent(rootId, GlobalKey.new));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final anchor = _replyAnchorKeys[rootId]?.currentContext;
      if (!mounted || anchor == null) return;
      Scrollable.ensureVisible(anchor,
          duration: AppMotion.page, curve: AppMotion.incoming, alignment: .3);
    });
  }

  Future<bool> _sendReplyLike(Reply reply, bool like) async {
    if (!context.read<AuthProvider>().isLoggedIn) {
      _openLogin();
      return false;
    }
    final posts = context.read<PostProvider>();
    final result = like
        ? await posts.likeReply(reply.id)
        : await posts.unlikeReply(reply.id);
    if (mounted && !result.success) {
      AppFeedback.showSnackBar(context, result.errorMessage ?? '点赞失败，请稍后重试',
          isError: true);
    }
    return result.success;
  }

  List<LongPressMenuItem> _replyMenu(Reply reply) => [
        LongPressMenuItem(
          label: '复制',
          icon: Icons.copy_outlined,
          onTap: () {
            Clipboard.setData(ClipboardData(text: reply.content));
            AppFeedback.showSnackBar(context, '已复制');
          },
        ),
        LongPressMenuItem(
          label: '举报',
          icon: Icons.flag_outlined,
          onTap: () =>
              showReportSheet(context, targetId: reply.id, targetType: 'reply'),
        ),
      ];

  Future<void> _togglePin() async {
    final post = _post;
    if (post == null) return;
    final provider = context.read<PostProvider>();
    final result = post.isActivePinned
        ? await provider.unpinPost(post.id)
        : await provider.pinPost(
            postId: post.id,
            pinnedUntil: DateTime.now().add(const Duration(days: 7)),
            reason: '管理员置顶校园投票',
          );
    if (!mounted) return;
    if (result.success && result.post != null) {
      // 兼容旧版置顶接口未回传 poll_meta：置顶不会改变投票内容，
      // 继续沿用当前详情的投票快照，避免成功后详情页进入空数据态。
      final updated = result.post!.pollMeta == null && post.pollMeta != null
          ? result.post!.copyWith(
              contentKind: post.contentKind,
              pollMeta: post.pollMeta,
            )
          : result.post!;
      setState(() => _post = updated);
      context.read<PollProvider>().applyExternalPostUpdate(updated);
      context.read<PostProvider>().applyExternalPostUpdate(updated);
      AppFeedback.showSnackBar(
        context,
        post.isActivePinned ? '已取消置顶' : '已置顶到首页',
      );
      return;
    }
    AppFeedback.showSnackBar(
      context,
      result.errorMessage ?? '操作失败',
      isError: true,
    );
  }

  Future<void> _applyFeatured() async {
    final post = _post;
    if (post == null) return;
    try {
      await context.read<AuthProvider>().dio.post(
        '/posts/${post.id}/featured-applications',
        data: {'reason': '校园投票内容申请精华'},
      );
      AppHaptics.success();
      if (mounted) AppFeedback.showSnackBar(context, '精华申请已提交');
    } on DioException catch (error) {
      if (mounted) {
        AppFeedback.showSnackBar(
          context,
          AppFeedback.dioErrorMessage(error, fallback: '提交申请失败'),
          isError: true,
        );
      }
    }
  }

  Future<void> _unfeature() async {
    final post = _post;
    if (post == null) return;
    try {
      await context
          .read<AuthProvider>()
          .dio
          .post('/admin/posts/${post.id}/unfeature');
      if (!mounted) return;
      AppFeedback.showSnackBar(context, '已取消首页精华');
      await _loadPoll();
    } on DioException catch (error) {
      if (mounted) {
        AppFeedback.showSnackBar(
          context,
          AppFeedback.dioErrorMessage(error, fallback: '操作失败'),
          isError: true,
        );
      }
    }
  }

  Widget _buildMoreMenu(Post post) {
    final poll = post.pollMeta!;
    final isAdmin = context.watch<AuthProvider>().user?.isAdmin ?? false;
    final entries = <Object>[
      if (isAdmin)
        AppPopupAction(
          value: 'pin',
          label: post.isActivePinned ? '取消首页置顶' : '置顶到首页',
          icon: post.isActivePinned
              ? Icons.vertical_align_top_outlined
              : Icons.push_pin_outlined,
        ),
      if (isAdmin && post.isFeatured)
        const AppPopupAction(
          value: 'unfeature',
          label: '取消首页精华',
          icon: Icons.star_border_rounded,
        ),
      if (poll.isOwner && !post.isFeatured)
        const AppPopupAction(
          value: 'apply_featured',
          label: '申请精华',
          icon: Icons.star_outline_rounded,
        ),
      if (poll.isOwner)
        const AppPopupAction(
          value: 'edit',
          label: '编辑投票',
          icon: Icons.edit_outlined,
        ),
      if (poll.isOwner && poll.isActive)
        const AppPopupAction(
          value: 'close',
          label: '提前结束',
          icon: Icons.stop_circle_outlined,
        ),
      if (poll.isOwner || isAdmin)
        const AppPopupAction(
          value: 'delete',
          label: '删除投票',
          icon: Icons.delete_outline_rounded,
          danger: true,
        ),
      if (!poll.isOwner && !isAdmin)
        const AppPopupAction(
          value: 'report',
          label: '举报投票',
          icon: Icons.flag_outlined,
        ),
    ];
    return AppActionPopupMenu(
      icon: const Icon(Icons.more_horiz_rounded),
      entries: entries,
      onSelected: (value) {
        switch (value) {
          case 'pin':
            _togglePin();
            break;
          case 'unfeature':
            _unfeature();
            break;
          case 'apply_featured':
            _applyFeatured();
            break;
          case 'edit':
            _edit();
            break;
          case 'close':
            _close();
            break;
          case 'delete':
            _delete();
            break;
          case 'report':
            showReportSheet(
              context,
              targetId: post.id,
              targetType: 'post',
            );
            break;
        }
      },
    );
  }

  Future<void> _edit() async {
    if (_post == null) return;
    final result = await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => PollComposerScreen(editingPost: _post)));
    if (result is Post && mounted) {
      setState(() {
        _post = result;
      });
      context.read<PostProvider>().applyExternalPostUpdate(result);
      context.read<PollProvider>().applyExternalPostUpdate(result);
    }
  }

  Future<void> _close() async {
    if (_post?.pollMeta == null) return;
    final pollId = _post!.pollMeta!.id;
    final provider = context.read<PollProvider>();
    final updated = await provider.closePoll(pollId);
    if (!mounted) return;
    if (updated != null) {
      setState(() => _post = updated);
    } else {
      AppFeedback.error(
        provider.mutationError(pollId) ?? '提前结束投票失败',
        context: context,
      );
    }
  }

  Future<void> _delete() async {
    if (_post == null) return;
    final yes = await showAppDialog<bool>(
            context: context,
            builder: (context) => AppAlertDialog(
                    title: const Text('删除投票？'),
                    content: const Text('删除后不可恢复。'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('取消')),
                      FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('删除'))
                    ])) ??
        false;
    if (!yes || !mounted) return;

    final provider = context.read<PollProvider>();
    final deleted = await provider.deletePoll(widget.pollId);

    if (!mounted) return;
    if (deleted) {
      if (widget.onDeleted != null) {
        widget.onDeleted!();
      } else {
        Navigator.pop(context, true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final page = ChangeNotifierProvider<PostReplyReads?>.value(
        value: _postReads, child: _buildPage(context));
    return context.watch<ThemeProvider?>() == null
        ? page
        : GlobalBackgroundWrapper(child: page);
  }

  Widget _buildPage(BuildContext context) {
    final post = _post;
    if (post == null) {
      return PostDetailScaffold(
        title: '投票',
        hideBackButton: widget.hideBackButton,
        onBack: widget.onBack,
        body: SafeArea(
          child: PostStatusSurface(
            isLoading: _loading || (!_pollNotFound && _pollError == null),
            error: _pollNotFound ? null : (_pollError ?? '加载投票失败'),
            loadingMessage: '正在加载投票…',
            emptyMessage: '投票不存在或已删除',
            onRetry: _loadPoll,
            plain: true,
          ),
        ),
      );
    }
    final tokens = AppThemeTokens.of(context);
    return PostDetailScaffold(
      title: '投票',
      hideBackButton: widget.hideBackButton,
      onBack: widget.onBack,
      menu: _buildMoreMenu(post),
      composerController: _replyComposerController,
      composer: PostReplyComposer(
        embedded: true,
        controller: _replyComposerController,
        sending: _sending,
        enabled: context.watch<AuthProvider>().isLoggedIn,
        onSubmit: (draft) async {
          final created = await _createReply(draft);
          if (created == null) return false;
          _revealReply(draft.parentReplyId ?? created.id);
          return true;
        },
        onNeedLogin: _openLogin,
        mentionReplies: _replies,
      ),
      body: AppRefreshIndicator(
        onRefresh: _reload,
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: (scroll) {
            // 快滑到底时接着读下一页；失败后留给按钮重试。
            if (scroll.depth == 0 &&
                scroll.metrics.axis == Axis.vertical &&
                scroll.metrics.extentAfter < 600 &&
                _repliesHasMore &&
                !_repliesLoading &&
                !_loadingMoreReplies &&
                _repliesLoadMoreError == null) {
              unawaited(_loadReplies(post.id, loadMore: true));
            }
            return false;
          },
          child: ListView(
            addRepaintBoundaries: false,
            padding: EdgeInsets.zero,
            children: [
              if (_pollError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child:
                      Text(_pollError!, style: TextStyle(color: tokens.error)),
                ),
              if (post.author != null)
                PostDetailAuthor(
                  author: post.author!,
                  onTap: () => _openAuthor(post.authorId),
                ),
              PollPostCard(
                post: post,
                variant: PollCardVariant.detail,
                onCommentTap: _replyComposerController.open,
                onPostUpdated: (updated) => setState(() => _post = updated),
                onAuthorTap: _openAuthor,
              ),
              ..._buildReplies(post),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildReplies(Post post) {
    final error = TextStyle(color: AppThemeTokens.of(context).error);
    return [
      if (_repliesLoading && _replies.isEmpty)
        const PostReplySkeleton()
      else if (_repliesError != null && _replies.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(child: Text(_repliesError!, style: error)),
              TextButton(
                onPressed: () => _loadReplies(post.id),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      if (_repliesRefreshError != null && _replies.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text('刷新失败，仍显示上次的回复：$_repliesRefreshError', style: error),
        ),
      if ((!_repliesLoading || _replies.isNotEmpty) &&
          _repliesError == null) ...[
        if (_replies.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
            child: Text(
              '全部回复',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppThemeTokens.of(context).textSecondary,
              ),
            ),
          ),
        ListenableBuilder(
          listenable: _likes,
          builder: (_, __) => PostReplyList(
            replyKeys: _replyAnchorKeys,
            replies: _replies,
            likes: _likes,
            postAuthorId: post.authorId,
            onReply: _openReply,
            onOpenThread: _openReplyThread,
            onAuthorTap: _openAuthor,
            menuOf: _replyMenu,
          ),
        ),
        if (_repliesHasMore ||
            _loadingMoreReplies ||
            _repliesLoadMoreError != null)
          Center(
            child: TextButton.icon(
              onPressed: _loadingMoreReplies
                  ? null
                  : () => _loadReplies(post.id, loadMore: true),
              icon: _loadingMoreReplies
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.expand_more, size: 18),
              label: Text(_repliesLoadMoreError ?? '加载更多回复'),
            ),
          ),
      ],
    ];
  }
}
