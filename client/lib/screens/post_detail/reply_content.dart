part of '../post_detail_screen.dart';

extension _ReplyContent on _PostDetailScreenState {
  Widget _buildReplyAnchor({
    required Reply reply,
    required Widget child,
    required bool isDark,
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
      decoration: BoxDecoration(
        color: isHighlighted
            ? Colors.amber.withValues(
                alpha: isDark ? 0.22 : 0.16,
              )
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
      ),
      child: child,
    );
  }

  /// 解析子回复内容中的 @用户名 并高亮
  Widget _buildChildContent(
    Reply r,
    bool isDark, {
    VoidCallback? onTextTap,
  }) {
    // 含贴纸的子回复继续复用完整内容布局，避免把“文字 + 贴纸”回复裁掉；
    // 其中的文字已由 _buildReplyContent 使用统一可选组件渲染。
    if (r.hasSticker || r.images.any(ReplyImageMedia.hasAnyImageUrl)) {
      return _buildReplyContent(
        r,
        isDark,
        size: 104,
        onTextTap: onTextTap,
      );
    }
    final content = r.displayContent;
    final atRegex = RegExp(r'^@(\S+)\s');
    final match = atRegex.firstMatch(content);

    return PostContentLinkText(
      text: content,
      highlightTerms: r.mentionTerms,
      onHighlightTap: (term) => _openMention(r, term),
      selectable: true,
      onPlainTextTap: onTextTap,
      leadingTextEnd: r.replyTargetPrefix.isNotEmpty
          ? r.replyTargetPrefix.length
          : match?.end,
      leadingTextStyle: TextStyle(
        fontSize: 13,
        height: 1.4,
        color: Theme.of(context).primaryColor,
        fontWeight: FontWeight.w500,
      ),
      style: TextStyle(
        fontSize: 13,
        height: 1.4,
        color: isDark ? Colors.white60 : Colors.grey[700],
      ),
    );
  }

  Widget _buildReplyContent(
    Reply reply,
    bool isDark, {
    double size = 132,
    VoidCallback? onTextTap,
  }) {
    final textWidget = PostContentLinkText(
      text: reply.displayContent,
      highlightTerms: reply.mentionTerms,
      onHighlightTap: (term) => _openMention(reply, term),
      leadingTextEnd: reply.replyTargetPrefix.length,
      leadingTextStyle: TextStyle(color: Theme.of(context).colorScheme.primary),
      selectable: true,
      onPlainTextTap: onTextTap,
      style: TextStyle(
        fontSize: 14,
        height: 1.55,
        color: isDark ? Colors.white70 : Colors.grey[800],
      ),
    );
    final contentWidgets = <Widget>[];
    if (reply.hasTextContent || reply.replyTargetPrefix.isNotEmpty) {
      contentWidgets.add(textWidget);
    }
    if (reply.hasSticker) {
      final localSticker = appStickerById(reply.stickerId);
      contentWidgets.add(
        GestureDetector(
          onLongPress: localSticker == null
              ? null
              : () => _showStickerFavoriteAction(localSticker),
          child: CachedNetworkImage(
            key: ValueKey('reply-sticker-${reply.id}'),
            imageUrl: ApiConstants.fullUrl(reply.stickerUrl),
            width: size,
            height: size,
            fit: BoxFit.contain,
            placeholder: (_, __) => localSticker == null
                ? SizedBox(
                    width: size,
                    height: size,
                    child: const Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                : Image.asset(
                    localSticker.thumbnailAsset,
                    width: size,
                    height: size,
                    fit: BoxFit.contain,
                  ),
            errorWidget: (_, __, ___) => localSticker == null
                ? SizedBox(
                    width: size,
                    height: size,
                    child:
                        const Center(child: Icon(Icons.broken_image_outlined)),
                  )
                : Image.asset(
                    localSticker.thumbnailAsset,
                    width: size,
                    height: size,
                    fit: BoxFit.contain,
                  ),
          ),
        ),
      );
    }
    if (reply.images.any(ReplyImageMedia.hasAnyImageUrl)) {
      contentWidgets.add(
        ReplyImageMedia(
          images: reply.images,
          singleImageSize: size * 1.45,
          maxDecodeLongEdge: imageMediumLongEdge,
          onImageLongPress: _showImageFavoriteAction,
        ),
      );
    }
    if (contentWidgets.isEmpty) return textWidget;
    if (contentWidgets.length == 1) return contentWidgets.single;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var index = 0; index < contentWidgets.length; index++) ...[
          if (index > 0) const SizedBox(height: 8),
          contentWidgets[index],
        ],
      ],
    );
  }

  Widget _buildLevelBadge(User user, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: Color(user.levelColorValue).withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        user.levelLabel,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: Color(user.levelColorValue),
        ),
      ),
    );
  }

  Widget _buildSectionLevelBadge(WaterSectionAuthorMeta meta) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: const Color(0xFF6B8EFF).withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        meta.title,
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: Color(0xFF6B8EFF),
        ),
      ),
    );
  }

  Widget _buildLevelBadgeSmall(User user, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: Color(user.levelColorValue).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        user.levelLabel,
        style: TextStyle(
          fontSize: 8,
          fontWeight: FontWeight.w700,
          color: Color(user.levelColorValue),
        ),
      ),
    );
  }
}
