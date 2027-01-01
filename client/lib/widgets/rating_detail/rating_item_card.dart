import 'package:flutter/material.dart';
import '../../config/api_constants.dart';
import '../cached_avatar.dart';
import 'ranking_tokens.dart';
import '../../utils/rating_time_formatter.dart';
import 'rating_action_row.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 教师、专业评价列表里的一条评价，外层分组卡由列表决定。
class RatingItemCard extends StatelessWidget {
  final String userName;
  final String comment;
  final int star;
  final String? userAvatar;
  final bool isOwn;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final int helpfulCount;
  final int unhelpfulCount;
  final String? myVote;
  final VoidCallback? onHelpful;
  final VoidCallback? onUnhelpful;
  final VoidCallback? onReport;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  const RatingItemCard({
    super.key,
    required this.userName,
    required this.comment,
    required this.star,
    this.userAvatar,
    this.isOwn = false,
    this.createdAt,
    this.updatedAt,
    this.helpfulCount = 0,
    this.unhelpfulCount = 0,
    this.myVote,
    this.onHelpful,
    this.onUnhelpful,
    this.onReport,
    this.onEdit,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final text = comment.trim();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CachedAvatar(
                radius: 19,
                imageUrl: userAvatar?.trim().isNotEmpty == true
                    ? ApiConstants.fullUrl(userAvatar!.trim())
                    : null,
                fallbackIcon: AppIcons.meFill,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      userName.isEmpty ? '匿名同学' : userName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: RankingTokens.titleColor(isDark),
                      ),
                    ),
                    if (createdAt != null)
                      Text(
                        formatRatingTime(createdAt, updatedAt),
                        style: TextStyle(
                          fontSize: 13,
                          color: RankingTokens.subColor(isDark),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(AppIcons.starFill,
                  size: 17, color: RankingTokens.star),
              const SizedBox(width: 3),
              Text(
                '$star.0',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: RankingTokens.titleColor(isDark),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            text.isEmpty ? '仅评分，未填写文字评价' : text,
            style: TextStyle(
              fontSize: 15,
              height: 1.55,
              color: text.isEmpty
                  ? RankingTokens.subColor(isDark)
                  : RankingTokens.titleColor(isDark),
            ),
          ),
          const SizedBox(height: 4),
          RatingActionRow(
            isOwn: isOwn,
            helpfulCount: helpfulCount,
            unhelpfulCount: unhelpfulCount,
            myVote: myVote,
            onHelpful: onHelpful,
            onUnhelpful: onUnhelpful,
            onReport: onReport,
            onEdit: onEdit,
            onDelete: onDelete,
          ),
        ],
      ),
    );
  }
}
