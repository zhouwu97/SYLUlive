import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_theme_style.dart';
import '../../theme/app_theme_tokens.dart';
import '../glass_capsule.dart';

// ---- Feed Mode 统一配置 ----

class FeedModeConfig {
  final String key;
  final String label;

  /// 远程排序参数。为 null 表示该模式不支持远程加载。
  final String? remoteSort;

  /// 是否支持远程加载帖子。
  final bool supportsRemoteLoading;

  const FeedModeConfig({
    required this.key,
    required this.label,
    required this.remoteSort,
    required this.supportsRemoteLoading,
  });
}

/// 标签显示顺序：最新、综合、精华、关注
/// 默认选中：综合 (index 1)
const List<FeedModeConfig> kFeedModes = [
  FeedModeConfig(
    key: 'new',
    label: '最新',
    remoteSort: 'time',
    supportsRemoteLoading: true,
  ),
  FeedModeConfig(
    key: 'all',
    label: '综合',
    remoteSort: 'all',
    supportsRemoteLoading: true,
  ),
  FeedModeConfig(
    key: 'featured',
    label: '精华',
    remoteSort: 'featured',
    supportsRemoteLoading: true,
  ),
  FeedModeConfig(
    key: 'following',
    label: '关注',
    remoteSort: 'following',
    supportsRemoteLoading: true,
  ),
];

const int kDefaultFeedModeIndex = 1; // 综合

/// 预览与正式首页共用几何和主题图标，数据和跳转由外部注入。
class HomeFeedToolbar extends StatelessWidget {
  static const height = 52.0;

  const HomeFeedToolbar({
    super.key,
    required this.overArt,
    required this.visualIndex,
    required this.selectedMode,
    required this.onSelected,
    required this.onMenu,
    required this.onSearch,
    required this.onNotifications,
    this.menuDot = false,
    this.notificationDot = false,
  });

  final bool overArt;
  final ValueListenable<double> visualIndex;
  final String selectedMode;
  final ValueChanged<String> onSelected;
  final VoidCallback onMenu;
  final VoidCallback onSearch;
  final VoidCallback onNotifications;
  final bool menuDot;
  final bool notificationDot;

  /// 平铺顶栏用蓝线标出选中的分类；压在主题大图上时用底色胶囊。
  Widget _buildFeedTabs(BuildContext context, double tabWidth,
      {required bool overArt}) {
    final tokens = AppThemeTokens.of(context);
    const height = 44.0;
    const indicatorInsetX = 3.0;
    const indicatorInsetY = 4.0;
    const lineWidth = 20.0;
    final barHeight = overArt ? height : HomeFeedToolbar.height;

    return SizedBox(
      width: tabWidth * kFeedModes.length,
      height: barHeight,
      child: ValueListenableBuilder<double>(
        valueListenable: visualIndex,
        builder: (context, visualIndex, child) {
          return Stack(
            children: [
              Positioned(
                left: visualIndex * tabWidth +
                    (overArt ? indicatorInsetX : (tabWidth - lineWidth) / 2),
                top: overArt ? indicatorInsetY : null,
                bottom: overArt ? indicatorInsetY : 0,
                height: overArt ? null : 3,
                width: overArt ? tabWidth - 2 * indicatorInsetX : lineWidth,
                child: DecoratedBox(
                  key: const ValueKey('home-feed-tab-indicator'),
                  decoration: BoxDecoration(
                    color: overArt
                        ? tokens.primaryContainer
                        : Theme.of(context).colorScheme.primary,
                    borderRadius: BorderRadius.circular(
                      AppShape.of(context).pill,
                    ),
                  ),
                ),
              ),
              // 让墨水反馈绘制在选中底色之上。
              Material(
                type: MaterialType.transparency,
                child: Row(
                  children: List.generate(kFeedModes.length, (index) {
                    final config = kFeedModes[index];
                    final activeT = (1 - (visualIndex - index).abs()).clamp(
                      0.0,
                      1.0,
                    );
                    final color = Color.lerp(
                      overArt ? tokens.appBarForeground : tokens.textSecondary,
                      overArt ? tokens.onPrimaryContainer : tokens.textPrimary,
                      activeT,
                    )!;

                    return SizedBox(
                      width: tabWidth,
                      height: barHeight,
                      child: Semantics(
                        selected: selectedMode == config.key,
                        button: true,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(
                            AppShape.of(context).pill,
                          ),
                          onTap: () {
                            onSelected(config.key);
                          },
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: indicatorInsetX + 2,
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  config.label,
                                  style: TextStyle(
                                    fontSize: overArt ? 15 : 16,
                                    fontWeight: activeT > 0.5
                                        ? FontWeight.w700
                                        : FontWeight.w400,
                                    color: color,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // ---- 顶部导航栏 ----
  /// 菜单、信息流分类、搜索与通知。默认平铺在页面底色上；
  /// [overArt] 压在主题页头的大图上，用三颗玻璃胶囊托住文字。
  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final foreground = overArt ? tokens.appBarForeground : tokens.textPrimary;
    final style = AppThemeStyle.of(context);
    Widget group(Widget child) => overArt ? GlassCapsule(child: child) : child;
    final bar = SizedBox(
      key: const ValueKey('home-feed-top-bar'),
      height: HomeFeedToolbar.height,
      child: Padding(
        // 平铺时图标自带 10 的点按留白，图标本身仍对齐 16 的页边距。
        padding: EdgeInsets.symmetric(horizontal: overArt ? 16 : 6),
        child: Row(
          children: [
            group(GlassCapsuleButton(
              tooltip: '校园服务',
              onPressed: onMenu,
              dot: menuDot,
              icon: style.serviceIcon(context, 'menu', size: 24) ??
                  Icon(Icons.menu_rounded, size: 24, color: foreground),
            )),
            SizedBox(width: overArt ? 8 : 2),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) => Align(
                  alignment: Alignment.centerLeft,
                  child: group(_buildFeedTabs(
                    context,
                    ((constraints.maxWidth - 2) / kFeedModes.length)
                        .clamp(8.0, overArt ? 64.0 : 58.0),
                    overArt: overArt,
                  )),
                ),
              ),
            ),
            if (overArt) const SizedBox(width: 8),
            group(Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                GlassCapsuleButton(
                  key: const ValueKey('home-feed-search'),
                  tooltip: '搜索',
                  width: overArt ? 40 : 44,
                  onPressed: onSearch,
                  icon: style.serviceIcon(context, 'search', size: 22) ??
                      Icon(Icons.search_rounded, size: 24, color: foreground),
                ),
                GlassCapsuleButton(
                  key: const ValueKey('home-feed-notifications'),
                  tooltip: '通知',
                  width: overArt ? 40 : 44,
                  onPressed: onNotifications,
                  dot: notificationDot,
                  icon: style.serviceIcon(context, 'messages', size: 22) ??
                      Icon(Icons.notifications_none_rounded,
                          size: 24, color: foreground),
                ),
              ],
            )),
          ],
        ),
      ),
    );
    if (overArt) return bar;
    return Material(type: MaterialType.transparency, child: bar);
  }
}
