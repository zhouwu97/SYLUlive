import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../config/api_constants.dart';
import '../../utils/canteen_review_date.dart';
import '../app_popup_menu.dart';
import 'canteen_theme.dart';
import 'dish_review_report.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 菜品页的一条同学评价：头像、昵称与时间、评价正文、菜品三维分。
///
/// 菜品详情的预览和“全部评价”页共用，保证两处样式一致；外层卡片由调用方决定。
class DishReviewTile extends StatelessWidget {
  final Map<String, dynamic> review;

  /// 非本人评价才显示举报入口。
  final bool canReport;

  /// 预览里正文最多两行；全部评价页完整展示。
  final int? maxCommentLines;

  const DishReviewTile({
    super.key,
    required this.review,
    required this.canReport,
    this.maxCommentLines,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final name = review['user_name']?.toString().trim() ?? '';
    final comment = review['comment']?.toString().trim() ?? '';
    final createdAt = DateTime.tryParse(review['created_at']?.toString() ?? '');
    final updatedAt = DateTime.tryParse(review['updated_at']?.toString() ?? '');
    final dateText = formatCanteenReviewDate(createdAt, updatedAt);
    final scores = dishReviewScores(review);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _Avatar(
              name: name,
              avatar: review['user_avatar']?.toString().trim() ?? '',
              isDark: isDark,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name.isEmpty ? '匿名同学' : name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: CanteenTheme.textPrimaryColor(isDark),
                    ),
                  ),
                  if (dateText.isNotEmpty)
                    Text(
                      dateText,
                      style: TextStyle(
                        fontSize: 13,
                        color: CanteenTheme.textSecondaryColor(isDark),
                      ),
                    ),
                ],
              ),
            ),
            if (canReport)
              SizedBox.square(
                dimension: 32,
                child: AppPopupMenuButton<String>(
                  tooltip: '举报评价',
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    AppIcons.more,
                    size: 20,
                    color: CanteenTheme.textSecondaryColor(isDark),
                  ),
                  onSelected: (_) => reportDishReview(context, review),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'report', child: Text('举报该评价')),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          comment.isEmpty ? '这位同学没有留下文字评价' : comment,
          maxLines: maxCommentLines,
          overflow: maxCommentLines == null
              ? TextOverflow.visible
              : TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 15,
            height: 1.55,
            color: comment.isEmpty
                ? CanteenTheme.textSecondaryColor(isDark)
                : CanteenTheme.textPrimaryColor(isDark),
          ),
        ),
        if (scores != null) ...[
          const SizedBox(height: 8),
          Semantics(
            label: dishReviewScoreLine(review),
            excludeSemantics: true,
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                for (final (label, score) in [
                  ('味道', scores.taste),
                  ('性价比', scores.value),
                  ('分量', scores.portion),
                ])
                  Text.rich(
                    TextSpan(
                      text: '$label ',
                      children: [
                        TextSpan(
                          text: '$score',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: CanteenTheme.textPrimaryColor(isDark),
                          ),
                        ),
                      ],
                    ),
                    style: TextStyle(
                      fontSize: 13,
                      color: CanteenTheme.textSecondaryColor(isDark),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _Avatar extends StatelessWidget {
  final String name;
  final String avatar;
  final bool isDark;

  const _Avatar(
      {required this.name, required this.avatar, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final initial = Text(
      name.isEmpty ? '同' : String.fromCharCode(name.runes.first),
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: CanteenTheme.accentStrongColor(isDark),
      ),
    );
    return ExcludeSemantics(
      child: Container(
        width: 38,
        height: 38,
        clipBehavior: Clip.antiAlias,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: CanteenTheme.accentSoftColor(isDark),
        ),
        child: avatar.isEmpty
            ? initial
            : CachedNetworkImage(
                imageUrl: ApiConstants.fullUrl(avatar),
                width: 38,
                height: 38,
                fit: BoxFit.cover,
                errorWidget: (_, __, ___) => Center(child: initial),
              ),
      ),
    );
  }
}
