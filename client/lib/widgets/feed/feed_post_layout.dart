import 'package:flutter/material.dart';

import '../../config/api_constants.dart';
import '../../models/user.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_text_styles.dart';
import '../../theme/app_theme_tokens.dart';
import '../ai_bot_identity.dart';
import '../app_card.dart';
import '../cached_avatar.dart';
import '../post_content_link_text.dart';
import '../motion/like_button.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 外层已经铺好同色的实色底，里面的帖子不再各画一层，页头图的渐隐才能露出来。
class FeedSharedSurface extends InheritedWidget {
  const FeedSharedSurface({super.key, required super.child});

  static Color colorOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FeedSharedSurface>() == null
          ? AppThemeTokens.of(context).card
          : Colors.transparent;

  @override
  bool updateShouldNotify(FeedSharedSurface oldWidget) => false;
}

/// 列表里的帖子骨架：头像单独一列，名字、正文、图片和互动与名字左对齐。
///
/// 帖子铺满宽度连成一条，用细线隔开；首页、版块、投票、个人主页和搜索共用。
/// 底色固定为实色，不做成毛玻璃。
class FeedPostLayout extends StatelessWidget {
  const FeedPostLayout({
    super.key,
    required this.nickname,
    required this.avatar,
    required this.meta,
    required this.children,
    this.author,
    this.badges = const [],
    this.menu,
    this.onTap,
    this.onLongPress,
    this.onAuthorTap,
  });

  final String nickname;

  /// 未拼接域名的头像路径，空串显示昵称首字。
  final String avatar;

  /// 名字后面的一行小灰字，例如「8分钟前 · 学习交流」。
  final String meta;
  final User? author;
  final List<Widget> badges;
  final Widget? menu;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onAuthorTap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return AppCardSurface(
      applyCardStyle: false,
      themeArt: false,
      followCardOpacity: false,
      decoration: BoxDecoration(color: FeedSharedSurface.colorOf(context)),
      foregroundDecoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.divider, width: .5)),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  onTap: onAuthorTap,
                  customBorder: const CircleBorder(),
                  child: CachedAvatar(
                    radius: 20,
                    imageUrl:
                        avatar.isEmpty ? null : ApiConstants.fullUrl(avatar),
                    fallbackText: nickname,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        height: MediaQuery.textScalerOf(context).scale(22),
                        child: Row(
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  Flexible(
                                    child: InkWell(
                                      onTap: onAuthorTap,
                                      child: Text(
                                        nickname,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTextStyles.feedAuthor
                                            .copyWith(
                                                color: tokens.textPrimary),
                                      ),
                                    ),
                                  ),
                                  for (final badge in badges) ...[
                                    const SizedBox(width: 5),
                                    badge,
                                  ],
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      meta,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.feedTime.copyWith(
                                          color: tokens.textSecondary),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (menu != null)
                              // 菜单的点按区比这一行高，溢出部分不撑开行高。
                              SizedBox(
                                width: 28,
                                child: OverflowBox(
                                  maxWidth: 44,
                                  maxHeight: 44,
                                  child: menu,
                                ),
                              ),
                          ],
                        ),
                      ),
                      AiBotIdentity(user: author),
                      const SizedBox(height: 2),
                      ...children,
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 列表正文：最多五行，放不下时补「显示全文」，点击沿用整条帖子的跳转。
class FeedPostText extends StatelessWidget {
  const FeedPostText(this.text, {super.key, this.maxLines = 5});

  final String text;
  final int maxLines;

  /// 长文只取几行放得下的字数去排版，否则滑动时会为看不到的内容整篇排一遍。
  /// 按最窄的字宽（字号的四分之一）估算；落在网址中间时把网址留完整。
  String _preview(double width, double fontSize) {
    var end = (maxLines * width / fontSize * 4).ceil();
    if (text.length <= end) return text;
    for (final link in extractPostContentLinks(text)) {
      if (link.start < end && link.end > end) end = link.end;
    }
    // 不把表情拆成半个。
    if (end < text.length && (text.codeUnitAt(end) & 0xFC00) == 0xDC00) end++;
    return text.substring(0, end);
  }

