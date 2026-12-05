import '../theme/app_theme_style.dart';
import '../theme/app_theme_tokens.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/api_constants.dart';
import '../models/post.dart';
import '../providers/auth_provider.dart';
import '../screens/image_viewer_screen.dart';
import '../screens/user_home_screen.dart';
import '../utils/governed_post_image_cache.dart';
import '../utils/image_decode_size.dart';
import '../utils/post_image_cache.dart';
import '../utils/post_media_access.dart';
import 'cached_avatar.dart';
import 'post_media/post_media_view.dart';
import 'app_card.dart';

final class _CardTokens {
  static Color cardBg(BuildContext context) => AppThemeTokens.of(context).card;

  static Color borderColor(BuildContext context) =>
      AppThemeTokens.of(context).cardBorder;

  static Color titleColor(BuildContext context) =>
      AppThemeTokens.of(context).textPrimary;

  static Color subColor(BuildContext context) =>
      AppThemeTokens.of(context).textSecondary;

  static Color accent(BuildContext context, bool isDark) =>
      AppThemeStyle.of(context).identity(isDark
          ? const Color(0xFFFFA06D) // theme: fixed 集市模块识别色
          : const Color(0xFFFF7A45)); // theme: fixed 集市模块识别色

  static Color accentSoft(BuildContext context, bool isDark) =>
      AppThemeStyle.of(context).identity(isDark
          ? const Color(0xFFFFA06D).withValues(alpha: 0.14) // theme: fixed 集市模块识别色
          : const Color(0xFFFFF0E8)); // theme: fixed 集市模块识别色

  static Color accentLabel(BuildContext context, bool isDark) => isDark
      ? accent(context, isDark)
      : AppThemeStyle.of(context).identity(const Color(0xFF9D360A));

  static Color priceColor(bool _) =>
      const Color(0xFFE76F51); // theme: fixed 金额语义色

  static Color skeletonBg(BuildContext context) =>
      AppThemeTokens.of(context).surfaceMuted;

  static Color skeletonIcon(BuildContext context) =>
      AppThemeTokens.of(context).textDisabled;

  static const double cardRadius = 18;
}

class MarketPostCard extends StatelessWidget {
  final Post post;
  final VoidCallback? onTap;
  final bool compact;
  final bool incidentList;
  final ValueChanged<int>? onAuthorTap;

  const MarketPostCard({
    super.key,
    required this.post,
    this.onTap,
    this.compact = false,
    this.incidentList = false,
    this.onAuthorTap,
  });

  String _marketTypeLabel(Post post) {
    switch (post.postType) {
      case 'sell':
        return '出售';
      case 'buy':
        return '求购';
      case 'proxy':
        return '办事';
      case 'lost':
        return '寻物';
      case 'found':
        return '招领';
      default:
        return '';
    }
  }

  String? _marketStatusLabel(Post post) {
    if (post.isMarketExpired) return '过期待确认';
    if (post.status == 'sold') return '已售出';
    if (post.status == 'closed') return '已结束';
    return post.postType == 'sell' ? '出售中' : null;
  }

  @override
  Widget build(BuildContext context) {
    if (incidentList) return _buildIncidentRow(context);
    if (compact) {
      return _buildGridCard(context);
    } else {
      return _buildListCard(context);
    }
  }

