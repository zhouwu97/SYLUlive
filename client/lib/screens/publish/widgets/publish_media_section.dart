import 'package:flutter/material.dart';

import '../../../models/publish_image_item.dart';
import '../../../theme/app_theme_tokens.dart';
import 'publish_image_grid.dart';
import 'package:shenliyuan/theme/app_icons.dart';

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
        color: tokens.surfaceMuted.withValues(alpha: .65),
        shape: RoundedRectangleBorder(
          side: BorderSide(color: tokens.outline.withValues(alpha: .65)),
          borderRadius: BorderRadius.circular(16),
        ),
        child: InkWell(
          key: const ValueKey('water-image-add-surface'),
          onTap: canAddMore ? onAdd : null,
          borderRadius: BorderRadius.circular(16),
          child: SizedBox.square(
            dimension: 106,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(AppIcons.plus, size: 30, color: tokens.textSecondary),
                const SizedBox(height: 5),
                Text('0/9',
                    style:
                        TextStyle(fontSize: 12, color: tokens.textSecondary)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
