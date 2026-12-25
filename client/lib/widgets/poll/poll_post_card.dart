import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/api_constants.dart';
import '../../models/poll.dart';
import '../../models/post.dart';
import '../../providers/auth_provider.dart';
import '../../providers/poll_provider.dart';
import '../../providers/post_provider.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_text_styles.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/app_feedback.dart';
import '../../utils/post_media_access.dart';
import '../../utils/post_share_link.dart';
import '../cached_avatar.dart';
import '../feed/feed_post_action_menu.dart';
import '../feed/feed_post_layout.dart';
import '../feed/post_detail_parts.dart';
import '../post_content_link_text.dart';
import '../post_media/post_media_view.dart';
import 'poll_option_tile.dart';
import '../app_card.dart';
import '../../theme/app_haptics.dart';
import '../motion/busy_label.dart';
import '../motion/pressable_scale.dart';

enum PollCardVariant {
  homeCompact,
  centerFull,
  profileCompact,

  /// 详情页：作者行在外面，内容直接铺在页面上。
  detail,
}

class PollPostCard extends StatefulWidget {
  final Post post;
  final VoidCallback? onTap;
  final ValueChanged<int>? onAuthorTap;
  final ValueChanged<Post>? onPostUpdated;

  /// 为空时评论按钮沿用整条帖子的跳转。
  final VoidCallback? onCommentTap;
  final PollCardVariant variant;

  /// 详情页由外层统一管理正文与评论之间的间隔。
  final EdgeInsetsGeometry? margin;

  /// 卡片右上角操作菜单回调（FEED-3）。为空时不渲染菜单。
  final ValueChanged<FeedPostAction>? onPostAction;
  final bool allowNotInterested;
  final bool allowHideAuthor;
  final bool allowReport;

  const PollPostCard({
    super.key,
    required this.post,
    this.onTap,
    this.onAuthorTap,
    this.onPostUpdated,
    this.onCommentTap,
    this.onPostAction,
    this.allowNotInterested = true,
    this.allowHideAuthor = true,
    this.allowReport = true,
    this.variant = PollCardVariant.homeCompact,
    this.margin,
  });

  @override
  State<PollPostCard> createState() => _PollPostCardState();
}

class _PollPostCardState extends State<PollPostCard> {
  Set<int> _selected = const {};

  @override
  void initState() {
    super.initState();
    _selected = (widget.post.pollMeta?.chosenOptionIds ?? const []).toSet();
  }

  @override
  void didUpdateWidget(covariant PollPostCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = (widget.post.pollMeta?.chosenOptionIds ?? const []).toSet();
    if (!_sameSet(_selected, next)) {
      _selected = next;
    }
  }

  /// 当前登录用户是否是本帖作者（仅当渲染操作菜单时调用）。
  bool _isMine(BuildContext context) {
    final user = context.read<AuthProvider>().user;
    return user != null && widget.post.authorId == user.id;
  }

  void _toggle(int optionId) {
    final poll = widget.post.pollMeta;
    if (poll == null || !poll.canVote) return;
    AppHaptics.tick();
    setState(() {
      if (poll.isMultiple) {
        final next = Set<int>.from(_selected);
        if (next.contains(optionId)) {
          next.remove(optionId);
        } else {
          if (next.length >= poll.maxChoices) {
            AppFeedback.info('最多选择 ${poll.maxChoices} 项', context: context);
            return;
          }
          next.add(optionId);
        }
        _selected = next;
      } else {
        _selected = {optionId};
      }
    });
  }

  Future<void> _submit() async {
    if (_selected.isEmpty) return;
    final poll = widget.post.pollMeta!;
    final result = await context
        .read<PollProvider>()
        .submitBallot(poll.id, _selected.toList());
    if (!mounted) return;
    if (result != null) {
      AppHaptics.success();
      widget.onPostUpdated?.call(result);
    } else {
      final message = context.read<PollProvider>().mutationError(poll.id);
      if (message != null) {
        AppFeedback.error(message, context: context);
      }
    }
  }

