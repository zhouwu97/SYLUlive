import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../theme/app_theme_tokens.dart';
import '../config/water_post_taxonomy.dart';
import '../models/announcement.dart' as model;
import '../models/water_section.dart';
import '../providers/theme_provider.dart';
import '../theme/app_palette.dart';
import 'group_chat_dialog.dart';
import 'app_card.dart';
import 'global_background_wrapper.dart';
import 'settings/settings_section.dart';
import 'settings/settings_tile.dart';
import '../widgets/app_art_icon.dart';

/// 校园服务抽屉 —— 纯展示组件，所有数据和回调由外部提供。
class HomeServiceDrawer extends StatelessWidget {
  final bool checkedIn;
  final int streakDays;
  final bool checkInLoading;
  final bool checkInError;
  final List<model.Announcement> announcements;
  final List<model.Announcement> unreadAnnouncements;
  final VoidCallback onCheckIn;
  final VoidCallback? onRetryCheckIn;
  final VoidCallback onOpenToolbox;
  final VoidCallback onOpenAnnouncements;
  final VoidCallback onOpenCompetitions;
  final VoidCallback onOpenGrades;
  final VoidCallback onOpenExamSchedule;
  final VoidCallback onOpenFeedback;
  final VoidCallback onOpenWaterSectionDirectory;
  final VoidCallback onOpenPolls;
  final List<WaterSection> waterSections;

  const HomeServiceDrawer({
    super.key,
    required this.checkedIn,
    required this.streakDays,
    required this.checkInLoading,
    this.checkInError = false,
    required this.announcements,
    required this.unreadAnnouncements,
    required this.onCheckIn,
    this.onRetryCheckIn,
    required this.onOpenToolbox,
    required this.onOpenAnnouncements,
    required this.onOpenCompetitions,
    required this.onOpenGrades,
    required this.onOpenExamSchedule,
    required this.onOpenFeedback,
    required this.onOpenWaterSectionDirectory,
    required this.onOpenPolls,
    this.waterSections = const [],
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final drawerWidth = (screenWidth * 0.8).clamp(0.0, 360.0);

    final themeProvider = context.watch<ThemeProvider>();
    final isCustomMode = !themeProvider.isCleanBackgroundMode;

    final drawerBg = themeProvider.shouldShowCustomBackground
        ? Colors.transparent
        : isDark
            ? AppThemeTokens.of(context).background
            : isCustomMode
                ? AppThemeTokens.of(context).background.withValues(alpha: 0.96)
                : AppThemeTokens.of(context).background;

    final drawer = AppSolidSurfaceScope(
      child: Container(
        width: drawerWidth,
        decoration: BoxDecoration(
          color: drawerBg,
          borderRadius: const BorderRadius.only(
            topRight: Radius.circular(28),
            bottomRight: Radius.circular(28),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.08),
              blurRadius: 24,
              offset: const Offset(8, 0),
            ),
          ],
        ),
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
                child: Text(
                  '校园服务',
                  style: TextStyle(
                    fontSize: 27,
                    fontWeight: FontWeight.w700,
                    color: AppThemeTokens.of(context).textPrimary,
                  ),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                  child: Column(children: _buildSections(context)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    // 壁纸由背景模式控制；关闭卡片毛玻璃时仍需绘制侧栏自己的背景。
    if (!themeProvider.shouldShowCustomBackground) {
      return drawer;
    }
    return SizedBox(
      width: drawerWidth,
      child: ClipRRect(
        borderRadius: const BorderRadius.only(
            topRight: Radius.circular(28), bottomRight: Radius.circular(28)),
        child: Stack(fit: StackFit.expand, children: [
          // 使用整屏画布再裁切侧栏，避免按侧栏宽度重缩壁纸造成构图断层。
          OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: screenWidth,
            maxWidth: screenWidth,
            child: const CustomBackgroundLayer(),
          ),
          drawer,
        ]),
      ),
    );
  }

  List<Widget> _buildSections(BuildContext context) {
    final latest = unreadAnnouncements.isNotEmpty
        ? unreadAnnouncements.first
        : announcements.firstOrNull;
    // 版块接口没返回时，目录页用的是本地默认版块，数量跟着它走。
    final sectionCount = waterSections.isEmpty
        ? kWaterPostCategories.length
        : waterSections.length;
    return [
      _buildCheckInCard(context),
      const SizedBox(height: 14),
      SettingsSection(children: [
        SettingsTile(
          art: AppArt.contest,
          title: '竞赛中心',
          onTap: onOpenCompetitions,
        ),
        SettingsTile(
          art: AppArt.grade,
          title: '成绩查询',
          onTap: onOpenGrades,
        ),
        SettingsTile(
          art: AppArt.exam,
          title: '考试安排',
          onTap: onOpenExamSchedule,
        ),
        SettingsTile(
          art: AppArt.toolbox,
          title: '工具箱',
          onTap: onOpenToolbox,
        ),
      ]),
      SettingsSection(title: '社区', children: [
        SettingsTile(
          art: AppArt.announce,
          title: '公告中心',
          subtitle: latest?.title ?? '暂无公告',
          maxSubtitleLines: 1,
          value: unreadAnnouncements.isEmpty
              ? null
              : '${unreadAnnouncements.length} 条未读',
          onTap: onOpenAnnouncements,
        ),
        SettingsTile(
          art: AppArt.sections,
          title: '社区版块',
          value: '$sectionCount 个',
          onTap: onOpenWaterSectionDirectory,
        ),
        SettingsTile(
          art: AppArt.vote,
          title: '校园投票',
          onTap: onOpenPolls,
        ),
      ]),
      SettingsSection(title: '帮助', children: [
        SettingsTile(
          art: AppArt.support,
          title: '意见反馈',
          onTap: onOpenFeedback,
        ),
        SettingsTile(
          art: AppArt.group,
          title: '加入群聊',
          onTap: () => showGroupChatDialog(context),
        ),
      ]),
    ];
  }

  Widget _buildCheckInCard(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final foreground = scheme.onPrimaryContainer;
    return AppCardSurface(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(AppShape.of(context).lg),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  streakDays > 0 ? '连续签到 $streakDays 天' : '每日签到',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: foreground,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  checkInError
                      ? '签到状态没有加载出来'
                      : checkedIn
                          ? '今天已签到'
                          : '今天还没签到',
                  style: TextStyle(fontSize: 13, color: foreground),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FilledButton(
            onPressed: checkInLoading
                ? null
                : checkInError
                    ? (onRetryCheckIn ?? onCheckIn)
                    : onCheckIn,
            child: Text(checkInError
                ? '重试'
                : checkedIn
                    ? '签到记录'
                    : '签到'),
          ),
        ],
      ),
    );
  }
}
