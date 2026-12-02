import 'package:shenliyuan/widgets/app_card.dart';
import 'package:flutter/material.dart';
import 'ranking_tokens.dart';

class RatingBottomInputBar extends StatelessWidget {
  final String hintText;
  final VoidCallback onTap;
  final Color? accentOverride;

  const RatingBottomInputBar({
    super.key,
    required this.hintText,
    required this.onTap,
    this.accentOverride,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = accentOverride ??
        (isDark ? const Color(0xFF80C4FC) : const Color(0xFF76C4FF));
    final actionForeground =
        accent.computeLuminance() > .179 ? Colors.black : Colors.white;

    return AppCardSurface(
      followCardOpacity: false,
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 10,
        bottom: 10 + MediaQuery.of(context).padding.bottom,
      ),
      decoration: BoxDecoration(
        color: RankingTokens.cardBg(isDark),
        border: Border(
          top: BorderSide(
            color: RankingTokens.borderColor(isDark),
            width: 0.5,
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: onTap,
              behavior: HitTestBehavior.opaque,
              child: Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : RankingTokens.pageBg(isDark),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  children: [
                    Expanded(
                        child: Text(
                      '✎ $hintText',
                      style: TextStyle(
                        fontSize: 13,
                        color: appContentSecondaryColor(
                            context, RankingTokens.subColor(isDark)),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    )),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          GestureDetector(
            onTap: onTap,
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                '写评价',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: actionForeground,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
