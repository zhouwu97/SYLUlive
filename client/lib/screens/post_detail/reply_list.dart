part of '../post_detail_screen.dart';

extension _ReplyList on _PostDetailScreenState {
  /// 「热门回复」下拉，切换排序。
  Widget _buildCommentsHeader() {
    // 没有回复时不用排序。
    if (_timeline.roots.isEmpty && !_timeline.loading) {
      return const SizedBox.shrink();
    }
    const labels = {'hot': '热门回复', 'latest': '最新回复'};
    final style = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      color: AppThemeTokens.of(context).textSecondary,
    );
    return Align(
      alignment: Alignment.centerLeft,
      child: AppActionPopupMenu(
        key: const ValueKey('reply-sort-selector'),
        tooltip: '切换排序',
        width: 160,
        offset: Offset.zero,
        entries: [
          for (final (value, icon) in const [
            ('hot', Icons.local_fire_department_outlined),
            ('latest', Icons.schedule_rounded),
          ])
            AppPopupAction(
              value: value,
              label: labels[value]!,
              icon: icon,
              selected: _timeline.sort == value,
            ),
        ],
        onSelected: _changeReplySort,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(labels[_timeline.sort]!, style: style),
                Icon(Icons.keyboard_arrow_down_rounded,
                    size: 18, color: style.color),
                if (_timeline.loading && _timeline.roots.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.only(left: 6),
                    child: SizedBox.square(
                      dimension: 12,
                      child: CircularProgressIndicator(strokeWidth: 1.6),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReplies({bool compact = false}) {
    if (_timeline.replies.isEmpty && !_timeline.failed) {
      if (_timeline.loading) return const PostReplySkeleton();
      return const PostReplyEmpty();
    }
    final roots = _timeline.roots;
    return Column(children: [
      for (final reply in compact ? roots.take(4) : roots)
        _buildReplyThread(reply),
      if (_timeline.failed)
        TextButton.icon(
          onPressed: () => _loadReplies(loadMore: _timeline.failedMore),
          icon: const Icon(Icons.refresh),
          label: const Text('回复加载失败，点击重试'),
        )
      else if (!compact && _timeline.hasMore)
        SizedBox(
          height: 52,
          width: double.infinity,
          child: _timeline.loadingMore
              ? const Center(
                  child: SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              : TextButton(
                  onPressed: () =>
                      _loadReplies(sort: _timeline.sort, loadMore: true),
                  child: const Text('加载更多回复'),
                ),
        ),
    ]);
  }

  Widget _buildReplyThread(Reply root) {
    final children = _timeline.childrenOf(root.id);
    // 服务端 child_reply_count 是真实总数（列表只携带前 N 条，其余懒加载）。
    final total = math.max(root.childReplyCount, children.length);
    // 自己刚发的、从通知点进来的那条直接露在外面。
    final shown = children.take(PostReplyThread.previewCount).toList();
    final wanted = children.where(_timeline.isSent).lastOrNull ??
        children.where((reply) => reply.id == _activeTargetReplyId).firstOrNull;
    if (wanted != null && !shown.any((reply) => reply.id == wanted.id)) {
      shown[shown.length - 1] = wanted;
    }
    void open(Reply? anchor) =>
        _openReplyThread(parentReply: root, anchorReply: anchor);
    return PostReplyThread(
      root: _buildReplyAnchor(
        reply: root,
        child: _buildReplyItem(
          root,
          foldLongText: true,
          onReply: () => _replyTo(root, root),
          onTap: total > 0 ? () => open(null) : null,
        ),
      ),
      total: total,
      onMore: () => open(null),
      children: [
        for (final child in shown)
          _buildReplyAnchor(
            reply: child,
            child: _buildReplyItem(
              child,
              nested: true,
              threadAuthorId: root.authorId,
              foldLongText: true,
              onReply: () => _replyTo(root, child),
              onTap: () => open(child),
            ),
          ),
      ],
    );
  }

  void _replyTo(Reply root, Reply target) => _openReplyComposer(
        parentReplyId: root.id,
        replyToName: target.author?.nickname,
        replyToUserId: target.authorId,
        replyToReplyId: target.id,
      );

  /// 帖子里和点开后的回复页共用。
  Widget _buildReplyItem(
    Reply reply, {
    required VoidCallback onReply,
    VoidCallback? onTap,
    VoidCallback? onAuthorTap,
    VoidCallback? onDeleted,
    int? threadAuthorId,
    bool nested = false,
    bool foldLongText = false,
  }) =>
      PostReplyItem(
        reply: _timeline.likes.current(reply),
        threadAuthorId: threadAuthorId,
        nested: nested,
        foldLongText: foldLongText,
        authorTag: reply.authorId != _post?.authorId
            ? null
            : _screen.isMarket
                ? '发布者'
                : '楼主',
        onReply: onReply,
        onTap: onTap,
        onAuthorTap: reply.author == null
            ? null
            : onAuthorTap ?? () => _openAuthorHome(reply.author!.id),
        menu: () => _replyMenu(reply, onDeleted: onDeleted),
        onStickerLongPress: _showStickerFavoriteAction,
        onImageLongPress: _showImageFavoriteAction,
        onLike: () => _toggleReplyLike(reply),
        likePending: _timeline.likes.pending(reply.id),
      );
}
