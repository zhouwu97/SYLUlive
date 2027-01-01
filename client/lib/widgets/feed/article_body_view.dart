import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../config/api_constants.dart';
import '../../models/article_blocks.dart';
import '../../models/post.dart';
import '../../screens/image_viewer_screen.dart';
import '../../theme/app_theme_tokens.dart';
import '../../utils/governed_post_image_cache.dart';
import '../../utils/post_image_cache.dart';
import '../../utils/post_media_access.dart';
import '../motion/image_viewer_route.dart';
import '../post_content_link_text.dart';
import '../post_media/post_media_view.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 供发布前预览与详情页共用的图片解析来源。
class ArticleImageSource {
  const ArticleImageSource({
    this.postImage,
    this.localPath,
    this.caption = '',
  });

  final PostImage? postImage;
  final String? localPath;
  final String caption;
}

/// 图文混排文章的唯一只读渲染组件，供帖子详情页与编辑器「发布前预览」共用。
class ArticleBodyView extends StatelessWidget {
  const ArticleBodyView({
    super.key,
    required this.title,
    required this.blocks,
    required this.resolveImage,
    this.access = const PostMediaAccess.public(),
    this.selectable = true,
  });

  /// 从已发布/加载的 [Post] 构建文章正文。
  factory ArticleBodyView.fromPost(
    Post post, {
    Key? key,
    PostMediaAccess access = const PostMediaAccess.public(),
  }) {
    final byFileId = <int, PostImage>{
      for (final img in post.images)
        if (img.fileId > 0) img.fileId: img,
    };
    return ArticleBodyView(
      key: key,
      title: post.title,
      blocks: post.articleBlocks?.blocks ?? const [],
      access: access,
      resolveImage: (block) => ArticleImageSource(
        postImage: byFileId[block.fileId],
        caption: block.caption,
      ),
    );
  }

  final String title;
  final List<ArticleBlock> blocks;
  final ArticleImageSource? Function(ArticleBlock block) resolveImage;
  final PostMediaAccess access;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final gallerySources = <ArticleImageSource>[];
    final blockGalleryIndex = <String, int>{};
    for (final block in blocks) {
      if (block.type != ArticleBlockType.image) continue;
      final source = resolveImage(block);
      if (source == null) continue;
      final hasLocal = source.localPath != null && source.localPath!.isNotEmpty;
      final hasNet = source.postImage != null &&
          source.postImage!.resolvedOriginUrl.trim().isNotEmpty;
      if (!hasLocal && !hasNet) continue;
      blockGalleryIndex[block.id] = gallerySources.length;
      gallerySources.add(source);
    }

    final children = <Widget>[];
    final trimmedTitle = title.trim();
    if (trimmedTitle.isNotEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Text(
            trimmedTitle,
            style: TextStyle(
              fontSize: 22,
              height: 1.38,
              fontWeight: FontWeight.w800,
              color: tokens.textPrimary,
            ),
          ),
        ),
      );
    }

    for (final block in blocks) {
      switch (block.type) {
        case ArticleBlockType.heading:
          if (block.text.trim().isEmpty) continue;
          children.add(
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 8),
              child: Text(
                block.text.trim(),
                style: TextStyle(
                  fontSize: 18,
                  height: 1.45,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
            ),
          );
          break;

        case ArticleBlockType.paragraph:
          if (block.text.trim().isEmpty) continue;
          children.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: PostContentLinkText(
                text: block.text,
                selectable: selectable,
                style: TextStyle(
                  fontSize: 16.5,
                  height: 1.72,
                  color: tokens.textPrimary,
                ),
              ),
            ),
          );
          break;

        case ArticleBlockType.divider:
          children.add(
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Divider(
                height: 1,
                thickness: 1,
                color: tokens.outline.withValues(alpha: 0.7),
              ),
            ),
          );
          break;

        case ArticleBlockType.image:
          final galleryIndex = blockGalleryIndex[block.id];
          if (galleryIndex == null) continue;
          final source = gallerySources[galleryIndex];
          children.add(
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GestureDetector(
                    onTap: () => openGallery(
                      context,
                      access,
                      gallerySources,
                      galleryIndex,
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: ArticleBlockImage(
                        source: source,
                        access: access,
                      ),
                    ),
                  ),
                  if (block.caption.trim().isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 7),
                      child: Text(
                        block.caption.trim(),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.45,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
          break;
      }
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  static void openGallery(
    BuildContext context,
    PostMediaAccess access,
    List<ArticleImageSource> sources,
    int initialIndex,
  ) {
    final items = sources.map((source) {
      if (source.localPath != null && source.localPath!.isNotEmpty) {
        return ImageViewerItem(localPath: source.localPath);
      }
      return PostMediaView.viewerItemFor(source.postImage!);
    }).toList(growable: false);
    openImageViewer(
      context,
      ImageViewerScreen(
        items: items,
        initialIndex: initialIndex,
        httpHeaders: access.httpHeaders,
        cacheManager: access.isAuthorized
            ? GovernedPostImageCache.instance.manager
            : null,
        cacheKeyBuilder: access.isAuthorized ? access.cacheKeyFor : null,
      ),
    );
  }
}

