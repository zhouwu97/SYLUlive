part of 'post_provider.dart';

mixin _PostLikes on _PostState {
  Future<bool> likePost(int postId) async {
    try {
      await _repository.setPostLike(postId, like: true);
      return true;
    } catch (e) {
      debugPrint('点赞失败: $e');
      return false;
    }
  }

  Future<bool> unlikePost(int postId) async {
    try {
      await _repository.setPostLike(postId, like: false);
      return true;
    } catch (e) {
      debugPrint('取消点赞失败: $e');
      return false;
    }
  }

  // ---- 评论点赞网络层 ----
  // 只做低层网络封装；乐观更新 / pending / rollback 由 PostDetailScreen 负责。

  /// 点赞评论。返回 (success, conflict)。
  /// conflict=true 表示服务端明确拒绝（4xx 业务错误，如评论已删除）。
  Future<ReplyLikeRequestResult> likeReply(int replyId) async {
    return _sendReplyLike(replyId, like: true);
  }

  /// 取消点赞评论。返回 (success, conflict)。
  Future<ReplyLikeRequestResult> unlikeReply(int replyId) async {
    return _sendReplyLike(replyId, like: false);
  }

  Future<ReplyLikeRequestResult> _sendReplyLike(
    int replyId, {
    required bool like,
  }) async {
    try {
      final response = await _repository.setReplyLike(replyId, like: like);
      _replyCache.invalidate();
      if (response.statusCode != null &&
          response.statusCode! >= 200 &&
          response.statusCode! < 300) {
        return const ReplyLikeRequestResult(success: true, conflict: false);
      }
      return const ReplyLikeRequestResult(success: false, conflict: true);
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode;
      final isConflict =
          statusCode != null && statusCode >= 400 && statusCode < 500;
      return ReplyLikeRequestResult(
        success: false,
        conflict: isConflict,
        errorMessage: AppFeedback.dioErrorMessage(e, fallback: '评论点赞失败'),
      );
    } catch (e) {
      debugPrint('评论点赞请求异常: $e');
      return const ReplyLikeRequestResult(
        success: false,
        conflict: false,
        errorMessage: '评论点赞失败',
      );
    }
  }

  // ---- 统一乐观点赞状态机 ----
  // Feed 卡片、详情页共用同一套 mutation，禁止各 Widget 各自维护第二份点赞状态。

  final Set<int> _pendingLikePostIds = {};

  /// 该帖子是否已有一次点赞变更在途（防连点）。
  bool isLikePending(int postId) => _pendingLikePostIds.contains(postId);

  /// 对帖子执行一次乐观点赞/取消点赞。
  ///
  /// 立即翻转 [post] 的点赞状态并同步到所有已加载信息流，然后请求服务端；
  /// 网络失败回滚旧快照；服务端明确状态冲突时通过单次 GET 做 reconcile，
  /// 以服务端状态为准（不做整页重新拉取）。
  Future<LikeMutationResult> toggleLikeOptimistic(Post post) async {
    final postId = post.id;
    if (_pendingLikePostIds.contains(postId)) {
      return const LikeMutationResult.pending();
    }
    _pendingLikePostIds.add(postId);

    final targetLiked = !post.isLiked;
    final optimistic = post.copyWith(
      isLiked: targetLiked,
      likeCount: (post.likeCount + (targetLiked ? 1 : -1)).clamp(0, 1 << 30),
    );
    _replacePostInBoards(optimistic, refreshFeed: false);
    notifyListeners();

    try {
      await _repository.setPostLike(postId, like: targetLiked);
      return LikeMutationResult.success(
        originalPost: post,
        optimisticPost: optimistic,
      );
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode;
      final data = e.response?.data;
      final isExplicitConflict = statusCode != null &&
          statusCode >= 400 &&
          statusCode < 500 &&
          data is Map &&
          data['message'] != null;
      if (isExplicitConflict) {
        // 服务端明确拒绝（例如“已经点赞/未点赞”）：单次 REST reconcile，
        // 用服务端状态覆盖，而不是盲目回滚成本地旧快照。
        final reconciled = await _reconcilePost(postId);
        if (reconciled != null) {
          _replacePostInBoards(reconciled, refreshFeed: false);
          notifyListeners();
          return LikeMutationResult.conflict(
            originalPost: post,
            optimisticPost: optimistic,
            reconciledPost: reconciled,
          );
        }
      }
      // 网络错误或 reconcile 失败：回滚旧快照。
      _replacePostInBoards(post, refreshFeed: false);
      notifyListeners();
      return LikeMutationResult.failed(
        originalPost: post,
        optimisticPost: optimistic,
      );
    } catch (e) {
      _replacePostInBoards(post, refreshFeed: false);
      notifyListeners();
      return LikeMutationResult.failed(
        originalPost: post,
        optimisticPost: optimistic,
      );
    } finally {
      _pendingLikePostIds.remove(postId);
    }
  }

  Future<Post?> _reconcilePost(int postId) async {
    try {
      final response = await _repository.reconcile(postId);
      if (response.statusCode != 200 || response.data is! Map) return null;
      return _mergeMutationPost(
          Post.fromJson(response.data as Map<String, dynamic>), postId);
    } catch (e) {
      debugPrint('点赞冲突 reconcile 失败: $e');
      return null;
    }
  }
}
