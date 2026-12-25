import 'package:flutter/material.dart';

import '../app_card.dart';
import 'ranking_tokens.dart';

/// 评价列表上方的一句说明。
class RatingPolicyTip extends StatelessWidget {
  final String text;

  const RatingPolicyTip({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
      child: AppContentSurface.reading(
        child: Text(
          text,
          style: TextStyle(
            fontSize: 13,
            height: 1.45,
            color: appContentSecondaryColor(
                context, RankingTokens.subColor(isDark)),
          ),
        ),
      ),
    );
  }
}
