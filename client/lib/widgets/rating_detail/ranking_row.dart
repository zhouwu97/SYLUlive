import 'package:flutter/material.dart';

import '../../theme/app_theme_tokens.dart';
import '../grouped_list_row.dart';
import 'ranking_tokens.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 榜单的一行：名次、名称、说明和平均分。同一榜的各行连成一张卡。
class RankingRow extends StatelessWidget {
  const RankingRow({
    super.key,
    required this.first,
    required this.last,
    required this.rank,
    required this.title,
    required this.subtitle,
    required this.average,
    required this.onTap,
  });

  final bool first;
  final bool last;
  final int rank;
  final String title;
  final String subtitle;
  final double average;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return GroupedListRow(
      first: first,
      last: last,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 11, 12, 11),
          child: Row(
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 32),
                child: Text(
                  '$rank ',
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                    color: rank <= 3 ? tokens.primary : tokens.textTertiary,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: RankingTokens.titleColor(tokens.isDark),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: RankingTokens.subColor(tokens.isDark),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (average > 0) ...[
                const Icon(AppIcons.starFill,
                    size: 18, color: RankingTokens.star),
                const SizedBox(width: 3),
                Text(
                  average.toStringAsFixed(1),
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: RankingTokens.titleColor(tokens.isDark),
                  ),
                ),
              ] else
                Text(
                  '暂无评分',
                  style: TextStyle(
                    fontSize: 13,
                    color: RankingTokens.mutedColor(tokens.isDark),
                  ),
                ),
              const SizedBox(width: 2),
              Icon(AppIcons.right,
                    size: 20,
                    color: AppThemeTokens.of(context).chevron),
            ],
          ),
        ),
      ),
    );
  }
}