  /// 按量好的最后一行行尾截断并补省略号，省得引擎在长文里逐字找省略号的位置。
  String _cutAtLastLine(TextPainter painter, String preview, double width) {
    final end = painter
        .getPositionForOffset(Offset(width, painter.height - 1))
        .offset;
    // 网址被截断后会打不开，交给引擎省略。
    if (extractPostContentLinks(preview)
        .any((link) => link.start < end && link.end > end - 4)) {
      return preview;
    }
    var line = preview.substring(0, end).trimRight().characters;
    final last = painter.computeLineMetrics().last;
    if (last.width + last.height > width) line = line.skipLast(2);
    return '$line…';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final style = AppTextStyles.feedBody.copyWith(color: tokens.textPrimary);
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScaler = MediaQuery.textScalerOf(context);
        final preview = _preview(
            constraints.maxWidth, textScaler.scale(style.fontSize ?? 16));
        final painter = TextPainter(
          text: TextSpan(
            text: preview,
            style: DefaultTextStyle.of(context).style.merge(style),
          ),
          textDirection: Directionality.of(context),
          textScaler: textScaler,
          maxLines: maxLines,
        )..layout(maxWidth: constraints.maxWidth);
        final clipped =
            painter.didExceedMaxLines || preview.length < text.length;
        final shown = painter.didExceedMaxLines
            ? _cutAtLastLine(painter, preview, constraints.maxWidth)
            : preview;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PostContentLinkText(
              text: shown,
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
            if (clipped)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '显示全文',
                  style: AppTextStyles.feedBody
                      .copyWith(color: tokens.onPrimaryContainer),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 名字后面的小标签（置顶、精华、限制展示）。
class FeedPostBadge extends StatelessWidget {
  const FeedPostBadge(this.label,
      {super.key, required this.color, required this.background});

  FeedPostBadge.featured(BuildContext context, this.label, {super.key})
      : color = AppThemeTokens.of(context).feedFeaturedText,
        background = AppThemeTokens.of(context).feedFeaturedSurface;

  FeedPostBadge.pinned(BuildContext context, this.label, {super.key})
      : color = AppThemeTokens.of(context).textSecondary,
        background = AppThemeTokens.of(context).surfaceMuted;

  final String label;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(AppShape.of(context).sm * .75),
        ),
        child: Text(
          label,
          style: AppTextStyles.feedBadge.copyWith(color: color),
        ),
      );
}

/// 平铺一排的互动：评论、赞、浏览、分享。
class FeedPostActions extends StatelessWidget {
  const FeedPostActions({
    super.key,
    required this.replyCount,
    required this.likeCount,
    required this.liked,
    this.viewCount,
    this.large = false,
    required this.onShare,
    this.onComment,
    this.onLike,
  });

  final int replyCount;
  final int likeCount;

  /// 为空时不显示浏览数。
  final int? viewCount;

  /// 详情页用大一号的图标和数字。
  final bool large;
  final bool liked;
  final VoidCallback? onComment;
  final VoidCallback? onLike;
  final VoidCallback onShare;

  TextStyle get _textStyle => large
      ? AppTextStyles.feedMeta.copyWith(fontSize: 14)
      : AppTextStyles.feedMeta;

  @override
  Widget build(BuildContext context) {
    final color = AppThemeTokens.of(context).textSecondary;
    return Transform.translate(
      // 图标自带点按留白，左移后与正文左缘对齐。
      offset: const Offset(-6, 0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _slot(_action(
            key: const ValueKey('post-card-comment'),
            icon: AppIcons.comment,
            semantics: '评论',
            label: replyCount > 0 ? '$replyCount' : null,
            color: color,
            onTap: onComment,
          )),
          _slot(LikeButton(
            key: const ValueKey('post-card-like'),
            liked: liked,
            count: likeCount,
            showZero: false,
            onTap: onLike,
            size: large ? 21 : 18,
            minHeight: large ? 46 : 40,
            textStyle: _textStyle,
          )),
          if (viewCount != null)
            _slot(_action(
              icon: AppIcons.views,
              semantics: '浏览',
              label: '$viewCount',
              color: color,
            )),
          Transform.translate(
            // 详情页的互动行与上方细线等宽，分享贴右缘。
            offset: Offset(large ? 12 : 0, 0),
            child: _action(
              key: const ValueKey('post-card-share'),
              icon: AppIcons.share,
              semantics: '分享帖子',
              color: color,
              onTap: onShare,
            ),
          ),
        ],
      ),
    );
  }

  /// 数字为 0 时只留图标，位置不随数字出现而移动。
  Widget _slot(Widget child) => ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 56),
        child: Align(
          alignment: Alignment.centerLeft,
          widthFactor: 1,
          heightFactor: 1,
          child: child,
        ),
      );

  Widget _action({
    Key? key,
    required IconData icon,
    required String semantics,
    required Color color,
    String? label,
    VoidCallback? onTap,
  }) =>
      Semantics(
        button: onTap != null,
        label: semantics,
        child: InkWell(
          key: key,
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: large ? 46 : 40),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: large ? 21 : 18, color: color),
                  if (label != null) ...[
                    const SizedBox(width: 5),
                    Text(label, style: _textStyle.copyWith(color: color)),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
}

/// 列表里的相对时间，一周以前显示月日。
String feedPostTime(DateTime time) {
  final diff = DateTime.now().difference(time);
  if (diff.inMinutes < 1) return '刚刚';
  if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前';
  if (diff.inHours < 24) return '${diff.inHours}小时前';
  if (diff.inDays < 7) return '${diff.inDays}天前';
  return '${time.month}/${time.day}';
}
