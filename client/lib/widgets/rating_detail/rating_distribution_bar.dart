import 'package:flutter/material.dart';
import 'ranking_tokens.dart';

class RatingDistributionBar extends StatelessWidget {
  final int star;
  final double percentage;
  final Color? accentOverride;

  const RatingDistributionBar({
    super.key,
    required this.star,
    required this.percentage,
    this.accentOverride,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = accentOverride ?? RankingTokens.teacherAccent(isDark);

    final style =
        TextStyle(fontSize: 13, color: RankingTokens.subColor(isDark));
    return Row(
      children: [
        Text('$star 星', style: style),
        const SizedBox(width: 10),
        Expanded(
          child: LinearProgressIndicator(
            value: percentage,
            minHeight: 6,
            borderRadius: BorderRadius.circular(3),
            color: accent,
            backgroundColor:
                isDark ? const Color(0xFF2B2F36) : const Color(0xFFEDEDF1),
          ),
        ),
        const SizedBox(width: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 38),
          child: Text(
            '${(percentage * 100).round()}%',
            style: style,
            textAlign: TextAlign.end,
          ),
        ),
      ],
    );
  }
}
