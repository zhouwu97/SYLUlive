import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../config/api_constants.dart';
import '../../models/reply.dart';
import '../../models/user.dart';
import '../../services/reply_like_state.dart';
import '../../theme/app_icon_tints.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_navigation.dart';
import '../ai_bot_identity.dart';
import '../cached_avatar.dart';
import '../emoji/sticker_catalog.dart';
import '../feed/feed_post_layout.dart';
import '../motion/like_button.dart';
import '../motion/loading_motion.dart';
import '../motion/long_press_menu.dart';
import '../post_content_link_text.dart';
import 'reply_image_media.dart';
import 'visible_reply_body.dart';

/// 投票详情里回复的点赞，列表和点开后的回复页共用同一份状态。
class PostReplyLikes extends ChangeNotifier {
  PostReplyLikes(this._send);

  /// 发出点赞或取消，返回是否成功。
  final Future<bool> Function(Reply reply, bool like) _send;
  final _state = ReplyLikeState();
  bool _disposed = false;

  int startRead() => _state.startRead();
  void observe(Iterable<Reply> replies, int version) =>
      _state.observe(replies, version);
  Reply current(Reply reply) => _state.current(reply);
  bool pending(int id) => _state.pending(id);

  Future<void> toggle(Reply reply) async {
    final previous = _state.begin(reply);
    if (previous == null) return;
    notifyListeners();
    final success = await _send(reply, !previous.isLiked);
    if (_disposed) return;
    _state.finish(previous, success: success);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// 投票详情的回复列表：一条回复最多带两条子回复，其余的点开再看。
class PostReplyList extends StatelessWidget {
  const PostReplyList({
    super.key,
    required this.replies,
    required this.onReply,
    this.onOpenThread,
    this.onAuthorTap,
    this.menuOf,
    this.replyKeys,
    this.likes,
    this.postAuthorId,
  });

  final List<Reply> replies;
  final ValueChanged<Reply> onReply;
  final void Function(Reply parentReply, Reply? targetReply)? onOpenThread;
  final ValueChanged<int>? onAuthorTap;
  final List<LongPressMenuItem> Function(Reply reply)? menuOf;
  final Map<int, GlobalKey>? replyKeys;
  final PostReplyLikes? likes;
  final int? postAuthorId;

  @override
  Widget build(BuildContext context) {
    if (replies.isEmpty) return const PostReplyEmpty();

    final childrenByParent = <int, List<Reply>>{};
    for (final reply in replies) {
      final parentId = reply.parentReplyId;
      if (parentId != null) {
        childrenByParent.putIfAbsent(parentId, () => []).add(reply);
      }
    }
    var topLevel =
        replies.where((reply) => reply.parentReplyId == null).toList();
    if (topLevel.isEmpty) topLevel = replies;

    return Column(
      children: [
        for (final reply in topLevel)
          _thread(reply, childrenByParent[reply.id] ?? const []),
      ],
    );
  }

  Widget _thread(Reply root, List<Reply> children) {
    final total = math.max(root.childReplyCount, children.length);
    final open = onOpenThread;
    return PostReplyThread(
      root: _item(
        root,
        key: replyKeys?[root.id],
        onTap: total > 0 && open != null ? () => open(root, null) : null,
      ),
      total: total,
      onMore: open == null ? null : () => open(root, null),
      children: [
        for (final child in children.take(PostReplyThread.previewCount))
          _item(
            child,
            nested: true,
            threadAuthorId: root.authorId,
            onTap: open == null ? null : () => open(root, child),
          ),
      ],
    );
  }

  Widget _item(
    Reply reply, {
    Key? key,
    bool nested = false,
    int? threadAuthorId,
    VoidCallback? onTap,
  }) =>
      PostReplyItem(
        key: key,
        reply: likes?.current(reply) ?? reply,
        authorTag: reply.authorId == postAuthorId ? '楼主' : null,
        foldLongText: true,
        onLike: likes == null ? null : () => likes!.toggle(reply),
        likePending: likes?.pending(reply.id) ?? false,
        nested: nested,
        threadAuthorId: threadAuthorId,
        onReply: () => onReply(reply),
        onTap: onTap,
        onAuthorTap:
            onAuthorTap == null ? null : () => onAuthorTap!(reply.authorId),
        menu: menuOf == null ? null : () => menuOf!(reply),
      );
}

class PostReplyEmpty extends StatelessWidget {
  const PostReplyEmpty({super.key});

  @override
  Widget build(BuildContext context) {
    final color = AppThemeTokens.of(context).textSecondary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Center(
        child: Column(
          children: [
            Icon(Icons.chat_bubble_outline, size: 36, color: color),
            const SizedBox(height: 10),
            Text('还没有回复，来说点什么吧', style: TextStyle(fontSize: 13, color: color)),
          ],
        ),
      ),
    );
  }
}

/// 第一次读回复时的占位，与真实回复同样的头像和行高，读完不跳动。
class PostReplySkeleton extends StatelessWidget {
  const PostReplySkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final color = AppThemeTokens.of(context).surfaceMuted;
    Widget bar(double width, double top) => Container(
          width: width,
          height: 12,
          margin: EdgeInsets.only(top: top),
          decoration: BoxDecoration(
              color: color, borderRadius: BorderRadius.circular(6)),
        );
    return SkeletonPulse(
      child: Column(
        children: [
          for (final width in const [210.0, 150.0, 180.0])
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 34),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(radius: _avatarRadius, backgroundColor: color),
                  const SizedBox(width: _avatarGap),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [bar(84, 4), bar(width, 13)],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 点进来的、刚发出去的那条回复先亮一下，再淡掉。
class ReplyFlash extends StatelessWidget {
  const ReplyFlash({super.key, required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: active ? .1 : 0, end: 0),
        duration: const Duration(milliseconds: 1800),
        curve: const Interval(.6, 1),
        builder: (context, alpha, child) => ColoredBox(
          color: Theme.of(context).primaryColor.withValues(alpha: alpha),
          child: child,
        ),
        child: child,
      );
}

const _avatarRadius = 18.0;
const _avatarGap = 10.0;
const _nestedAvatarRadius = 12.0;
const _nestedAvatarGap = 8.0;

/// 子回复的头像与上一级的正文左缘对齐。
const _nestedIndent = 16 + _avatarRadius * 2 + _avatarGap;

/// 一条回复、缩进的前两条子回复，以及「展开其余 N 条回复」。各组之间只靠间距分开。
class PostReplyThread extends StatelessWidget {
  const PostReplyThread({
    super.key,
    required this.root,
    this.children = const [],
    this.total = 0,
    this.onMore,
  });

  /// 帖子里最多露出几条子回复。
  static const previewCount = 2;

  final Widget root;
  final List<Widget> children;

  /// 子回复总数，包括已经显示的 [children]。
  final int total;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final rest = total - children.length;
    final color = AppThemeTokens.of(context).onPrimaryContainer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        root,
        ...children,
        if (rest > 0)
          InkWell(
            key: const ValueKey('reply-thread-more'),
            onTap: onMore,
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: EdgeInsets.only(
                left: children.isEmpty
                    ? _nestedIndent
                    : _nestedIndent +
                        _nestedAvatarRadius * 2 +
                        _nestedAvatarGap,
                right: 16,
                bottom: 14,
              ),
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      children.isEmpty ? '展开 $rest 条回复' : '展开其余 $rest 条回复',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: color,
                      ),
                    ),
                  ),
                  Icon(Icons.keyboard_arrow_right_rounded,
                      size: 17, color: color),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// 一条回复：名字退后、正文最重，下面一行小字放时间和回复，赞靠右。
class PostReplyItem extends StatelessWidget {
  const PostReplyItem({
    super.key,
    required this.reply,
    required this.onReply,
    this.onTap,
    this.onAuthorTap,
    this.menu,
    this.onStickerLongPress,
    this.onImageLongPress,
    this.onLike,
    this.likePending = false,
    this.nested = false,
    this.threadAuthorId,
    this.authorTag,
    this.foldLongText = false,
  });

  final Reply reply;
  final VoidCallback onReply;

  /// 点正文和空白处；为空时等同于回复。
  final VoidCallback? onTap;
  final VoidCallback? onAuthorTap;

  /// 长按弹出的操作。
  final List<LongPressMenuItem> Function()? menu;
  final ValueChanged<AppSticker>? onStickerLongPress;
  final ValueChanged<String>? onImageLongPress;
  final VoidCallback? onLike;
  final bool likePending;

  /// 帖子里露出的子回复：缩进，头像和字号小一级。
  final bool nested;

  /// 层主。子回复直接回复层主时不写 @，回复别人才写。
  final int? threadAuthorId;

  /// 发帖人自己的回复在名字后面标出来。
  final String? authorTag;

  /// 帖子里太长的回复先收起，点开后的回复页显示全文。
  final bool foldLongText;

  /// 已经显示、还在等服务器确认的回复。
  bool get _sending => reply.id < 0;

  bool get _showsTarget =>
      reply.parentReplyId != null &&
      (threadAuthorId == null || reply.replyToUserId != threadAuthorId) &&
      (threadAuthorId == null ||
          reply.replyToUserId != null ||
          reply.replyTargetName.isNotEmpty);

  double get _radius => nested ? _nestedAvatarRadius : _avatarRadius;
  double get _gap => nested ? _nestedAvatarGap : _avatarGap;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Padding(
      padding: EdgeInsets.only(
          left: nested ? _nestedIndent : 16, top: nested ? 2 : 6),
      child: reply.isDeleted
          ? _deleted(tokens)
          : _sending
              ? IgnorePointer(
                  child:
                      Opacity(opacity: .55, child: _content(context, tokens)))
              : _content(context, tokens),
    );
  }

  /// 已删除的回复保留占位，下面的讨论还在。
  Widget _deleted(AppThemeTokens tokens) => Padding(
        padding: const EdgeInsets.only(right: 16, bottom: 10),
        child: Row(
          children: [
            CircleAvatar(
              radius: _radius,
              backgroundColor: tokens.surfaceMuted,
              child: Icon(Icons.person_off_outlined,
                  size: _radius, color: tokens.textTertiary),
            ),
            SizedBox(width: _gap),
            Expanded(
              child: Text('该回复已删除',
                  style: TextStyle(fontSize: 14, color: tokens.textSecondary)),
            ),
          ],
        ),
      );

  Widget _content(BuildContext context, AppThemeTokens tokens) {
    final author = reply.author;
    final entries = menu;
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          onTap: onAuthorTap,
          child: CachedAvatar(
            radius: _radius,
            imageUrl: author?.avatar.isNotEmpty == true
                ? ApiConstants.fullUrl(author!.avatar)
                : null,
            fallbackText: author?.nickname,
          ),
        ),
        SizedBox(width: _gap),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _name(context, tokens),
                    AiBotIdentity(user: author),
                    VisibleReplyBody(
                      reply: reply,
                      child: _ReplyContent(
                        reply: reply,
                        fontSize: nested ? 15 : 16,
                        showTarget: _showsTarget,
                        fold: foldLongText,
                        // 有长按菜单时，按在文字上也弹菜单，选字放在菜单里。
                        selectable: entries == null,
                        onStickerLongPress: onStickerLongPress,
                        onImageLongPress: onImageLongPress,
                        onTextTap: onTap ?? onReply,
                      ),
                    ),
                  ],
                ),
              ),
              _actions(tokens),
            ],
          ),
        ),
      ],
    );
    if (entries != null) {
      return LongPressMenu(
        items: () async {
          final items = entries();
          return [
            ...items.take(1),
            if (reply.hasTextContent)
              LongPressMenuItem(
                label: '选择文字',
                icon: Icons.text_fields_rounded,
                onTap: () => showSelectTextDialog(context, reply.bodyContent),
              ),
            ...items.skip(1),
          ];
        },
        onTap: onTap ?? onReply,
        child: row,
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap ?? onReply,
      child: row,
    );
  }

  Widget _name(BuildContext context, AppThemeTokens tokens) {
    final author = reply.author;
    return SizedBox(
      height: MediaQuery.textScalerOf(context).scale(nested ? 24 : 21),
      child: Row(
        children: [
          Flexible(
            child: GestureDetector(
              onTap: onAuthorTap,
              child: Text(
                author?.nickname ?? '匿名',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: nested ? 13 : 13.5,
                  height: 1.3,
                  fontWeight: FontWeight.w500,
                  color: tokens.textSecondary,
                ),
              ),
            ),
          ),
          if (author != null && !author.isAiBot) ...[
            const SizedBox(width: 5),
            PostLevelBadge(user: author, compact: true),
          ],
          if (authorTag != null) ...[
            const SizedBox(width: 4),
            PostNameTag(authorTag!),
          ],
        ],
      ),
    );
  }

  /// 时间、回复和赞。字小，点按区都撑到整行高。
  Widget _actions(AppThemeTokens tokens) {
    final style = TextStyle(fontSize: 12.5, color: tokens.textSecondary);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: _actionHeight),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: _actionLift),
            child: Text(
              _sending ? '发送中' : feedPostTime(reply.createdAt.toLocal()),
              style: style,
            ),
          ),
          Semantics(
            button: true,
            child: InkWell(
              key: ValueKey('reply-comment-${reply.id}'),
              onTap: onReply,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                constraints: const BoxConstraints(minHeight: _actionHeight),
                padding: const EdgeInsets.fromLTRB(14, 0, 14, _actionLift),
                alignment: Alignment.center,
                child: Text('回复',
                    style: style.copyWith(fontWeight: FontWeight.w600)),
              ),
            ),
          ),
          const Spacer(),
          if (onLike != null)
            _ReplyLikeButton(
              reply: reply,
              pending: likePending,
              onTap: onLike!,
            ),
        ],
      ),
    );
  }
}

