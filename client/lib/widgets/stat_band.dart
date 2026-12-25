import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../theme/app_theme_tokens.dart';
import 'app_card.dart';

/// 一张卡里并排的几个数字，页面顶部的概览用。
class StatBand extends StatelessWidget {
  const StatBand({super.key, required this.items});

  /// 名称、数值、点按（没有可点的内容时为空）。
  final List<(String, String, VoidCallback?)> items;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return AppCardSurface(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: BorderRadius.circular(AppShape.of(context).lg),
      ),
      child: Row(
        children: [
          for (final (index, (label, value, onTap)) in items.indexed) ...[
            if (index > 0)
              Container(width: 1, height: 30, color: tokens.divider),
            Expanded(
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(8),
                child: Column(
                  children: [
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: value.length > 4 ? 14 : 21,
                        height: 1.2,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
