import 'package:flutter/material.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme_tokens.dart';
import '../app_card.dart';
import '../liquid_glass/liquid_glass_scene.dart';
import 'settings_page_scaffold.dart';
import 'settings_tile.dart';

/// 设置页分组卡片组件
class SettingsSection extends StatelessWidget {
  final String? title;
  final List<Widget> children;
  final bool showCard;

  /// 分组下方的一句说明，整组共用，不必每行都解释。
  final String? footer;

  const SettingsSection({
    super.key,
    this.title,
    required this.children,
    this.showCard = true,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();

    final radius = BorderRadius.circular(AppShape.of(context).lg);

    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null && title!.trim().isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(left: 16, top: 4, bottom: 7),
              child: Text(
                title!,
                style: TextStyle(
                  fontSize: 13,
                  color: appContentSecondaryColor(
                      context, AppThemeTokens.of(context).textSecondary),
                ),
              ),
            ),
          ],
          if (!showCard)
            Column(children: children)
          else
            LiquidGlassScope(
              composeWithParent: context
                      .findAncestorWidgetOfExactType<SettingsPageScaffold>() !=
                  null,
              child: Builder(
                  builder: (context) => AppCardSurface(
                        glassSource: LiquidGlassScene.maybeOf(context),
                        decoration: BoxDecoration(
                          color: AppThemeTokens.of(context).card,
                          borderRadius: radius,
                        ),
                        child: ClipRRect(
                          borderRadius: radius,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: SettingsTile.divided(children),
                          ),
                        ),
                      )),
            ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                footer!,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.45,
                  color: appContentSecondaryColor(
                      context, AppThemeTokens.of(context).textSecondary),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
