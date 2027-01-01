import 'package:flutter/material.dart';

import '../../../theme/app_theme_tokens.dart';
import '../../../widgets/app_bottom_sheet.dart';
import '../../../widgets/emoji/emoji_catalog.dart';
import 'package:shenliyuan/theme/app_icons.dart';

Color publishEditorSurface(AppThemeTokens tokens) =>
    tokens.isDark ? tokens.card.withAlpha(255) : Colors.white;

class PublishModeTitle extends StatelessWidget {
  const PublishModeTitle({
    super.key,
    required this.article,
    required this.editing,
    required this.onSwitch,
  });

  final bool article;
  final bool editing;
  final VoidCallback? onSwitch;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final title = Text(
      editing ? (article ? '编辑文章' : '编辑帖子') : (article ? '文章' : '内容'),
      style: TextStyle(
        color: tokens.textPrimary,
        fontSize: 18,
        fontWeight: FontWeight.w700,
      ),
    );
    if (onSwitch == null) return title;
    return PopupMenuButton<bool>(
      key: ValueKey(
          article ? 'article-mode-switch' : 'water-composer-mode-switch'),
      tooltip: '切换发帖模式',
      position: PopupMenuPosition.under,
      offset: const Offset(-76, 4),
      elevation: 4,
      color: tokens.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      onSelected: (next) {
        if (next != article) onSwitch?.call();
      },
      itemBuilder: (context) => [
        for (final mode in [false, true])
          PopupMenuItem(
            value: mode,
            height: 68,
            child: Row(
              children: [
                Icon(
                    mode
                        ? AppIcons.file
                        : AppIcons.comment,
                    size: 21,
                    color: mode == article
                        ? tokens.primary
                        : tokens.textSecondary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(mode ? '文章' : '内容',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w600)),
                      Text(mode ? '图文混排，最多 20 张图' : '普通动态，最多 9 张图',
                          style: TextStyle(
                              fontSize: 12, color: tokens.textSecondary)),
                    ],
                  ),
                ),
                if (mode == article)
                  Icon(AppIcons.check, size: 18, color: tokens.primary),
              ],
            ),
          ),
      ],
      child: SizedBox(
        height: 48,
        child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(width: 12),
                title,
                Icon(AppIcons.down, color: tokens.textPrimary),
              ],
            )),
      ),
    );
  }
}

class PublishDraftButton extends StatelessWidget {
  const PublishDraftButton({super.key, required this.onPressed, this.count});
  final VoidCallback? onPressed;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 32),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        backgroundColor: tokens.surfaceMuted,
        foregroundColor: tokens.textSecondary,
        textStyle: Theme.of(context)
            .textTheme
            .labelMedium
            ?.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      child: Text((count ?? 0) == 0 ? '草稿' : '草稿 $count'),
    );
  }
}

Future<TextEditingValue?> pickPublishEmoji(
    BuildContext context, TextEditingValue value) async {
  final emojis = appEmojiCatalog['表情']!;
  final emoji = await showAppModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: GridView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 56),
        itemCount: emojis.length,
        itemBuilder: (_, index) => InkWell(
          onTap: () => Navigator.pop(ctx, emojis[index]),
          child: Center(
              child: Text(emojis[index], style: const TextStyle(fontSize: 26))),
        ),
      ),
    ),
  );
  if (emoji == null) return null;
  final range = value.selection.isValid
      ? value.selection
      : TextSelection.collapsed(offset: value.text.length);
  return value.replaced(range, emoji).copyWith(
        selection: TextSelection.collapsed(offset: range.start + emoji.length),
        composing: TextRange.empty,
      );
}
