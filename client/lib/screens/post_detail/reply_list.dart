part of '../post_detail_screen.dart';

extension _ReplyList on _PostDetailScreenState {
  /// 评论排序选择器：热门 / 最新。
  Widget _buildReplySortSelector(bool isDark) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _showReplySortSheet(isDark),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Row(
          key: const ValueKey('reply-sort-selector'),
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_timeline.loading) ...[
              SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 1.6,
                  color: isDark ? Colors.white38 : Colors.grey[500],
                ),
              ),
              const SizedBox(width: 6),
            ],
            Text(
              _timeline.sort == 'hot' ? '热门' : '最新',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white54 : Colors.grey[600],
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.arrow_drop_down,
              size: 18,
              color: isDark ? Colors.white38 : Colors.grey[500],
            ),
          ],
        ),
      ),
    );
  }

  void _showReplySortSheet(bool isDark) {
    showAppModalBottomSheet<void>(
      context: context,
      backgroundColor: isDark ? const Color(0xFF1E1E32) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(top: 12),
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : Colors.grey[300],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            ListTile(
              leading: Icon(
                Icons.whatshot_outlined,
                color: _timeline.sort == 'hot'
                    ? Theme.of(ctx).primaryColor
                    : (isDark ? Colors.white54 : Colors.grey[500]),
              ),
              title: Text(
                '热门',
                style: TextStyle(
                  color: _timeline.sort == 'hot'
                      ? Theme.of(ctx).primaryColor
                      : (isDark ? Colors.white70 : Colors.black87),
                  fontWeight: _timeline.sort == 'hot'
                      ? FontWeight.w600
                      : FontWeight.w400,
                ),
              ),
              trailing: _timeline.sort == 'hot'
                  ? Icon(Icons.check,
                      size: 18, color: Theme.of(ctx).primaryColor)
                  : null,
              onTap: () {
                Navigator.pop(ctx);
                _changeReplySort('hot');
              },
            ),
            ListTile(
              leading: Icon(
                Icons.schedule,
                color: _timeline.sort == 'latest'
                    ? Theme.of(ctx).primaryColor
                    : (isDark ? Colors.white54 : Colors.grey[500]),
              ),
              title: Text(
                '最新',
                style: TextStyle(
                  color: _timeline.sort == 'latest'
                      ? Theme.of(ctx).primaryColor
                      : (isDark ? Colors.white70 : Colors.black87),
                  fontWeight: _timeline.sort == 'latest'
                      ? FontWeight.w600
                      : FontWeight.w400,
                ),
              ),
              trailing: _timeline.sort == 'latest'
                  ? Icon(Icons.check,
                      size: 18, color: Theme.of(ctx).primaryColor)
                  : null,
              onTap: () {
                Navigator.pop(ctx);
                _changeReplySort('latest');
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _buildCommentsHeader(bool isDark) {
    final total =
        _timeline.total > 0 ? _timeline.total : _timeline.replies.length;
    return Row(
      children: [
        Icon(
          Icons.forum_outlined,
          size: 18,
          color: isDark ? Colors.white30 : Colors.grey[500],
        ),
        const SizedBox(width: 8),
        Text(
          '全部评论 $total',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: isDark ? Colors.white38 : Colors.grey[500],
          ),
        ),
        const Spacer(),
        _buildReplySortSelector(isDark),
      ],
    );
  }

  Widget _buildCompactReplies(bool isDark) =>
      _buildReplies(isDark, compact: true);
  Widget _buildFullReplies(bool isDark) =>
      _buildReplies(isDark, compact: false);
  Widget _buildReplies(bool isDark, {required bool compact}) {
    final empty = _timeline.replies.isEmpty;
    if (empty && !_timeline.failed) {
      if (_timeline.loading) return const SizedBox(height: 64);
      return _buildNoComments(isDark);
    }
    final roots = _timeline.roots;
    return Column(children: [
      for (final reply in compact ? roots.take(4) : roots)
        _buildReplyThread(reply, isDark),
      if (_timeline.failed)
        TextButton.icon(
          onPressed: () => _loadReplies(loadMore: _timeline.failedMore),
          icon: const Icon(Icons.refresh),
          label: const Text('评论加载失败，点击重试'),
        )
      else if (!compact && _timeline.hasMore)
        _buildLoadMoreRepliesButton(isDark),
    ]);
  }

  Widget _buildLoadMoreRepliesButton(bool isDark) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Center(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _timeline.loadingMore
              ? null
              : () => _loadReplies(sort: _timeline.sort, loadMore: true),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: isDark ? Colors.white12 : Colors.grey.shade300,
              ),
            ),
            child: _timeline.loadingMore
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: isDark ? Colors.white38 : Colors.grey[500],
                    ),
                  )
                : Text(
                    '加载更多评论',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white54 : Colors.grey[600],
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildNoComments(bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Center(
        child: Column(
          children: [
            Icon(
              Icons.chat_bubble_outline,
              size: 36,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 10),
            Text(
              '还没有评论，来说点什么吧',
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReplyThread(Reply parent, bool isDark) {
    final customBackground =
        context.watch<ThemeProvider?>()?.shouldShowCustomBackground == true;
    final allChildren = _timeline.childrenOf(parent.id);
    // 服务端 child_reply_count 是真实总数（列表只携带前 N 条，其余懒加载）。
    final totalChildren = parent.childReplyCount > 0
        ? parent.childReplyCount
        : allChildren.length;
    final targetChild = _activeTargetReplyId == null
        ? null
        : allChildren
            .where((reply) => reply.id == _activeTargetReplyId)
            .firstOrNull;
    final visibleChildren =
        targetChild != null ? [targetChild] : allChildren.take(1).toList();
    final hasMore = totalChildren > visibleChildren.length;

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 主评论
          _buildMainReply(parent, isDark),
          // 子回复区域（摘要展示）
          if (visibleChildren.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(left: 44, top: 4),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: customBackground
                    ? Colors.transparent
                    : isDark
                        ? Colors.white.withValues(alpha: 0.03)
                        : const Color(0xFFF8F9FA),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ...visibleChildren.map(
                    (child) => _buildChildReply(child, isDark),
                  ),
                  if (hasMore)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _showReplyThreadSheet(
                        parentReply: parent,
                        anchorReply: null,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 6, bottom: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '共 $totalChildren 条回复 ',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: Theme.of(context).primaryColor,
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 14,
                              color: Theme.of(context).primaryColor,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// 主评论（顶级）
  Widget _buildMainReply(Reply r, bool isDark) {
    if (r.isDeleted) {
      // tombstone：已删除的根评论保留其下讨论，但主体显示删除占位。
      return _buildDeletedReplyRow(isDark);
    }
    final currentUser = context.read<AuthProvider>().user;
    final isOwn = currentUser?.id == r.authorId;
    return _buildReplyAnchor(
      reply: r,
      isDark: isDark,
      child: PostReplyItem(
        reply: _timeline.likes.current(r),
        onReply: () => _openReplyComposer(
          parentReplyId: r.id,
          replyToName: r.author?.nickname,
          replyToUserId: r.authorId,
        ),
        onAuthorTap:
            r.author == null ? null : () => _openAuthorHome(r.author!.id),
        onLongPress: () => _showReplyActionSheet(r, isOwn, isDark),
        onMore: () => showReportSheet(
          context,
          targetId: r.id,
          targetType: 'reply',
        ),
        onStickerLongPress: _showStickerFavoriteAction,
        onImageLongPress: _showImageFavoriteAction,
        onLike: () => _toggleReplyLike(r),
        likePending: _timeline.likes.pending(r.id),
      ),
    );
  }

  /// 已删除根评论的占位行（保留子讨论的 tombstone 视图）。
  Widget _buildDeletedReplyRow(bool isDark) {
    final muted = isDark ? Colors.white38 : Colors.grey[500];
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isDark
                  ? Colors.white.withValues(alpha: 0.06)
                  : Colors.grey[200],
            ),
            child: Icon(Icons.person_off_outlined, size: 18, color: muted),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '该评论已删除',
                style: TextStyle(
                  fontSize: 13,
                  color: muted,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChildReply(Reply r, bool isDark) {
    final customBackground =
        context.watch<ThemeProvider?>()?.shouldShowCustomBackground == true;
    final threadParentId = _timeline.rootId(r);
    final currentUser = context.read<AuthProvider>().user;
    final isOwn = currentUser?.id == r.authorId;
    return _buildReplyAnchor(
      reply: r,
      isDark: isDark,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            final parent = _timeline.replies.firstWhere(
              (rp) => rp.id == threadParentId,
              orElse: () => r,
            );
            _showReplyThreadSheet(
              parentReply: parent,
              anchorReply: r,
            );
          },
          onLongPress: () => _showReplyActionSheet(r, isOwn, isDark),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: customBackground
                  ? Colors.transparent
                  : isDark
                      ? const Color(0xFF1F222A)
                      : const Color(0xFFF7F8FA),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                VisibleReplyBody(
                  reply: r,
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '${r.author?.nickname ?? '匿名'}：',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w400,
                            color: isDark
                                ? Colors.white54
                                : const Color(0xFF6B7280),
                          ),
                        ),
                        _buildCompactContentSpan(r, isDark),
                        if (r.images.any(ReplyImageMedia.hasAnyImageUrl))
                          const TextSpan(text: ' [图片]'),
                      ],
                    ),
                    style: const TextStyle(height: 1.35),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  InlineSpan _buildCompactContentSpan(Reply r, bool isDark) {
    if (r.hasSticker) {
      return TextSpan(
        text: '${r.displayContent} [表情]',
        style: TextStyle(
          fontSize: 12.5,
          color: isDark ? Colors.white60 : const Color(0xFF4B5563),
        ),
      );
    }
    final content = r.displayContent;
    final atRegex = RegExp(r'^@(\S+)\s');
    final match = atRegex.firstMatch(content);
    if (match != null) {
      final atName = match.group(1)!;
      final rest = content.substring(match.end);
      return TextSpan(
        children: [
          TextSpan(
            text: '@$atName ',
            style: TextStyle(
              fontSize: 12.5,
              color: Theme.of(context).primaryColor,
              fontWeight: FontWeight.w500,
            ),
          ),
          TextSpan(
            text: rest,
            style: TextStyle(
              fontSize: 12.5,
              color: isDark ? Colors.white60 : const Color(0xFF4B5563),
            ),
          ),
        ],
      );
    }
    return TextSpan(
      text: content,
      style: TextStyle(
        fontSize: 12.5,
        color: isDark ? Colors.white60 : const Color(0xFF4B5563),
      ),
    );
  }
}
