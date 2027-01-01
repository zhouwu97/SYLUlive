import 'package:flutter/material.dart';

import '../../utils/canteen_image_url.dart';
import '../app_cached_image.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 商家状态图片：下架只改变客户端渲染，不修改服务端原图或文件记录。
class CanteenStatusImage extends StatelessWidget {
  final String imageUrl;
  final bool offline;
  final BoxFit fit;
  final double? width;
  final double? height;

  /// 与 CachedNetworkImage 同名的解码尺寸参数；为空时按显示尺寸自动计算。
  final int? memCacheWidth;
  final int? memCacheHeight;
  final int? maxWidthDiskCache;
  // 保留字符串参数兼容现有调用点；新页面应使用 thumb/medium/original。
  final String? variant;
  final Widget Function(BuildContext, String, Object)? errorWidget;
  final Widget Function(BuildContext, String)? placeholder;

  const CanteenStatusImage({
    super.key,
    required this.imageUrl,
    this.offline = false,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.memCacheWidth,
    this.memCacheHeight,
    this.maxWidthDiskCache,
    this.variant,
    this.errorWidget,
    this.placeholder,
  });

  static const _grayscaleMatrix = <double>[
    0.2126,
    0.7152,
    0.0722,
    0,
    0,
    0.2126,
    0.7152,
    0.0722,
    0,
    0,
    0.2126,
    0.7152,
    0.0722,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ];

  @override
  Widget build(BuildContext context) {
    final selectedVariant = variant == null
        ? CanteenImageVariant.original
        : CanteenImageVariant.fromName(variant!) ??
            CanteenImageVariant.original;
    final originalUrl = canteenImageUrl(
      imageUrl,
      variant: CanteenImageVariant.original,
    );
    final variantUrl = canteenImageUrl(imageUrl, variant: selectedVariant);
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    final decodeWidth = memCacheWidth ??
        _decodeDimension(width, devicePixelRatio, selectedVariant);
    final decodeHeight = memCacheHeight ??
        _decodeDimension(height, devicePixelRatio, selectedVariant);
    // 服务端变体已压缩；与帖子共用原始缓存文件，避免二次磁盘缩放的
    // 重复解码和失败后残留的缩放流。显示尺寸只约束内存解码。
    final diskWidth = maxWidthDiskCache;
    final child = variantUrl.isEmpty
        ? _buildPlaceholder(context)
        : _buildNetworkImage(
            context,
            variantUrl,
            originalUrl: originalUrl,
            allowOriginalFallback: variantUrl != originalUrl,
            decodeWidth: decodeWidth,
            decodeHeight: decodeHeight,
            diskWidth: diskWidth,
            loadingImageUrl: selectedVariant == CanteenImageVariant.medium
                ? canteenImageUrl(imageUrl, variant: CanteenImageVariant.thumb)
                : null,
          );
    if (!offline) return child;
    return ColorFiltered(
      colorFilter: const ColorFilter.matrix(_grayscaleMatrix),
      child: child,
    );
  }

  Widget _buildNetworkImage(
    BuildContext context,
    String url, {
    required String originalUrl,
    required bool allowOriginalFallback,
    required int? decodeWidth,
    required int? decodeHeight,
    required int? diskWidth,
    String? loadingImageUrl,
  }) {
    return AppCachedImage.public(
      imageUrl: url,
      fit: fit,
      width: width,
      height: height,
      memCacheWidth: decodeWidth,
      memCacheHeight: decodeHeight,
      maxWidthDiskCache: diskWidth,
      errorWidget: (context, failedUrl, error) {
        // 缩略图未生成或已被清理时回退原图，不能把整张卡片判定为无图。
        if (allowOriginalFallback && originalUrl.isNotEmpty) {
          return _buildNetworkImage(
            context,
            originalUrl,
            originalUrl: originalUrl,
            allowOriginalFallback: false,
            decodeWidth: decodeWidth,
            decodeHeight: decodeHeight,
            diskWidth: diskWidth,
          );
        }
        return errorWidget?.call(context, failedUrl, error) ??
            _buildPlaceholder(context);
      },
      placeholder: (context, _) {
        // 详情先复用首页的小图缓存，中图完成后替换，避免等待期间一直空白。
        if (loadingImageUrl != null && loadingImageUrl != url) {
          return AppCachedImage.public(
            imageUrl: loadingImageUrl,
            width: width,
            height: height,
            fit: fit,
            memCacheWidth: 480,
            placeholder: (context, _) => _buildPlaceholder(context),
            errorWidget: (context, _, __) => _buildPlaceholder(context),
          );
        }
        return placeholder?.call(context, url) ?? _buildPlaceholder(context);
      },
    );
  }

  Widget _buildPlaceholder(BuildContext context) {
    return placeholder?.call(context, imageUrl) ??
        const ColoredBox(
          color: Color(0x14000000),
          child: Center(child: Icon(AppIcons.bowl)),
        );
  }

  int? _decodeDimension(
    double? logicalDimension,
    double devicePixelRatio,
    CanteenImageVariant variant,
  ) {
    final variantLimit = _diskWidth(variant);
    // width/height 传 double.infinity（如 Expanded 内铺满）表示"跟随父约束"，
    // 而非有限尺寸；infinity.round() 会抛异常，必须回落到变体上限。
    if (logicalDimension == null ||
        !logicalDimension.isFinite ||
        logicalDimension <= 0) {
      return variantLimit;
    }
    final pixels = (logicalDimension * devicePixelRatio).round();
    if (variantLimit == null) return pixels > 0 ? pixels : null;
    return pixels.clamp(1, variantLimit).toInt();
  }

  int? _diskWidth(CanteenImageVariant variant) => switch (variant) {
        CanteenImageVariant.thumb => 480,
        CanteenImageVariant.medium => 1280,
        CanteenImageVariant.original => null,
      };
}
