part of '../post_detail_screen.dart';

extension _ReplyComposer on _PostDetailScreenState {
  Widget _buildComposerBody(bool isDark) {
    if (_post?.status == 'moderated_hidden') {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: !_screen.isMarket
              ? null
              : isDark
                  ? const Color(0xFF1B1F2A)
                  : const Color(0xFFF7F8FA),
          border: Border(
            top: BorderSide(
              color: appCardDividerColor(
                  context, isDark ? Colors.white10 : Colors.black12),
            ),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.info_outline,
                  size: 16, color: isDark ? Colors.white54 : Colors.black54),
              const SizedBox(width: 6),
              Text(
                '帖子处于限制展示状态，互动功能暂不可用',
                style: TextStyle(
                  fontSize: 13,
                  color: isDark ? Colors.white54 : Colors.black54,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return PostReplyComposer(
      controller: _replyComposerController,
      sending: _isSending,
      enabled: context.watch<AuthProvider>().isLoggedIn,
      onSubmit: _sendReplyDraft,
      onNeedLogin: _openReplyLogin,
      mentionReplies: _timeline.replies,
      embedded: !_screen.isMarket,
    );
  }

  Widget _buildReplyBar(bool isDark) {
    return KeyedSubtree(
      key: _marketComposerKey,
      child: _buildComposerBody(isDark),
    );
  }
}
