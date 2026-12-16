part of '../post_detail_screen.dart';

extension _MarketActions on _PostDetailScreenState {
  Future<void> _resolveMarketPost() async {
    final post = _post;
    if (post == null) return;
    final actionLabel = _marketCompleteLabel(post.postType);
    final nextStatus = post.postType == 'sell' ? 'sold' : 'closed';
    final postProvider = context.read<PostProvider>();
    final confirmed = await AppFeedback.confirmDanger(
      context,
      title: actionLabel,
      message: '确认后这条发布会保留在主页和个人集市记录中，不会删除这条发布，也不再出现在公共集市列表。',
      confirmText: actionLabel,
    );
    if (!confirmed) return;
    final updated = await postProvider.updatePostStatus(
      postId: post.id,
      status: nextStatus,
    );
    if (!mounted) return;
    if (updated != null) {
      _redraw(() => _post = updated);
      AppFeedback.showSnackBar(context, '已标记为$actionLabel');
    } else {
      AppFeedback.showSnackBar(
        context,
        '$actionLabel失败',
        isError: true,
      );
    }
  }

  Future<void> _markAsSold() async {
    final post = _post;
    if (post == null) return;
    final postProvider = context.read<PostProvider>();
    final confirmed = await AppFeedback.confirmDanger(
      context,
      title: '标记已售出',
      message: '标记后商品会保留在主页和个人集市记录中，不会删除这条发布，也不再出现在公共集市列表。',
      confirmText: '标记已售出',
    );
    if (!confirmed) return;

    final updated = await postProvider.updatePostStatus(
      postId: post.id,
      status: 'sold',
    );
    if (!mounted) return;
    if (updated != null) {
      _redraw(() => _post = updated);
      AppFeedback.showSnackBar(context, '已标记为已售出');
    } else {
      AppFeedback.showSnackBar(context, '标记失败', isError: true);
    }
  }

  Future<void> _renewMarketPost() async {
    final post = _post;
    if (post == null || _isRenewingMarketPost) return;
    final postProvider = context.read<PostProvider>();
    _redraw(() => _isRenewingMarketPost = true);
    try {
      final updated = await postProvider.updatePostStatus(
        postId: post.id,
        status: 'normal',
      );
      if (!mounted || _post?.id != post.id) return;
      if (updated != null) {
        _redraw(() => _post = updated);
        AppFeedback.showSnackBar(context, '已续期，当前发布已恢复到公共集市');
      } else {
        AppFeedback.showSnackBar(
          context,
          postProvider.lastStatusError ?? '续期失败，请稍后重试',
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        _redraw(() => _isRenewingMarketPost = false);
      }
    }
  }

  Widget _buildMarketExpiryBanner(Post post, bool isDark) {
    if (post.boardId != 2 ||
        post.status != 'normal' ||
        (!post.isMarketExpired && !post.isMarketExpiring)) {
      return const SizedBox.shrink();
    }
    final expired = post.isMarketExpired;
    final isOwner = _isCurrentUserPostOwner();
    final expiresAt = post.marketExpiresAt?.toLocal();
    final deadlineText = expiresAt == null
        ? ''
        : '${expiresAt.month.toString().padLeft(2, '0')}-${expiresAt.day.toString().padLeft(2, '0')} '
            '${expiresAt.hour.toString().padLeft(2, '0')}:${expiresAt.minute.toString().padLeft(2, '0')}';
    final accent = expired
        ? (isDark ? const Color(0xFFFF8A80) : const Color(0xFFB91C1C))
        : (isDark ? const Color(0xFFFFC857) : const Color(0xFF9A6700));
    final message = expired
        ? '该发布已过期，当前不再展示在公共集市列表'
        : '该发布即将到期${deadlineText.isNotEmpty ? '（截止 $deadlineText）' : ''}';

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        key: const ValueKey('market-expiry-banner'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: isDark ? 0.16 : 0.10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: accent.withValues(alpha: isDark ? 0.35 : 0.25),
          ),
        ),
        child: Row(
          children: [
            Icon(
              expired ? Icons.event_busy_outlined : Icons.schedule_outlined,
              size: 18,
              color: accent,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: accent,
                ),
              ),
            ),
            if (isOwner) ...[
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _isRenewingMarketPost ? null : _renewMarketPost,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(64, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  visualDensity: VisualDensity.compact,
                ),
                child: Text(_isRenewingMarketPost ? '续期中…' : '续期'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildActionBar(bool isDark) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceAround,
      children: [
        _buildActionButton(
          icon:
              _post?.isLiked == true ? Icons.thumb_up : Icons.thumb_up_outlined,
          color: _post?.isLiked == true
              ? const Color(0xFFFF6B6B)
              : (isDark ? Colors.white38 : Colors.grey.shade500),
          label: '${_post?.likeCount ?? 0}',
          onTap: _toggleLike,
        ),
        _buildActionButton(
          icon: Icons.chat_bubble_outline,
          color: isDark ? Colors.white38 : Colors.grey.shade500,
          label:
              '${_timeline.total > 0 ? _timeline.total : _timeline.replies.length}',
          onTap: _openReplyComposer,
        ),
        IconButton(
          icon: Icon(
            Icons.report_outlined,
            color: isDark ? Colors.white30 : Colors.grey[400],
            size: 20,
          ),
          onPressed: () => showReportSheet(
            context,
            targetId: _screen.postId,
            targetType: 'post',
          ),
          tooltip: '举报',
        ),
      ],
    );
  }

  Widget _buildOwnerMarketActions(bool isDark) {
    final post = _post!;
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: _editPost,
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: const Text('编辑内容'),
            style: OutlinedButton.styleFrom(
              foregroundColor: isDark ? Colors.white : Colors.black87,
              side: BorderSide(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.14)
                    : Colors.black.withValues(alpha: 0.08),
              ),
              minimumSize: const Size.fromHeight(44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: FilledButton.icon(
            onPressed: _resolveMarketPost,
            icon: const Icon(Icons.check_circle_outline, size: 18),
            label: Text(_marketCompleteLabel(post.postType)),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF16A34A),
              minimumSize: const Size.fromHeight(44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required Color color,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  String _marketCompleteLabel(String postType) {
    switch (postType) {
      case 'sell':
        return '已售出';
      case 'buy':
        return '已买到';
      case 'proxy':
        return '已完成';
      case 'lost':
      case 'found':
        return '已解决';
      default:
        return '已处理';
    }
  }

  bool _isCurrentUserPostOwner() {
    final post = _post;
    final currentUser = context.read<AuthProvider>().user;
    return post != null &&
        currentUser != null &&
        currentUser.id == post.authorId;
  }

  bool _canUseOwnerMarketActions() {
    final post = _post;
    return _screen.isMarket &&
        _isCurrentUserPostOwner() &&
        post != null &&
        post.status != 'sold' &&
        post.status != 'closed';
  }

  bool _canMarkSellPostSold() {
    final post = _post;
    return _isCurrentUserPostOwner() &&
        post != null &&
        post.boardId == 2 &&
        post.postType == 'sell' &&
        post.status != 'sold' &&
        post.status != 'closed';
  }
}