class ArticleBlockImage extends StatelessWidget {
  const ArticleBlockImage({
    super.key,
    required this.source,
    required this.access,
  });

  final ArticleImageSource source;
  final PostMediaAccess access;

  @override
  Widget build(BuildContext context) {
    final path = source.localPath;
    if (path != null && path.isNotEmpty) {
      return _ArticlePhoto(
        provider: ResizeImage(FileImage(File(path)),
            width: 1440, height: 6000, policy: ResizeImagePolicy.fit),
      );
    }
    final img = source.postImage!;
    final url = ApiConstants.fullUrl(
      img.resolvedMediumUrl.isNotEmpty
          ? img.resolvedMediumUrl
          : img.resolvedOriginUrl,
    );
    final w = img.file?.width ?? 0;
    final h = img.file?.height ?? 0;
    return _ArticlePhoto(
      heightRatio: w > 0 && h > 0 ? h / w : null,
      provider: CachedNetworkImageProvider(
        url,
        cacheKey: access.isAuthorized ? access.cacheKeyFor(url) : null,
        headers: access.httpHeaders,
        cacheManager: access.isAuthorized
            ? GovernedPostImageCache.instance.manager
            : PostImageCache.manager,
      ),
    );
  }
}

class _ArticlePhoto extends StatefulWidget {
  _ArticlePhoto({required this.provider, this.heightRatio})
      : super(key: ValueKey(provider));

  final ImageProvider provider;
  final double? heightRatio;

  @override
  State<_ArticlePhoto> createState() => _ArticlePhotoState();
}

class _ArticlePhotoState extends State<_ArticlePhoto> {
  ImageStream? _stream;
  double? _decodedRatio;
  late final ImageStreamListener _listener =
      ImageStreamListener((info, synchronous) {
    final ratio = info.image.height / info.image.width;
    info.dispose();
    _stream!.removeListener(_listener);
    if (synchronous) {
      _decodedRatio = ratio;
    } else {
      setState(() => _decodedRatio = ratio);
    }
  }, onError: (_, __) => _stream!.removeListener(_listener));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 本机图和旧文章缺少尺寸，复用 Image 的首帧获取实际比例。
    if (widget.heightRatio != null || _stream != null) return;
    _stream = widget.provider.resolve(createLocalImageConfiguration(context));
    _stream!.addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final ratio = widget.heightRatio ?? _decodedRatio;
    final isLong = ratio != null && ratio > 2.4;
    final image = Image(
      image: widget.provider,
      width: double.infinity,
      fit: isLong ? BoxFit.cover : BoxFit.contain,
      alignment: Alignment.topCenter,
      frameBuilder: (_, child, frame, __) => frame == null
          ? Container(height: 200, color: tokens.background)
          : child,
      errorBuilder: (_, __, ___) => Container(
        height: 160,
        color: tokens.background,
        alignment: Alignment.center,
        child: Icon(AppIcons.imageOff, color: tokens.textSecondary),
      ),
    );
    if (ratio == null) return image;
    if (!isLong) return AspectRatio(aspectRatio: 1 / ratio, child: image);
    return AspectRatio(
      aspectRatio: 1 / 2.2,
      child: Stack(fit: StackFit.expand, children: [
        image,
        Positioned(
          right: 10,
          bottom: 10,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: .68),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Text('长图 · 点击查看完整',
                  style: TextStyle(fontSize: 12, color: Colors.white)),
            ),
          ),
        ),
      ]),
    );
  }
}
