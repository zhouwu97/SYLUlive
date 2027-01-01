import 'package:flutter/material.dart';

import '../../models/competition_dashboard_summary.dart';
import '../settings/settings_tile.dart';
import '../../widgets/app_art_icon.dart';
import 'package:shenliyuan/theme/app_icons.dart';

/// 竞赛中心分组列表里的「我的竞赛档案」一行。
class CompetitionProfileCompactCard extends StatelessWidget {
  final bool isLoggedIn;
  final CompetitionDashboardSummary? summary;
  final bool loading;
  final String? error;
  final VoidCallback onTap;
  final VoidCallback onRetry;

  const CompetitionProfileCompactCard({
    super.key,
    required this.isLoggedIn,
    required this.summary,
    required this.loading,
    required this.error,
    required this.onTap,
    required this.onRetry,
  });

  String get _subtitle {
    if (!isLoggedIn) return '登录后管理竞赛目标、经历与能力画像';
    if (error != null && summary == null) return '竞赛档案暂时无法读取';
    if (loading && summary == null) return '正在读取竞赛档案';
    final data = summary;
    if (data == null || (!data.preferenceConfigured && data.awardTotal == 0)) {
      return '还未完善 · 设置目标或添加竞赛经历';
    }
    if (data.pendingAwardCount > 0) {
      return '${data.awardTotal}段经历 · ${data.pendingAwardCount}项核验中 · 查看竞赛画像';
    }
    if (data.awardTotal > 0) {
      return '目标${data.preferenceConfigured ? '已设置' : '待完善'} · '
          '${data.awardTotal}段经历 · ${data.verifiedAwardCount}项已核验';
    }
    return '目标已设置 · 暂无竞赛经历 · 画像待完善';
  }

  @override
  Widget build(BuildContext context) {
    final failed = error != null && summary == null;
    return SettingsTile(
      key: const Key('competition-profile-compact-card'),
      art: AppArt.idcard,
      title: '我的竞赛档案',
      subtitle: _subtitle,
      maxSubtitleLines: 1,
      onTap: failed ? onRetry : onTap,
      trailing: failed
          ? IconButton(
              key: const Key('competition-profile-retry'),
              tooltip: '重试',
              onPressed: onRetry,
              icon: const Icon(AppIcons.refresh, size: 20),
            )
          : null,
    );
  }
}
