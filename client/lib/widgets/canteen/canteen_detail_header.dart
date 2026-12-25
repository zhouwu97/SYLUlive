import 'package:flutter/material.dart';

import 'canteen_theme.dart';
import '../app_card.dart';

/// 商家名、位置和下架状态，直接铺在页面上。
class CanteenDetailHeader extends StatelessWidget {
  final String name;
  final String locationLabel;
  final bool offline;

  const CanteenDetailHeader({
    super.key,
    required this.name,
    this.locationLabel = '',
    this.offline = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AppContentSurface.card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              name,
              style: TextStyle(
                fontSize: 24,
                height: 1.3,
                fontWeight: FontWeight.w700,
                color: CanteenTheme.textPrimaryColor(isDark),
              ),
            ),
            if (locationLabel.isNotEmpty || offline) ...[
              const SizedBox(height: 7),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (locationLabel.isNotEmpty) _tag(isDark, locationLabel),
                  if (offline) _tag(isDark, '已下架'),
                ],
              ),
            ],
            if (offline) ...[
              const SizedBox(height: 6),
              Text(
                '该店当前已下架，历史评价仅供参考',
                style: TextStyle(
                  fontSize: 13,
                  color: appContentSecondaryColor(
                      context, CanteenTheme.textSecondaryColor(isDark)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _tag(bool isDark, String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(
          color: isDark
              ? CanteenTheme.surfaceMutedBg(isDark)
              : CanteenTheme.surfaceBg(isDark),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: CanteenTheme.textSecondaryColor(isDark),
          ),
        ),
      );
}
