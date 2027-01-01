import 'package:shenliyuan/widgets/app_popup_menu.dart';
import 'package:flutter/material.dart';
import 'ranking_tokens.dart';
import 'rating_star_row.dart';
import '../app_card.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class MyRatingCard extends StatelessWidget {
  final int currentStar;
  final String? currentComment;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final bool isDeleting;
  final Color? accentOverride;

  const MyRatingCard({
    super.key,
    required this.currentStar,
    required this.currentComment,
    required this.onEdit,
    required this.onDelete,
    this.isDeleting = false,
    this.accentOverride,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = accentOverride ?? RankingTokens.teacherAccent(isDark);

    return AppCardSurface(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: RankingTokens.cardDecoration(isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '我的评价',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: RankingTokens.titleColor(isDark),
                ),
              ),
              const SizedBox(width: 8),
              RatingStarRow(value: currentStar.toDouble(), size: 16),
              const Spacer(),
              if (isDeleting)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                AppPopupMenuButton<String>(
                  padding: EdgeInsets.zero,
                  onSelected: (value) {
                    if (value == 'edit') onEdit();
                    if (value == 'delete') onDelete();
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('修改评价')),
                    PopupMenuItem(value: 'delete', child: Text('删除评价')),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.only(
                        left: 8, right: 0, top: 4, bottom: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '编辑',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: accent,
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          AppIcons.down,
                          size: 14,
                          color: accent,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          if (currentComment != null && currentComment!.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              currentComment!.trim(),
              style: TextStyle(
                fontSize: 15,
                height: 1.55,
                color: RankingTokens.titleColor(isDark),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
