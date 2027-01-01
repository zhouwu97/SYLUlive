import 'package:flutter/material.dart';

import 'ranking_tokens.dart';
import 'package:shenliyuan/theme/app_icons.dart';

class RatingStarRow extends StatelessWidget {
  final double value;
  final double size;

  const RatingStarRow({
    super.key,
    required this.value,
    this.size = 14,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(
        5,
        (i) => Icon(
          i < value.round() ? AppIcons.starFill : AppIcons.star,
          size: size,
          color: RankingTokens.star,
        ),
      ),
    );
  }
}
