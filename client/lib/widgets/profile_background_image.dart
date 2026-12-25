import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../config/api_constants.dart';
import '../models/user.dart';
import '../theme/app_theme_tokens.dart';
import '../utils/post_image_cache.dart';

/// 个人主页背景图：优先用预览图，失败再取原图，没有设置时用默认图。
class ProfileBackgroundImage extends StatelessWidget {
  const ProfileBackgroundImage({
    super.key,
    required this.user,
    this.cacheManager,
  });

  final User user;
  final BaseCacheManager? cacheManager;

  @override
  Widget build(BuildContext context) {
    if (user.background.isEmpty) {
      return Image.asset(
        'assets/images/morenbeijing.jpeg',
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
      );
    }

    final originalUrl = ApiConstants.fullUrl(user.background);
    final previewUrl = user.backgroundPreviewUrl.isNotEmpty
        ? ApiConstants.fullUrl(user.backgroundPreviewUrl)
        : originalUrl;
    final imageWidth = (MediaQuery.sizeOf(context).width *
            MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(200, 1920);

    Widget buildImage(String imageUrl, {bool allowOriginalFallback = false}) {
      return CachedNetworkImage(
        imageUrl: imageUrl,
        cacheManager: cacheManager ?? PostImageCache.manager,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        memCacheWidth: imageWidth,
        alignment: Alignment.center,
        placeholder: (_, __) => Container(
          color: AppThemeTokens.of(context).surfaceMuted,
        ),
        errorWidget: (_, __, ___) {
          if (allowOriginalFallback) {
            return buildImage(originalUrl);
          }
          return Image.asset(
            'assets/images/morenbeijing.jpeg',
            fit: BoxFit.cover,
          );
        },
      );
    }

    return ClipRect(
      child: buildImage(previewUrl,
          allowOriginalFallback: previewUrl != originalUrl),
    );
  }
}
