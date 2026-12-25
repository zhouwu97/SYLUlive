part of '../shuitie_screen.dart';

extension _PostActions on _ShuitieScreenState {
  Future<void> _handlePostAction(Post post, FeedPostAction action) async {
    final postProvider = context.read<PostProvider>();
    switch (action) {
      case FeedPostAction.notInterested:
        final source = _feed.currentRemoteSort ?? 'all';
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
            child: Text('删除',
                style: TextStyle(color: AppThemeTokens.of(context).error)),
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
}