const _actionHeight = 34.0;

/// 这一行离正文近、离下一条远，字比点按区的正中高一点。
const _actionLift = 4.0;

class _ReplyContent extends StatefulWidget {
  const _ReplyContent({
    required this.reply,
    required this.showTarget,
    required this.fold,
    required this.selectable,
    required this.fontSize,
    this.onStickerLongPress,
    this.onImageLongPress,
    this.onTextTap,
  });

  final Reply reply;
  final bool showTarget;
  final bool fold;
  final bool selectable;
  final double fontSize;
  final ValueChanged<AppSticker>? onStickerLongPress;
  final ValueChanged<String>? onImageLongPress;
  final VoidCallback? onTextTap;

  @override
  State<_ReplyContent> createState() => _ReplyContentState();
}

class _ReplyContentState extends State<_ReplyContent> {
  static const _foldedLines = 8;
  static const _stickerSize = 104.0;

  bool _expanded = false;

  Reply get reply => widget.reply;

  void _openMention(BuildContext context, String term) {
    final userId = reply.mentionUserId(term);
    if (userId != null) AppNavigation.openUserHome(context, userId: userId);
  }

  Widget _text(BuildContext context, String prefix) {
    final text = '$prefix${reply.bodyContent}';
    // 短回复占绝大多数，不必测量。
    if (!widget.fold || _expanded || text.length < 60 && !text.contains('\n')) {
      return _body(context, prefix);
    }
    return LayoutBuilder(builder: (context, constraints) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(_style(context)),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: _foldedLines,
      )..layout(maxWidth: constraints.maxWidth);
      final folded = painter.didExceedMaxLines;
      painter.dispose();
      if (!folded) return _body(context, prefix);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _body(context, prefix, maxLines: _foldedLines),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _expanded = true),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                '显示更多',
                style: _style(context).copyWith(
                    color: AppThemeTokens.of(context).onPrimaryContainer),
              ),
            ),
          ),
        ],
      );
    });
  }

  TextStyle _style(BuildContext context) => TextStyle(
        fontSize: widget.fontSize,
        height: 1.45,
        color: AppThemeTokens.of(context).textPrimary,
      );

  /// 收起时不可选字：可选文字限制行数后会变成一个能滚动的小框。
  Widget _body(BuildContext context, String prefix, {int? maxLines}) {
    final tokens = AppThemeTokens.of(context);
    return PostContentLinkText(
      text: '$prefix${reply.bodyContent}',
      highlightTerms: reply.mentionTerms,
      onHighlightTap: (term) => _openMention(context, term),
      leadingTextEnd: prefix.length,
      leadingTextStyle: TextStyle(color: tokens.onPrimaryContainer),
      selectable: widget.selectable && maxLines == null,
      maxLines: maxLines,
      overflow: maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
      onPlainTextTap: widget.onTextTap,
      style: _style(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefix = widget.showTarget ? reply.replyTargetPrefix : '';
    final content = <Widget>[];
    if (reply.hasTextContent || prefix.isNotEmpty) {
      content.add(_text(context, prefix));
    }
    if (reply.hasSticker) {
      final sticker = appStickerById(reply.stickerId);
      content.add(
        GestureDetector(
          onLongPress: sticker == null || widget.onStickerLongPress == null
              ? null
              : () => widget.onStickerLongPress!(sticker),
          child: CachedNetworkImage(
            key: ValueKey('reply-sticker-${reply.id}'),
            imageUrl: ApiConstants.fullUrl(reply.stickerUrl),
            width: _stickerSize,
            height: _stickerSize,
            fit: BoxFit.contain,
            placeholder: (_, __) => sticker == null
                ? const SizedBox(
                    width: _stickerSize,
                    height: _stickerSize,
                    child: Center(child: CircularProgressIndicator()),
                  )
                : Image.asset(
                    sticker.thumbnailAsset,
                    width: _stickerSize,
                    height: _stickerSize,
                    fit: BoxFit.contain,
                  ),
            errorWidget: (_, __, ___) => sticker == null
                ? const SizedBox(
                    width: _stickerSize,
                    height: _stickerSize,
                    child: Icon(Icons.broken_image_outlined),
                  )
                : Image.asset(
                    sticker.thumbnailAsset,
                    width: _stickerSize,
                    height: _stickerSize,
                    fit: BoxFit.contain,
                  ),
          ),
        ),
      );
    }

    if (reply.images.any(ReplyImageMedia.hasAnyImageUrl)) {
      content.add(
        ReplyImageMedia(
          images: reply.images,
          onImageLongPress: widget.onImageLongPress,
        ),
      );
    }

    if (content.isEmpty) return _text(context, prefix);
    // 表情和图片没有文字自带的行距，与名字隔开一点。
    if (!reply.hasTextContent && prefix.isEmpty) {
      content.insert(0, const SizedBox.shrink());
    }
    if (content.length == 1) return content.single;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var index = 0; index < content.length; index++) ...[
          if (index > 0) const SizedBox(height: 8),
          content[index],
        ],
      ],
    );
  }
}