  Future<void> _toggleLike() async {
    if (!context.read<AuthProvider>().isLoggedIn) {
      AppFeedback.info('请先登录', context: context);
      return;
    }
    final provider = context.read<PostProvider>();
    if (provider.isLikePending(widget.post.id)) return;
    final post = widget.post;
    final request = provider.toggleLikeOptimistic(post);
    widget.onPostUpdated?.call(provider.postFor(post.id) ?? post);
    final result = await request;
    if (mounted && result.status != LikeMutationStatus.success) {
      widget.onPostUpdated
          ?.call(result.reconciledPost ?? result.originalPost ?? post);
    }
  }

  @override
  Widget build(BuildContext context) {
    final poll = widget.post.pollMeta!;
    final provider = context.watch<PollProvider>();
    final isMutating = provider.isMutating(poll.id);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = AppThemeTokens.of(context);
    final detail = widget.variant == PollCardVariant.detail;
    final full = detail || widget.variant == PollCardVariant.centerFull;
    final primary = Theme.of(context).colorScheme.primary;
    final options = full ? poll.options : poll.options.take(4).toList();
    final chosen = poll.chosenOptionIds.toSet();
    final hasChanges = !_sameSet(_selected, chosen);
    final canSubmit = poll.canVote && _selected.isNotEmpty && hasChanges;
    final authorName = widget.post.author?.nickname ?? '匿名用户';

    final menu = widget.onPostAction == null
        ? null
        : FeedPostActionMenu(
            isMine: _isMine(context),
            isDark: isDark,
            onAction: widget.onPostAction!,
            allowNotInterested: widget.allowNotInterested,
            allowHideAuthor: widget.allowHideAuthor,
            allowReport: widget.allowReport,
          );
    final metaStyle =
        AppTextStyles.feedMeta.copyWith(color: colors.textSecondary);
    final content = <Widget>[
      if (widget.post.feedText.isNotEmpty)
        detail
            ? PostContentLinkText(
                text: widget.post.feedText,
                selectable: true,
                style: TextStyle(
                  fontSize: 17,
                  height: 1.5,
                  color: colors.textPrimary,
                ),
              )
            : FeedPostText(widget.post.feedText),
      if (widget.post.images.any(
        (image) => image.resolvedOriginUrl.isNotEmpty,
      )) ...[
        const SizedBox(height: AppSpacing.sm),
        PostMediaView(
          images: widget.post.images,
          variant: full ? PostMediaVariant.detail : PostMediaVariant.homeFeed,
          onTap: widget.onTap,
          access: resolvePostMediaAccess(context, widget.post),
        ),
      ],
      const SizedBox(height: 10),
      for (final (index, option) in options.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 7),
          child: PollOptionTile(
            option: option,
            index: index,
            selected: _selected.contains(option.id),
            multiple: poll.isMultiple,
            enabled: poll.canVote && !isMutating,
            showResult: poll.resultsVisible,
            onTap: () => _toggle(option.id),
          ),
        ),
      if (poll.options.length > options.length)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text('还有 ${poll.options.length - options.length} 个选项',
              style: metaStyle.copyWith(color: colors.onPrimaryContainer)),
        ),
      Text(
        [
          '${poll.participantCount} 人参与',
          poll.isMultiple ? '多选，最多 ${poll.maxChoices} 项' : '单选',
          _remainingText(poll.remainingSeconds, poll.isClosed),
        ].join(' · '),
        style: metaStyle,
      ),
      if (full && !poll.resultsVisible) ...[
        const SizedBox(height: 4),
        Text(_visibilityHint(poll), style: metaStyle),
      ],
      // 列表里选了才出现提交按钮，详情页可投时一直在。
      if (canSubmit || isMutating || (full && poll.canVote)) ...[
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          height: 44,
          child: PressableScale(
            enabled: canSubmit && !isMutating,
            child: FilledButton(
              onPressed: canSubmit && !isMutating ? _submit : null,
              style: FilledButton.styleFrom(
                backgroundColor: colors.primaryFill,
                foregroundColor: colors.onPrimaryFill,
                shape: const StadiumBorder(),
              ),
              child: BusyLabel(
                label: _actionLabel(poll, _selected, hasChanges),
                busy: isMutating,
              ),
            ),
          ),
        ),
      ],
      if (detail) ...[
        const SizedBox(height: 10),
        Text('非官方投票，结果只代表参与同学的选择。', style: metaStyle),
      ],
    ];
    if (detail) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: content,
            ),
          ),
          PostDetailFooter(
            post: widget.post,
            onComment: widget.onCommentTap ?? widget.onTap,
            onLike: _toggleLike,
          ),
        ],
      );
    }

    // 点赞不重建整个列表，点赞数跟随这一条帖子。
    final live = context.select<PostProvider?, Post?>(
            (provider) => provider?.postFor(widget.post.id)) ??
        widget.post;
    final actions = FeedPostActions(
      replyCount: widget.post.replyCount,
      likeCount: live.likeCount,
      viewCount: widget.post.viewCount,
      liked: live.isLiked,
      onComment: widget.onCommentTap ?? widget.onTap,
      onLike: _toggleLike,
      onShare: () => sharePostLink(context, widget.post),
    );

    if (widget.variant != PollCardVariant.centerFull) {
      return FeedPostLayout(
        nickname: authorName,
        avatar: widget.post.author?.avatar ?? '',
        author: widget.post.author,
        meta: '${feedPostTime(widget.post.createdAt)} · 投票',
        badges: [
          if (widget.post.isActivePinned) FeedPostBadge.pinned(context, '置顶'),
        ],
        menu: menu,
        onTap: widget.onTap,
        onAuthorTap: widget.onAuthorTap == null
            ? null
            : () => widget.onAuthorTap!(widget.post.authorId),
        children: [...content, actions],
      );
    }

    return AppCard(
      margin: widget.margin ?? const EdgeInsets.only(bottom: 10),
      elevation: 0,
      color: colors.card,
      applyCardStyle: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppShape.of(context).lg),
        side: BorderSide(color: colors.cardBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  InkWell(
                    onTap: widget.onAuthorTap == null
                        ? null
                        : () => widget.onAuthorTap!(widget.post.authorId),
                    customBorder: const CircleBorder(),
                    child: CachedAvatar(
                      radius: 17,
                      imageUrl: widget.post.author?.avatar.isNotEmpty == true
                          ? ApiConstants.fullUrl(widget.post.author!.avatar)
                          : null,
                      fallbackText: authorName,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(authorName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w600)),
                        Text(
                          feedPostTime(widget.post.createdAt),
                          style: TextStyle(
                              fontSize: 11.5,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: primary.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text('校园投票',
                        style: TextStyle(
                            color: primary,
                            fontSize: 11,
                            fontWeight: FontWeight.w700)),
                  ),
                  if (menu != null) ...[const SizedBox(width: 4), menu],
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              ...content,
              actions,
            ],
          ),
        ),
      ),
    );
  }

  bool _sameSet(Set<int> a, Set<int> b) =>
      a.length == b.length && a.containsAll(b);

  String _actionLabel(PollMeta poll, Set<int> selected, bool hasChanges) {
    if (poll.hasVoted && !hasChanges) return '已提交选择';
    if (selected.isEmpty) return poll.isMultiple ? '选择后提交' : '选择一项后投票';
    return poll.hasVoted ? '确认修改' : '提交选择';
  }

  String _visibilityHint(PollMeta poll) {
    switch (poll.resultsVisibility) {
      case 'after_end':
        return poll.isClosed ? '投票已结束，结果即将公开' : '结果将在投票结束后公开';
      case 'private':
        return poll.hasVoted ? '已参与 · 结果仅创建者可见' : '结果仅创建者可见';
      case 'after_vote':
        return poll.hasVoted ? '已参与' : '投票后可查看结果';
      default:
        return '结果将在满足公开条件后显示';
    }
  }

  String _remainingText(int seconds, bool closed) {
    if (closed || seconds <= 0) return '已结束';
    final duration = Duration(seconds: seconds);
    if (duration.inDays > 0) return '还剩${duration.inDays}天';
    if (duration.inHours > 0) return '还剩${duration.inHours}小时';
    return '还剩${duration.inMinutes}分钟';
  }
}
