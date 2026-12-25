import 'package:flutter/material.dart';
import 'ranking_tokens.dart';
import 'rating_distribution_bar.dart';
import 'rating_star_row.dart';
import '../app_card.dart';

class RatingScorePanel extends StatelessWidget {
  final double averageStar;
  final int ratingCount;
  final List<int> starCounts;
  final Color? accentOverride;

  const RatingScorePanel({
    super.key,
    required this.averageStar,
    required this.ratingCount,
    required this.starCounts,
    this.accentOverride,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = accentOverride ?? RankingTokens.teacherAccent(isDark);

    final counts = starCounts.length == 5 ? starCounts : [0, 0, 0, 0, 0];
    final total = counts.fold<int>(0, (prev, element) => prev + element);
    final reversedCounts = counts.reversed.toList();

    return AppCardSurface(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: RankingTokens.cardDecoration(isDark),
      child: Row(
        children: [
          Column(
            children: [
              Text(
                ratingCount > 0 ? averageStar.toStringAsFixed(1) : '—',
                style: TextStyle(
                  fontSize: 44,
                  fontWeight: FontWeight.w700,
                  height: 1.1,
                  color: RankingTokens.titleColor(isDark),
                ),
              ),
              Text(
                '$ratingCount 条评价',
                style: TextStyle(
                  fontSize: 13,
                  color: RankingTokens.subColor(isDark),
                ),
              ),
              const SizedBox(height: 6),
              RatingStarRow(value: averageStar),
            ],
          ),
          const SizedBox(width: 22),
          Expanded(
            child: Column(
              children: [
                for (final (index, count) in reversedCounts.indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: RatingDistributionBar(
                      star: 5 - index,
                      percentage: total == 0 ? 0 : count / total,
                      accentOverride: accent,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
