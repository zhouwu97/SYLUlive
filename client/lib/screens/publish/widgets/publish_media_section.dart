import 'package:flutter/material.dart';

import '../../../models/publish_image_item.dart';
import '../../../theme/app_theme_tokens.dart';
import 'publish_image_grid.dart';

/// 正文下方的图片：没图时只留一个添加方块，有图后复用网格与上传状态机。
class PublishMediaSection extends StatelessWidget {
  final List<PublishImageItem> images;
  final bool canAddMore;
  final bool canRemove;
  final VoidCallback onAdd;
  final ValueChanged<String> onRemove;
  final void Function(String draggedId, String targetId) onReorder;
  final ValueChanged<String>? onRetry;

  const PublishMediaSection({
    super.key,
    required this.images,
    required this.canAddMore,
    this.canRemove = true,
    required this.onAdd,
    required this.onRemove,
    required this.onReorder,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    if (images.isNotEmpty) {
      return PublishImageGrid(
        images: images,
        canAddMore: canAddMore,
        canRemove: canRemove,
        onAdd: onAdd,
        onRemove: onRemove,
        onReorder: onReorder,
        onRetry: onRetry,
        compact: true,
      );
    }
    final tokens = AppThemeTokens.of(context);
    return Semantics(
      button: true,
      label: '添加图片',
      child: Material(
        color: tokens.surfaceMuted,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          key: const ValueKey('water-image-add-surface'),
          onTap: canAddMore ? onAdd : null,
          borderRadius: BorderRadius.circular(16),
          child: SizedBox.square(
            dimension: 92,
            child: Icon(Icons.add_photo_alternate_outlined,
                size: 26, color: tokens.textSecondary),
          ),
        ),
      ),
    );
  }
}
