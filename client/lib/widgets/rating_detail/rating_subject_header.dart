import 'package:flutter/material.dart';

import 'ranking_tokens.dart';

/// 教师、专业评价页顶部的名称和说明。
class RatingSubjectHeader extends StatelessWidget {
  final String title;
  final String subtitle;

  const RatingSubjectHeader({
    super.key,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 26,
              height: 1.3,
              fontWeight: FontWeight.w700,
              color: RankingTokens.titleColor(isDark),
            ),
          ),
          if (subtitle.trim().isNotEmpty)
            Text(
              subtitle,
              style: TextStyle(
                fontSize: 14,
                color: RankingTokens.subColor(isDark),
              ),
            ),
        ],
      ),
    );
  }
}