  Widget _buildIncidentRow(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final images =
        post.images.where((image) => image.url.trim().isNotEmpty).toList();
    final at = post.lostFoundAt?.toLocal();
    final locale = MaterialLocalizations.of(context);
    final placeAndTime = [
      if (post.lostFoundPlace.isNotEmpty) post.lostFoundPlace,
      if (at != null)
        '${locale.formatShortMonthDay(at)} '
            '${locale.formatTimeOfDay(TimeOfDay.fromDateTime(at), alwaysUse24HourFormat: true)}',
    ].join(' · ');
    // 老帖的地点和时间仍可能写在正文里。
    final subtitle = placeAndTime.isNotEmpty
        ? placeAndTime
        : (post.title.isNotEmpty ? post.content.trim() : '');

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AppCardMaterial(
        color: _CardTokens.cardBg(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(_CardTokens.cardRadius),
          side: BorderSide(color: _CardTokens.borderColor(context)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(_CardTokens.cardRadius),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '${_marketTypeLabel(post)} · ',
                              style: TextStyle(
                                color: _CardTokens.accentLabel(context, isDark),
                              ),
                            ),
                            TextSpan(
                              text: post.title.isNotEmpty
                                  ? post.title
                                  : post.content,
                            ),
                          ],
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          height: 1.3,
                          fontWeight: FontWeight.w700,
                          color: _CardTokens.titleColor(context),
                        ),
                      ),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: _CardTokens.subColor(context),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (images.isNotEmpty) ...[
                  const SizedBox(width: 12),
                  _buildCover(context, images, 56, 56, isDark,
                      isGrid: false, showTypeBadge: false),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Compact list card (the main market card) ──────────────────────

  Widget _buildListCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final validImages =
        post.images.where((img) => img.url.trim().isNotEmpty).toList();
    final isSold = post.status == 'sold' || post.status == 'closed';
    final accent = _CardTokens.accent(context, isDark);
    final title = post.title.isNotEmpty ? post.title : post.content;
    final typeLabel = _marketTypeLabel(post);
    final statusLabel = _marketStatusLabel(post);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(_CardTokens.cardRadius),
          onTap: onTap,
          child: AppCardSurface(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _CardTokens.cardBg(context),
              borderRadius: BorderRadius.circular(_CardTokens.cardRadius),
              border: Border.all(color: _CardTokens.borderColor(context)),
              boxShadow: [
                if (!isDark)
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.025),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Left: image (96×96, with type badge)
                if (validImages.isNotEmpty)
                  _buildCover(context, validImages, 96, 96, isDark,
                      isGrid: false)
                else
                  _buildNoImageCover(96, 96, context, isGrid: false),
                const SizedBox(width: 10),
                // Right: compact info
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Row 1: title + time
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                height: 1.2,
                                color: _CardTokens.titleColor(context),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _formatTime(post.createdAt),
                            style: TextStyle(
                              fontSize: 11,
                              color: _CardTokens.subColor(context),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      // Row 2: price + status badge
                      Row(
                        children: [
                          if (post.postType != 'lost' &&
                              post.postType != 'found') ...[
                            if (post.price > 0) ...[
                              Text(
                                '¥',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w900,
                                  color: isSold
                                      ? _CardTokens.subColor(context)
                                      : _CardTokens.priceColor(isDark),
                                ),
                              ),
                              Text(
                                post.price.toStringAsFixed(
                                    post.price.truncateToDouble() == post.price
                                        ? 0
                                        : 2),
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w900,
                                  height: 1.0,
                                  color: isSold
                                      ? _CardTokens.subColor(context)
                                      : _CardTokens.priceColor(isDark),
                                ),
                              ),
                            ] else ...[
                              Text(
                                post.postType == 'buy' ? '求购' : '面议',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: accent,
                                ),
                              ),
                            ],
                            const SizedBox(width: 6),
                          ],
                          if (statusLabel != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 2),
                              decoration: BoxDecoration(
                                color: isSold
                                    ? Colors.grey.withValues(alpha: 0.08)
                                    : _CardTokens.accentSoft(context, isDark),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                statusLabel,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: isSold ? Colors.grey : accent,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          if (typeLabel.isNotEmpty && statusLabel == null) ...[
                            const SizedBox(width: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 2),
                              decoration: BoxDecoration(
                                color: _CardTokens.accentSoft(context, isDark),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                typeLabel,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: accent,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 6),
                      // Row 3: tags + user
                      _buildMarketNote(context),
                      Row(
                        children: [
                          if (post.marketTags.isNotEmpty) ...[
                            Expanded(
                              child: Text(
                                post.marketTags.take(2).join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: _CardTokens.subColor(context),
                                ),
                              ),
                            ),
                          ] else
                            Expanded(
                              child: _buildUserLine(context, isDark),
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
      ),
    );
  }

  Widget _buildUserLine(BuildContext context, bool isDark) {
    final authUser = context.watch<AuthProvider?>()?.user;
    final isMyPost = authUser != null && post.author?.id == authUser.id;
    final displayAvatar =
        isMyPost ? authUser.avatar : (post.author?.avatar ?? '');
    final displayNickname =
        isMyPost ? authUser.nickname : (post.author?.nickname ?? '匿名');

    return Row(
      children: [
        GestureDetector(
          onTap: () => _openAuthor(context),
          child: CachedAvatar(
            radius: 7,
            imageUrl: displayAvatar.isNotEmpty
                ? ApiConstants.fullUrl(displayAvatar)
                : null,
            fallbackText: displayNickname,
          ),
        ),
        const SizedBox(width: 4),
        Flexible(
          child: GestureDetector(
            onTap: () => _openAuthor(context),
            child: Text(
              displayNickname,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                color: _CardTokens.subColor(context),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ── Grid card (unchanged layout, just tokens) ────────────────────

  Widget _buildGridCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final validImages =
        post.images.where((img) => img.url.trim().isNotEmpty).toList();

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(_CardTokens.cardRadius),
        onTap: onTap,
        child: AppCardSurface(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: _CardTokens.cardBg(context),
            borderRadius: BorderRadius.circular(_CardTokens.cardRadius),
            border: Border.all(color: _CardTokens.borderColor(context)),
            boxShadow: [
              if (!isDark)
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (validImages.isNotEmpty)
                _buildCover(context, validImages, double.infinity, null, isDark,
                    isGrid: true)
              else
                _buildNoImageCover(double.infinity, 0, context, isGrid: true),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (post.title.isNotEmpty || post.content.isNotEmpty)
                      Text(
                        post.title.isNotEmpty ? post.title : post.content,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          height: 1.25,
                          color: _CardTokens.titleColor(context),
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    const SizedBox(height: 6),
                    if (post.marketTags.isNotEmpty) ...[
                      _buildMarketTags(context, isDark, maxTags: 2),
                      const SizedBox(height: 6),
                    ],
                    _buildPriceRow(context, isDark),
                    _buildMarketNote(context),
                    const SizedBox(height: 8),
                    _buildGridUserInfo(context, isDark),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMarketNote(BuildContext context) {
    final deadline = post.marketExpiresAt?.toLocal();
    final String note;
    if (const ['lost', 'found'].contains(post.postType) &&
        post.lostFoundAt != null) {
      final at = post.lostFoundAt!.toLocal();
      final locale = MaterialLocalizations.of(context);
      note = '${locale.formatShortDate(at)} ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(at))} · ${post.lostFoundPlace}';
    } else if (const ['lost', 'found'].contains(post.postType) &&
        post.title.isNotEmpty && post.content.isNotEmpty) {
      note = post.content;
    } else if (post.postType == 'proxy' && post.status == 'normal' &&
        !post.isMarketExpired && deadline != null) {
      final localizations = MaterialLocalizations.of(context);
      note = '截止 ${localizations.formatShortDate(deadline)} '
          '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(deadline))}';
    } else {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text(
        note,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, color: _CardTokens.subColor(context)),
      ),
    );
  }

  // ── Cover & helpers ───────────────────────────────────────────────

  Widget _buildCover(BuildContext context, List<PostImage> images, double width,
      double? height, bool isDark,
      {required bool isGrid, bool showTypeBadge = true}) {
    // 封面是列表/网格缩略图，按显示像素挑 thumb 档位；大图变体未就绪时
    // 保持骨架屏，不把服务端回退 URL 当成可用原图。
    final validImagesForCover = images
        .where((image) => image.resolvedOriginUrl.trim().isNotEmpty)
        .toList(growable: false);
    final count = images.length;
    final imageUrls = images
        .where((image) => image.url.trim().isNotEmpty)
        .map((image) => ApiConstants.fullUrl(image.url))
        .toList();
    final cover = validImagesForCover.isEmpty
        ? null
        : _selectCoverResource(
            context, validImagesForCover.first, width, height);
    final imgUrl = imageUrls.isEmpty ? '' : imageUrls[0];

    final coverUrl = cover?.url ?? imgUrl;
    final access = resolvePostMediaAccess(context, post);
    Widget imageWidget = coverUrl.isEmpty
        ? _buildSkeleton(context)
        : CachedNetworkImage(
            // 治理隐藏的帖子图片在服务端已降级为 private。作者在自己的主页
            // （/user/:id/market-posts 对作者本人会返回 moderated_hidden）里
            // 沿用公开缓存会直接裂图，必须切到鉴权私有通道。
            cacheManager: access.isAuthorized
                ? GovernedPostImageCache.instance.manager
                : PostImageCache.manager,
            cacheKey:
                access.isAuthorized ? access.cacheKeyFor(coverUrl) : null,
            httpHeaders: access.isAuthorized ? access.httpHeaders : null,
            imageUrl: coverUrl,
            fit: BoxFit.cover,
            width: width,
            height: height,
            memCacheWidth: cover?.decodeWidth,
            memCacheHeight: cover?.decodeHeight,
            fadeInDuration: const Duration(milliseconds: 200),
            placeholder: (_, __) => _buildSkeleton(context),
            errorWidget: (context, url, error) {
              // 鉴权模式下失败多半是权限已撤回，不是脏缓存；此时清理公开缓存
              // 既无效也危险（同一 URL 可能仍是别的帖子的公开资源）。
              if (!access.isAuthorized) {
                Future.microtask(() => PostImageCache.manager.removeFile(url));
              }
              return _buildSkeleton(context);
            },
          );

    if (isGrid) {
      imageWidget = AspectRatio(aspectRatio: 1, child: imageWidget);
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _openImageViewer(context, images, 0),
      child: ClipRRect(
        borderRadius: isGrid
            ? const BorderRadius.vertical(
                top: Radius.circular(_CardTokens.cardRadius))
            : BorderRadius.circular(14),
        child: Stack(
          children: [
            imageWidget,
            if (showTypeBadge)
              Positioned(
                left: 4,
                top: 4,
                child: _buildImageBadge(_marketTypeLabel(post)),
              ),
            if (post.status == 'sold' || post.status == 'closed')
              Positioned(
                right: 4,
                top: 4,
                child: _buildStatusCornerBadge(
                  post.status == 'sold' ? '已售出' : '已结束',
                ),
              )
            else if (count > 1)
              Positioned(
                right: 4,
                top: 4,
                child: _buildImageBadge('$count图'),
              ),
          ],
        ),
      ),
    );
  }

  /// 封面档位选择：列表/网格封面只需要 thumb 档（480 长边）。
  ///
  /// 复用帖子媒体的状态感知选择，避免 pending/failed 变体把大原图带入
  /// 商品列表；小图和旧接口仍保留原图兜底。
  _CoverResource _selectCoverResource(
    BuildContext context,
    PostImage image,
    double width,
    double? height,
  ) {
    final target = calculateImageDecodeTarget(
      logicalSize: Size(width, height ?? width),
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      maxLongEdge: imageThumbLongEdge,
      fallbackLogicalSize: const Size(96, 96),
    );
    final selection = PostMediaView.resourceForPostImage(image, target);
    return _CoverResource(
      url: selection.url,
      decodeWidth: selection.shouldResize ? target.width : null,
      decodeHeight: selection.shouldResize ? target.height : null,
    );
  }

  Widget _buildImageBadge(String label) {
    if (label.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _buildStatusCornerBadge(String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _buildSkeleton(BuildContext context) {
    return Container(
      color: _CardTokens.skeletonBg(context),
      child: Center(
        child: Icon(Icons.image_outlined,
            color: _CardTokens.skeletonIcon(context), size: 24),
      ),
    );
  }

  Widget _buildNoImageCover(double width, double height, BuildContext context,
      {required bool isGrid}) {
    final placeholder = Container(
      width: width,
      height: isGrid ? null : height,
      decoration: BoxDecoration(
        color: _CardTokens.skeletonBg(context),
        borderRadius: isGrid
            ? const BorderRadius.vertical(
                top: Radius.circular(_CardTokens.cardRadius))
            : BorderRadius.circular(14),
      ),
      child: Center(
        child: Icon(
          _getCategoryIcon(),
          color: _CardTokens.skeletonIcon(context),
          size: 28,
        ),
      ),
    );

    if (!isGrid) return placeholder;

    return AspectRatio(
      aspectRatio: 1,
      child: Stack(
        children: [
          Positioned.fill(child: placeholder),
          Positioned(
            left: 4,
            top: 4,
            child: _buildImageBadge(_marketTypeLabel(post)),
          ),
        ],
      ),
    );
  }

  IconData _getCategoryIcon() {
    switch (post.postType) {
      case 'sell':
        return Icons.sell_outlined;
      case 'buy':
        return Icons.shopping_cart_outlined;
      case 'proxy':
        return Icons.assignment_outlined;
      case 'lost':
        return Icons.search_off_rounded;
      case 'found':
        return Icons.search_rounded;
      default:
        return Icons.image_outlined;
    }
  }

  Widget _buildPriceRow(BuildContext context, bool isDark,
      {bool showViews = false}) {
    final isLostOrFound = post.postType == 'lost' || post.postType == 'found';
    final isSold = post.status == 'sold' || post.status == 'closed';
    final accent = _CardTokens.accent(context, isDark);
    final statusLabel = _marketStatusLabel(post);
    final typeLabel = _marketTypeLabel(post);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (!isLostOrFound) ...[
          if (post.price > 0) ...[
            Text(
              '¥',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w900,
                color: isSold
                    ? _CardTokens.subColor(context)
                    : _CardTokens.priceColor(isDark),
              ),
            ),
            Text(
              post.price.toStringAsFixed(
                  post.price.truncateToDouble() == post.price ? 0 : 2),
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w900,
                height: 1.0,
                color: isSold
                    ? _CardTokens.subColor(context)
                    : _CardTokens.priceColor(isDark),
              ),
            ),
          ] else ...[
            Text(
              post.postType == 'buy' ? '求购' : '面议',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w900,
                color: accent,
              ),
            ),
          ],
          const SizedBox(width: 8),
        ],
        if (statusLabel != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: isSold
                  ? Colors.grey.withValues(alpha: 0.1)
                  : _CardTokens.accentSoft(context, isDark),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              statusLabel,
              style: TextStyle(
                fontSize: 10,
                color: isSold ? Colors.grey : accent,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        if (isLostOrFound && typeLabel.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: _CardTokens.accentSoft(context, isDark),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              typeLabel,
              style: TextStyle(
                fontSize: 10,
                color: accent,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        if (showViews && post.viewCount > 0) ...[
          const Spacer(),
          Text(
            '${post.viewCount}浏览',
            style: TextStyle(
              fontSize: 11,
              color: _CardTokens.subColor(context),
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildMarketTags(BuildContext context, bool isDark,
      {int maxTags = 2}) {
    final tags = post.marketTags.take(maxTags).toList(growable: false);
    final accent = _CardTokens.accent(context, isDark);
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: tags
          .map(
            (tag) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: _CardTokens.accentSoft(context, isDark),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                tag,
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.0,
                  color: accent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _buildGridUserInfo(BuildContext context, bool isDark) {
    final authUser = context.watch<AuthProvider?>()?.user;
    final isMyPost = authUser != null && post.author?.id == authUser.id;
    final displayAvatar =
        isMyPost ? authUser.avatar : (post.author?.avatar ?? '');
    final displayNickname =
        isMyPost ? authUser.nickname : (post.author?.nickname ?? '匿名');

    return Row(
      children: [
        GestureDetector(
          onTap: () => _openAuthor(context),
          child: CachedAvatar(
            radius: 10,
            imageUrl: displayAvatar.isNotEmpty
                ? ApiConstants.fullUrl(displayAvatar)
                : null,
            fallbackText: displayNickname,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: GestureDetector(
            onTap: () => _openAuthor(context),
            child: Text(
              displayNickname,
              style: TextStyle(
                fontSize: 12,
                color: AppThemeTokens.of(context).textSecondary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
    );
  }

  void _openAuthor(BuildContext context) {
    final author = post.author;
    if (author == null) return;
    if (onAuthorTap != null) {
      onAuthorTap!(author.id);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => UserHomeScreen(userId: author.id)),
    );
  }

  void _openImageViewer(
    BuildContext context,
    List<PostImage> images,
    int initialIndex,
  ) {
    if (images.isEmpty) return;
    final items =
        images.map(PostMediaView.viewerItemFor).toList(growable: false);
    final access = resolvePostMediaAccess(context, post);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ImageViewerScreen(
          items: items,
          initialIndex: initialIndex,
          httpHeaders: access.httpHeaders,
          cacheManager: access.isAuthorized
              ? GovernedPostImageCache.instance.manager
              : null,
          cacheKeyBuilder: access.isAuthorized ? access.cacheKeyFor : null,
        ),
      ),
    );
  }

  String _formatTime(DateTime dateTime) {
    final now = DateTime.now();
    final diff = now.difference(dateTime);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前';
    if (diff.inHours < 24) return '${diff.inHours}小时前';
    if (diff.inDays < 7) return '${diff.inDays}天前';
    return '${dateTime.month}/${dateTime.day}';
  }
}

/// 封面图片资源选择结果。
class _CoverResource {
  const _CoverResource({
    required this.url,
    required this.decodeWidth,
    required this.decodeHeight,
  });

  final String url;
  final int? decodeWidth;
  final int? decodeHeight;
}
