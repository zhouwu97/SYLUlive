import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../theme/app_theme_tokens.dart';
import 'app_card.dart';

/// 长列表里的一行：首尾两行带圆角，各行连起来是一张分组卡。
/// 行数不多、可以一次建完时用 SettingsSection。
class GroupedListRow extends StatelessWidget {
  const GroupedListRow({
    super.key,
    required this.first,
    required this.last,
    required this.child,
    this.indent = 16,
  });

  final bool first;
  final bool last;
  final Widget child;

  /// 分隔线左侧缩进，和正文左缘对齐。
  final double indent;

  @override
  Widget build(BuildContext context) {
    final radius = Radius.circular(AppShape.of(context).lg);
    return AppCardSurface(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppThemeTokens.of(context).card,
        borderRadius: BorderRadius.vertical(
          top: first ? radius : Radius.zero,
          bottom: last ? radius : Radius.zero,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            if (!first)
              AppCardDivider(height: 1, thickness: .5, indent: indent),
            child,
          ],
        ),
      ),
    );
  }
}
