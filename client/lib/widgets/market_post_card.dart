import '../theme/app_palette.dart';
import '../theme/app_theme_tokens.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/api_constants.dart';
import '../models/post.dart';
import '../providers/auth_provider.dart';
import '../screens/user_home_screen.dart';
import '../utils/governed_post_image_cache.dart';
import '../utils/image_decode_size.dart';
import '../utils/post_image_cache.dart';
import '../utils/post_media_access.dart';
import 'cached_avatar.dart';
import 'post_media/post_media_view.dart';
import 'app_card.dart';

class MarketPostCard extends StatelessWidget {
  static Color priceColor(bool isDark) => isDark
      ? const Color(0xFFFFAB85) // theme: fixed 金额语义色
      : const Color(0xFFC2410C); // theme: fixed 金额语义色

  final Post post;
  final VoidCallback? onTap;
  final bool compact;
  final ValueChanged<int>? onAuthorTap;

  const MarketPostCard({
    super.key,
    required this.post,
    this.onTap,
    this.compact = false,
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

  @override
  Widget build(BuildContext context) =>
      compact ? _buildGridCard(context) : _buildListCard(context);

  List<PostImage> get _validImages =>
      post.images.where((image) => image.url.trim().isNotEmpty).toList();

  String get _title => post.title.isNotEmpty ? post.title : post.content;

  bool get _finished => post.status == 'sold' || post.status == 'closed';

  Widget _surface(
    BuildContext context, {
    required Widget child,
    EdgeInsets? padding,
  }) {
    final radius = BorderRadius.circular(AppShape.of(context).lg);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: AppCardSurface(
          followCardOpacity: false,
          applyCardStyle: true,
          clipBehavior: Clip.antiAlias,
          padding: padding,
          decoration: BoxDecoration(
            color: AppThemeTokens.of(context).card,
            borderRadius: radius,
          ),
          child: child,
        ),
      ),
    );
  }

  // ── 列表 ─────────────────────────────────────────────────────────

  Widget _buildListCard(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final images = _validImages;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: _surface(
        context,
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SizedBox.square(
                dimension: 92,
                child: images.isNotEmpty
                    ? _buildCover(context, images, 92, 92)
                    : ColoredBox(
                        color: tokens.primaryContainer,
                        child: Icon(_categoryIcon,
                            size: 28, color: tokens.onPrimaryContainer),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  _buildPriceRow(context),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(child: _buildUserLine(context)),
                      const SizedBox(width: 8),
                      Text(
                        _formatTime(post.createdAt),
                        style: TextStyle(
                          fontSize: 12.5,
                          color: tokens.textSecondary,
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
    );
  }

  Widget _buildUserLine(BuildContext context) {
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
            radius: 9,
            imageUrl: displayAvatar.isNotEmpty
                ? ApiConstants.fullUrl(displayAvatar)
                : null,
            fallbackText: displayNickname,
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: GestureDetector(
            onTap: () => _openAuthor(context),
            child: Text(
              displayNickname,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                color: AppThemeTokens.of(context).textSecondary,
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ── 双列 ─────────────────────────────────────────────────────────

  Widget _buildGridCard(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final images = _validImages;
    return _surface(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (images.isNotEmpty)
            AspectRatio(
              aspectRatio: _coverRatio(images.first),
              child: _buildCover(context, images, double.infinity, null),
            )
          else
            // 没有图片时标题就是封面，下方不再重复。
            AspectRatio(
              aspectRatio: 1.14,
              child: Container(
                color: tokens.primaryContainer,
                padding: const EdgeInsets.all(14),
                alignment: Alignment.bottomLeft,
                child: Text(
                  _title,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 18,
                    height: 1.3,
                    fontWeight: FontWeight.w700,
                    color: tokens.onPrimaryContainer,
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 9, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (images.isNotEmpty && _title.isNotEmpty) ...[
                  Text(
                    _title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                ],
                _buildPriceRow(context),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 封面按原图比例错落排开，过长过扁的收进可读范围。
  double _coverRatio(PostImage image) {
    final width = image.file?.width ?? 0;
    final height = image.file?.height ?? 0;
    if (width <= 0 || height <= 0) return 1.14;
    return (width / height).clamp(.93, 1.43);
  }

  // ── Cover & helpers ───────────────────────────────────────────────

  Widget _buildCover(
    BuildContext context,
    List<PostImage> images,
    double width,
    double? height,
  ) {
    // 封面是列表/网格缩略图，按显示像素挑 thumb 档位；大图变体未就绪时
    // 保持骨架屏，不把服务端回退 URL 当成可用原图。
    final validImagesForCover = images
        .where((image) => image.resolvedOriginUrl.trim().isNotEmpty)
        .toList(growable: false);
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
    final imageWidget = coverUrl.isEmpty
        ? _buildSkeleton(context)
        : CachedNetworkImage(
            // 治理隐藏的帖子图片在服务端已降级为 private。作者在自己的主页
            // （/user/:id/market-posts 对作者本人会返回 moderated_hidden）里
            // 沿用公开缓存会直接裂图，必须切到鉴权私有通道。
            cacheManager: access.isAuthorized
                ? GovernedPostImageCache.instance.manager
                : PostImageCache.manager,
            cacheKey: access.isAuthorized ? access.cacheKeyFor(coverUrl) : null,
            httpHeaders: access.isAuthorized ? access.httpHeaders : null,
            imageUrl: coverUrl,
            fit: BoxFit.cover,
            width: width,
            height: height ?? double.infinity,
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

    return Stack(
      fit: StackFit.expand,
      children: [
        imageWidget,
        if (_finished)
          Positioned(
            left: 8,
            top: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                // theme: fixed — 照片上的状态标记
                color: const Color(0x8C000000),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                post.status == 'sold' ? '已售出' : '已结束',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
      ],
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

  Widget _buildSkeleton(BuildContext context) {
    return Container(
      color: AppThemeTokens.of(context).surfaceMuted,
      child: Center(
        child: Icon(Icons.image_outlined,
            color: AppThemeTokens.of(context).textDisabled, size: 24),
      ),
    );
  }

  IconData get _categoryIcon {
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

  /// 价格或进度，后面跟类型和交易方式。
  Widget _buildPriceRow(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final price = post.price;
    final main = switch (post.postType) {
      'found' => '待认领',
      'lost' => '寻找中',
      _ when price > 0 =>
        '¥${price.toStringAsFixed(price.truncateToDouble() == price ? 0 : 2)}',
      _ => '面议',
    };
    final isAmount = main.startsWith('¥');
    final label = _finished
        ? (post.status == 'sold' ? '已售出' : '已结束')
        : [_marketTypeLabel(post), ...post.marketTags.take(2)]
            .where((text) => text.isNotEmpty && text != main)
            .join('，');
    return Text.rich(
      TextSpan(
        text: main,
        style: TextStyle(
          fontSize: isAmount ? 18 : 15,
          fontWeight: FontWeight.w700,
          color: _finished
              ? tokens.textSecondary
              : isAmount
                  ? priceColor(tokens.isDark)
                  : main == '面议'
                      ? tokens.textPrimary
                      : tokens.success,
        ),
        children: [
          TextSpan(
            text: '  $label',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w400,
              color: tokens.textSecondary,
            ),
          ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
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
