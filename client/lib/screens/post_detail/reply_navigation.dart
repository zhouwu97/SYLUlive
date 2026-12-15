part of '../post_detail_screen.dart';

extension _ReplyNavigation on _PostDetailScreenState {
  Future<void> _prepareTargetReplyAndScroll() async {
    final targetId = _activeTargetReplyId;
    if (targetId == null) return;
    final auth = context.read<AuthProvider>();
    final session = ReplyNotificationSession.capture(auth);

    // 快速路径：目标已在已加载分页中 → 原有滚动/高亮逻辑。
    final loadedTarget =
        _timeline.replies.where((r) => r.id == targetId).firstOrNull;
    if (loadedTarget != null) {
      _redraw(() {}); // 触发重新渲染，确保子组件挂载
      _scheduleScrollToTarget(targetId, 3);
      return;
    }

    // 精确路径：目标不在已加载分页（第 6 页以后的根 / 第 51+ 条子回复）时，
    // 用 context 接口拿目标与线程根，直接打开楼中楼 sheet 锚定目标，
    // 不再盲翻分页页。
    final Reply target;
    final Reply root;
    final read = _timeline.likes.startRead();
    try {
      final resp =
          await _dio.get('/posts/${_screen.postId}/replies/$targetId/context');
      final data = resp.data;
      if (data is! Map<String, dynamic>) return;
      final rawTarget = data['reply'];
      final rawRoot = data['root_reply'];
      if (rawTarget is! Map<String, dynamic> ||
          rawRoot is! Map<String, dynamic>) {
        return;
      }
      target = Reply.fromJson(rawTarget);
      root = Reply.fromJson(rawRoot);
    } on DioException catch (e) {
      // 深链目标失效时仍可正常浏览帖子；仅对明确的删除/不存在做轻提示。
      if (mounted && e.response?.statusCode == 404) {
        AppFeedback.showSnackBar(context, '该回复可能已删除');
      }
      return;
    } catch (_) {
      return;
    }
    if (!mounted || !session.isCurrent(auth)) {
      return;
    }
    // 目标是根评论本身时打开线程 sheet；子回复目标则锚定到该条并高亮。
    _timeline.observeThread([root, target], read);
    final anchored = target.parentReplyId != null;
    await _showReplyThreadSheet(
      parentReply: root,
      anchorReply: anchored ? target : null,
    );
  }

  void _scheduleScrollToTarget(int targetId, int retries) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      final key = _replyKeys[targetId];
      final context = key?.currentContext;

      if (context != null) {
        final reduceMotion =
            MediaQuery.maybeOf(context)?.disableAnimations ?? false;
        Scrollable.ensureVisible(
          context,
          duration: reduceMotion ? Duration.zero : AppMotion.page,
          curve: AppMotion.incoming,
          alignment: 0.5,
        );
        _redraw(() {
          _hasScrolledToTarget = true;
          _highlightedReplyId = targetId;
        });

        _highlightTimer?.cancel();
        _highlightTimer = Timer(const Duration(seconds: 3), () {
          if (mounted) {
            _redraw(() {
              _highlightedReplyId = null;
            });
          }
        });
      } else if (retries > 0) {
        // 重试机制，防止第一帧还没算完布局
        Future.delayed(const Duration(milliseconds: 100), () {
          if (mounted) _scheduleScrollToTarget(targetId, retries - 1);
        });
      } else {
        _hasScrolledToTarget = true;
        debugPrint('目标回复未进入组件树: $targetId');
        return;
      }
    });
  }

  /// 从信息流的评论入口进入详情时，只把评论区带到视野内，不自动聚焦输入框。
  void _scheduleScrollToReplies([int retries = 5]) {
    if (_hasScrolledToReplies) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _hasScrolledToReplies) return;

      final commentsContext = _commentsSectionKey.currentContext;
      if (commentsContext != null) {
        final reduceMotion =
            MediaQuery.maybeOf(commentsContext)?.disableAnimations ?? false;
        Scrollable.ensureVisible(
          commentsContext,
          duration: reduceMotion ? Duration.zero : AppMotion.page,
          curve: AppMotion.incoming,
          alignment: 0.0,
        );
        _hasScrolledToReplies = true;
      } else if (retries > 0) {
        Future<void>.delayed(const Duration(milliseconds: 100), () {
          if (mounted) _scheduleScrollToReplies(retries - 1);
        });
      }
    });
  }
}
