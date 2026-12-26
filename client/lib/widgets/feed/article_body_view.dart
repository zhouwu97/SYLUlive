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
                    onTap: () => _openGallery(
                      context,
                      gallerySources,
                      galleryIndex,
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: _ArticleBlockImage(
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

  void _openGallery(
    BuildContext context,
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

class _ArticleBlockImage extends StatelessWidget {
  const _ArticleBlockImage({
    required this.source,
    required this.access,
  });

  final ArticleImageSource source;
  final PostMediaAccess access;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    if (source.localPath != null && source.localPath!.isNotEmpty) {
      return Image.file(
        File(source.localPath!),
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _errorBox(tokens),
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
    final aspect = (w > 0 && h > 0) ? (w / h).clamp(0.55, 2.2) : null;
    final widget = CachedNetworkImage(
      imageUrl: url,
      cacheKey: access.isAuthorized ? access.cacheKeyFor(url) : null,
      httpHeaders: access.httpHeaders,
      cacheManager: access.isAuthorized
          ? GovernedPostImageCache.instance.manager
          : PostImageCache.manager,
      fit: BoxFit.cover,
      placeholder: (_, __) => Container(
        height: 200,
        color: tokens.background,
      ),
      errorWidget: (_, __, ___) => _errorBox(tokens),
    );
    if (aspect != null) {
      return AspectRatio(aspectRatio: aspect, child: widget);
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 460),
      child: widget,
    );
  }

  Widget _errorBox(AppThemeTokens tokens) => Container(
        height: 160,
        color: tokens.background,
        alignment: Alignment.center,
        child: Icon(Icons.broken_image_outlined, color: tokens.textSecondary),
      );
}
