import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/api_constants.dart';
import '../../models/post.dart';
import '../../models/user.dart';
import '../../providers/auth_provider.dart';
import '../../providers/post_provider.dart';
import '../../providers/social_provider.dart';
import '../../theme/app_haptics.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/post_share_link.dart';
import '../ai_bot_identity.dart';
import '../cached_avatar.dart';
import '../motion/spring_pop.dart';
import '../post_reply/post_reply_list.dart' show PostLevelBadge, PostNameTag;
import 'feed_post_layout.dart';

/// 帖子和投票详情正文上方的作者行，右侧是关注按钮。
class PostDetailAuthor extends StatefulWidget {
  PostDetailAuthor({required this.author, this.title = '', this.onTap})
      : super(key: ValueKey('post-detail-author-${author.id}'));

  final User author;

  /// 作者在这个版块的头衔。
  final String title;
  final VoidCallback? onTap;

  @override
  State<PostDetailAuthor> createState() => _PostDetailAuthorState();
}

class _PostDetailAuthorState extends State<PostDetailAuthor> {
  /// 帖子接口不带关注状态，读到之前不显示按钮。
  bool? _following;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final auth = context.read<AuthProvider>();
    if (widget.author.isAiBot || auth.user?.id == widget.author.id) return;
    if (!auth.isLoggedIn) {
      _following = false;
      return;
    }
    // 读取会通知监听者，避开当前这一帧的构建。
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  Future<void> _load() async {
    if (!mounted) return;
    final profile =
        await context.read<SocialProvider?>()?.getUserProfile(widget.author.id);
    if (mounted && profile != null) {
      setState(() => _following = profile.isFollowing);
    }
  }

  Future<void> _toggle() async {
    if (_busy) return;
    if (!context.read<AuthProvider>().isLoggedIn) {
      Navigator.pushNamed(context, '/login');
      return;
    }
    final social = context.read<SocialProvider>();
    final posts = context.read<PostProvider>();
    final auth = context.read<AuthProvider>();
    final next = !_following!;
    setState(() => _busy = true);
    final ok = next
        ? await social.follow(widget.author.id)
        : await social.unfollow(widget.author.id);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _following = next;
    });
    if (ok) {
      if (next) AppHaptics.light();
      auth.refreshUser();
      posts.invalidateFollowingFeed();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final author = widget.author;
    final following = _following;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              key: const ValueKey('post-detail-author'),
              onTap: widget.onTap,
              child: Row(
                children: [
                  CachedAvatar(
                    radius: 21,
                    imageUrl: author.avatar.isEmpty
                        ? null
                        : ApiConstants.fullUrl(author.avatar),
                    fallbackText: author.nickname,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                author.nickname,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 16,
                                  height: 1.25,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ),
                            if (!author.isAiBot) ...[
                              const SizedBox(width: 5),
                              PostLevelBadge(user: author, compact: true),
                            ],
                            if (widget.title.isNotEmpty) ...[
                              const SizedBox(width: 5),
                              PostNameTag(widget.title),
                            ],
                          ],
                        ),
                        if (author.isAiBot)
                          AiBotIdentity(user: author)
                        else
                          Text(
                            '诚信 ${author.creditScore}%',
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.4,
                              color: tokens.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (following != null) ...[
            const SizedBox(width: 10),
            SpringPop(
              active: following,
              child: Material(
                color: following ? tokens.surfaceMuted : tokens.textPrimary,
                borderRadius: BorderRadius.circular(18),
                child: InkWell(
                  onTap: _busy ? null : _toggle,
                  borderRadius: BorderRadius.circular(18),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 17, vertical: 7),
                    child: Text(
                      following ? '已关注' : '关注',
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.3,
                        fontWeight: FontWeight.w700,
                        color: following
                            ? tokens.textSecondary
                            : tokens.isDark
                                ? Colors.black
                                : Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 正文下面：一行发布时间、版块和浏览数，再是评论、赞、分享。
class PostDetailFooter extends StatelessWidget {
  const PostDetailFooter({
    super.key,
    required this.post,
    this.tags = const [],
    this.onComment,
    this.onLike,
  });

  final Post post;

  /// 时间和浏览数之间的内容：版块、标签等。
  final List<Widget> tags;
  final VoidCallback? onComment;
  final VoidCallback? onLike;

  /// [tags] 里的文字也用这个样式。
  static TextStyle metaStyle(BuildContext context) => TextStyle(
        fontSize: 14,
        height: 1.3,
        color: AppThemeTokens.of(context).textSecondary,
      );

  static String _time(DateTime value) {
    final time = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    final year = time.year == DateTime.now().year ? '' : '${time.year}年';
    return '${two(time.hour)}:${two(time.minute)} · '
        '$year${time.month}月${time.day}日';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final style = metaStyle(context);
    final line = BorderSide(color: tokens.divider, width: .5);
    final items = [
      if (post.isFeatured || post.waterSectionFeatured)
        Text('精华',
            style: style.copyWith(
                color: tokens.feedFeaturedText, fontWeight: FontWeight.w600)),
      Text(_time(post.createdAt), style: style),
      ...tags,
      Text.rich(
        TextSpan(children: [
          TextSpan(
            text: '${post.viewCount}',
            style: TextStyle(
                fontWeight: FontWeight.w700, color: tokens.textPrimary),
          ),
          const TextSpan(text: ' 浏览'),
        ]),
        style: style,
      ),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(border: Border(bottom: line)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 14),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 4,
              children: [
                for (final (index, item) in items.indexed) ...[
                  if (index > 0) Text(' · ', style: style),
                  item,
                ],
              ],
            ),
            const SizedBox(height: 14),
            DecoratedBox(
              key: const ValueKey('post-detail-action-bar'),
              decoration: BoxDecoration(border: Border(top: line)),
              child: FeedPostActions(
                large: true,
                replyCount: post.replyCount,
                likeCount: post.likeCount,
                liked: post.isLiked,
                onComment: onComment,
                onLike: onLike,
                onShare: () => sharePostLink(context, post),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
