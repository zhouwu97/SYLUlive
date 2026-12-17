part of '../post_detail_screen.dart';

extension _ReplyThreadContent on _PostDetailScreenState {
  Widget _buildSheetParentReply(
    BuildContext sheetContext,
    Reply r,
    bool isDark, {
    required VoidCallback onReply,
  }) {
    if (r.isDeleted) {
      // tombstone 根：显示删除占位，不提供回复/点赞/更多入口。
      final muted = Theme.of(context).colorScheme.onSurfaceVariant;
      return Row(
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
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onReply,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: () {
              Navigator.pop(sheetContext);
              if (r.author != null) {
                _openAuthorHome(r.author!.id);
              }
            },
            child: CachedAvatar(
              radius: 18,
              imageUrl: r.author?.avatar.isNotEmpty == true
                  ? ApiConstants.fullUrl(r.author!.avatar)
                  : null,
              fallbackText: r.author?.nickname,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      r.author?.nickname ?? '匿名',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppThemeTokens.of(context).textPrimary,
                      ),
                    ),
                    if (r.author != null && !r.author!.isAiBot) ...[
                      const SizedBox(width: 4),
                      PostLevelBadge(user: r.author!, compact: true),
                    ],
                    const SizedBox(width: 8),
                    Text(
                      _formatTime(r.createdAt),
                      style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                AiBotIdentity(user: r.author),
                VisibleReplyBody(
                    reply: r, child: _buildReplyContent(r, onTextTap: onReply)),
                const SizedBox(height: 12),
                Row(
                  children: [
                    GestureDetector(
                      onTap: onReply,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.reply,
                            size: 14,
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '回复',
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    _buildSheetReplyLikeButton(r),
                    GestureDetector(
                      onTap: () {
                        Navigator.pop(sheetContext);
                        showReportSheet(
                          context,
                          targetId: r.id,
                          targetType: 'reply',
                        );
                      },
                      // 48dp 最小触控目标。
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Icon(
                          Icons.more_horiz,
                          size: 16,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSheetChildrenList(
    BuildContext sheetContext,
    List<Reply> children,
    bool isDark, {
    required ValueChanged<Reply> onReply,
    required bool loading,
    required bool error,
    required bool hasMore,
    required VoidCallback onLoadMore,
    int? highlightReplyId,
  }) {
    final hasTrailer = loading || error || hasMore;
    if (children.isEmpty && !hasTrailer) {
      return const SliverToBoxAdapter(
        child: SizedBox(height: 100),
      );
    }

    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (context, index) {
          if (index < children.length) {
            return _buildSheetChildReplyItem(
              sheetContext,
              children[index],
              isDark,
              onReply: () => onReply(children[index]),
              highlight: children[index].id == highlightReplyId,
            );
          }
          if (loading) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            );
          }
          if (error) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: TextButton(
                  onPressed: onLoadMore,
                  child: Text(
                    '加载失败，点击重试',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Center(
              child: TextButton(
                onPressed: onLoadMore,
                child: Text(
                  '加载更多回复',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).primaryColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          );
        },
        childCount: children.length + (hasTrailer ? 1 : 0),
        addRepaintBoundaries:
            context.watch<ThemeProvider?>()?.frostedGlass != true,
      ),
    );
  }

  Widget _buildSheetChildReplyItem(
    BuildContext sheetContext,
    Reply child,
    bool isDark, {
    required VoidCallback onReply,
    bool highlight = false,
  }) {
    final currentUser = context.read<AuthProvider>().user;
    final isOwn = currentUser?.id == child.authorId;
    final isAdmin = currentUser?.isAdmin ?? false;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onReply,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
        padding: highlight
            ? const EdgeInsets.symmetric(horizontal: 8, vertical: 4)
            : EdgeInsets.zero,
        decoration: highlight
            ? BoxDecoration(
                color: Theme.of(context)
                    .primaryColor
                    .withValues(alpha: isDark ? 0.16 : 0.08),
                borderRadius: BorderRadius.circular(10),
              )
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                onTap: () {
                  Navigator.pop(sheetContext);
                  if (child.author != null) {
                    _openAuthorHome(child.author!.id);
                  }
                },
                child: CachedAvatar(
                  radius: 14,
                  imageUrl: child.author?.avatar.isNotEmpty == true
                      ? ApiConstants.fullUrl(child.author!.avatar)
                      : null,
                  fallbackText: child.author?.nickname,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          child.author?.nickname ?? '匿名',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: AppThemeTokens.of(context).textPrimary,
                          ),
                        ),
                        if (child.author != null && !child.author!.isAiBot) ...[
                          const SizedBox(width: 4),
                          PostLevelBadge(user: child.author!, compact: true),
                        ],
                        const SizedBox(width: 8),
                        Text(
                          _formatTime(child.createdAt),
                          style: TextStyle(
                            fontSize: 11,
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    VisibleReplyBody(
                        reply: child,
                        child: _buildChildContent(child, onTextTap: onReply)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        GestureDetector(
                          onTap: onReply,
                          child: Text(
                            '回复',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        ),
                        const Spacer(),
                        _buildSheetReplyLikeButton(child),
                        if (isOwn || isAdmin)
                          GestureDetector(
                            onTap: () async {
                              Navigator.pop(sheetContext);
                              await _deleteReply(child);
                            },
                            child: Text(
                              '删除',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.red[400],
                              ),
                            ),
                          )
                        else
                          GestureDetector(
                            onTap: () {
                              Navigator.pop(sheetContext);
                              showReportSheet(context,
                                  targetId: child.id, targetType: 'reply');
                            },
                            child: Text(
                              '举报',
                              style: TextStyle(
                                fontSize: 11,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSheetReplyLikeButton(Reply reply) {
    final activeColor = Theme.of(context).primaryColor;
    final idleColor = Theme.of(context).colorScheme.onSurfaceVariant;
    return ListenableBuilder(
        listenable: _timeline,
        builder: (context, _) {
          final r = _timeline.likes.current(reply);
          final pending = _timeline.likes.pending(reply.id);

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: pending ? null : () => _toggleReplyLike(r),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    r.isLiked ? Icons.favorite : Icons.favorite_border,
                    size: 15,
                    color: r.isLiked ? activeColor : idleColor,
                  ),
                  if (r.likeCount > 0) ...[
                    const SizedBox(width: 4),
                    Text(
                      '${r.likeCount}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: r.isLiked ? activeColor : idleColor,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        });
  }
}
