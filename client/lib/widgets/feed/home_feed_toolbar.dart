import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_theme_style.dart';
import '../../theme/app_theme_tokens.dart';
import '../glass_capsule.dart';
import 'package:shenliyuan/theme/app_icons.dart';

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
    required this.visualIndex,
    required this.selectedMode,
    required this.onSelected,
    required this.onMenu,
    required this.onSearch,
    required this.onNotifications,
    this.menuDot = false,
    this.notificationDot = false,
  });

  final ValueListenable<double> visualIndex;
  final String selectedMode;
  final ValueChanged<String> onSelected;
  final VoidCallback onMenu;
  final VoidCallback onSearch;
  final VoidCallback onNotifications;
  final bool menuDot;
  final bool notificationDot;

  /// 蓝线标出选中的分类。
  Widget _buildFeedTabs(BuildContext context, double tabWidth) {
    final tokens = AppThemeTokens.of(context);
    const lineWidth = 20.0;

    return SizedBox(
      width: tabWidth * kFeedModes.length,
      height: HomeFeedToolbar.height,
      child: ValueListenableBuilder<double>(
        valueListenable: visualIndex,
        builder: (context, visualIndex, child) {
          return Stack(
            children: [
              Positioned(
                left: visualIndex * tabWidth + (tabWidth - lineWidth) / 2,
                bottom: 0,
                height: 3,
                width: lineWidth,
                child: DecoratedBox(
                  key: const ValueKey('home-feed-tab-indicator'),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary,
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
                      tokens.textSecondary,
                      tokens.textPrimary,
                      activeT,
                    )!;

                    return SizedBox(
                      width: tabWidth,
                      height: HomeFeedToolbar.height,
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
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 5),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  config.label,
                                  style: TextStyle(
                                    fontSize: 16,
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
  /// 菜单、信息流分类、搜索与通知。主题页头图只画在后面，不改变这里的排版。
  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final foreground = tokens.textPrimary;
    final style = AppThemeStyle.of(context);
    return Material(
      type: MaterialType.transparency,
      child: SizedBox(
        key: const ValueKey('home-feed-top-bar'),
        height: HomeFeedToolbar.height,
        child: Padding(
          // 图标自带 10 的点按留白，图标本身仍对齐 16 的页边距。
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: [
              GlassCapsuleButton(
                tooltip: '校园服务',
                onPressed: onMenu,
                dot: menuDot,
                icon: style.serviceIcon(context, 'menu', size: 24) ??
                    Icon(AppIcons.menu, size: 24, color: foreground),
              ),
              const SizedBox(width: 2),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) => Align(
                    alignment: Alignment.centerLeft,
                    child: _buildFeedTabs(
                      context,
                      ((constraints.maxWidth - 2) / kFeedModes.length)
                          .clamp(8.0, 58.0),
                    ),
                  ),
                ),
              ),
              GlassCapsuleButton(
                key: const ValueKey('home-feed-search'),
                tooltip: '搜索',
                width: 44,
                onPressed: onSearch,
                icon: style.serviceIcon(context, 'search', size: 22) ??
                    Icon(AppIcons.search, size: 24, color: foreground),
              ),
              GlassCapsuleButton(
                key: const ValueKey('home-feed-notifications'),
                tooltip: '通知',
                width: 44,
                onPressed: onNotifications,
                dot: notificationDot,
                icon: style.serviceIcon(context, 'messages', size: 24) ??
                    Icon(AppIcons.bell,
                        size: 24, color: foreground),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