/// 名字后面的浅色小标签：版块头衔、楼主。
class PostNameTag extends StatelessWidget {
  const PostNameTag(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: tokens.tagBackground,
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w700,
          color: tokens.tagText,
        ),
      ),
    );
  }
}

class PostLevelBadge extends StatelessWidget {
  const PostLevelBadge({super.key, required this.user, this.compact = false});

  final User user;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = AppIconTints.tone(
        Color(user.levelColorValue), AppThemeTokens.of(context).isDark);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 5, vertical: 1),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(compact ? 3 : 4),
      ),
      child: Text(
        user.levelLabel,
        style: TextStyle(
          fontSize: compact ? 9 : 10,
          fontWeight: FontWeight.w700,
          color: foreground,
        ),
      ),
    );
  }
}

/// 评论点赞按钮：贴右缘，点按区含右边距，pending 时禁用连点。
/// 自身拦截点击，绝不触发外层 onReply。
class _ReplyLikeButton extends StatelessWidget {
  const _ReplyLikeButton({
    required this.reply,
    required this.pending,
    required this.onTap,
  });

  final Reply reply;
  final bool pending;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return LikeButton(
      liked: reply.isLiked,
      count: reply.likeCount,
      onTap: pending ? null : onTap,
      iconKey: ValueKey('reply-like-icon-${reply.id}-${reply.isLiked}'),
      activeIcon: Icons.favorite,
      idleIcon: Icons.favorite_border,
      idleColor: Theme.of(context).colorScheme.onSurfaceVariant,
      size: 17,
      gap: 4,
      textStyle: const TextStyle(fontSize: 12.5),
      showZero: false,
      countFirst: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 16, _actionLift),
      minHeight: _actionHeight - _actionLift,
    );
  }
}
