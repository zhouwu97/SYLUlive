import 'package:flutter/material.dart';

import 'app_theme_tokens.dart';

/// 底部弹层顶端的拖动条，全 App 同一尺寸和颜色。
class AppSheetHandle extends StatelessWidget {
  const AppSheetHandle({super.key, this.margin = EdgeInsets.zero});

  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) => Padding(
        padding: margin,
        child: SizedBox(
          width: 36,
          height: 5,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: AppThemeTokens.of(context)
                  .textTertiary
                  .withValues(alpha: .3),
              borderRadius: BorderRadius.circular(2.5),
            ),
          ),
        ),
      );
}
