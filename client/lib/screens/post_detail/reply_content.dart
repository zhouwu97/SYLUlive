part of '../post_detail_screen.dart';

extension _ReplyAnchor on _PostDetailScreenState {
  Widget _buildReplyAnchor({
    required Reply reply,
    required Widget child,
  }) {
    final replyKey = _replyKeys.putIfAbsent(
      reply.id,
      GlobalKey.new,
    );
    final isHighlighted = _highlightedReplyId == reply.id;

    return AnimatedContainer(
      key: replyKey,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
      color: Theme.of(context)
          .primaryColor
          .withValues(alpha: isHighlighted ? .1 : 0),
      child: CollapseRemoval(
        removing: _removingReplyIds.contains(reply.id),
        child: child,
      ),
    );
  }
}
