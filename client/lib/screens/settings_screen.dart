import 'package:shenliyuan/widgets/app_dialog.dart';
import 'package:flutter/material.dart';
import '../theme/app_theme_tokens.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import '../platform/platform_capabilities.dart';
import '../providers/auth_provider.dart';
import '../providers/course_schedule_provider.dart';
import '../providers/edu_provider.dart';
import '../providers/theme_provider.dart';
import '../services/push_settings_service.dart';
import '../widgets/campus/campus_theme.dart';
import '../widgets/settings/settings_account_header.dart';
import '../widgets/settings/settings_page_scaffold.dart';
import '../widgets/settings/settings_section.dart';
import '../widgets/settings/settings_tile.dart';
import 'account_security_screen.dart';
import 'managed_bot_screen.dart';
import 'login_screen.dart';
import 'privacy_center_screen.dart';
import 'academic_data_settings_screen.dart';
import '../features/academic/application/academic_session_controller.dart';

import 'settings/appearance_settings_screen.dart';
import 'settings/diagnostics_settings_screen.dart';
import 'settings/notification_background_settings_screen.dart';
import 'about_app_screen.dart';
import '../widgets/app_art_icon.dart';

/// 简化后的重构版设置首页
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  RemotePushSnapshot? _pushSnapshot;
  String? _version;

  @override
  void initState() {
    super.initState();
    _loadSummaryStates();
    PackageInfo.fromPlatform().then((info) {
      if (mounted) setState(() => _version = info.version);
    }).ignore();
  }

  Future<void> _loadSummaryStates() async {
    RemotePushSnapshot? snapshot;
    if (PlatformCapabilities.current.supportsJPush) {
      snapshot = await PushSettingsService.getPushSnapshot();
    }

    if (mounted) {
      setState(() {
        _pushSnapshot = snapshot;
      });
    }
  }

  /// 右侧只放一个状态，细节进二级页看。
  String? _getNotificationSummary(int pendingIssues) {
    if (pendingIssues > 0) return '$pendingIssues 项待处理';
    final snapshot = _pushSnapshot;
    if (snapshot == null || !snapshot.supported) return null;
    return snapshot.optedIn ? '已开启' : '已关闭';
  }

  int _calculatePendingIssues() {
    final snapshot = _pushSnapshot;
    if (snapshot == null || !snapshot.supported || !snapshot.optedIn) {
      return 0;
    }
    int issues = 0;
    if (!snapshot.diagnosticsAvailable) {
      issues++;
    }
    if (!snapshot.notificationsEnabled) {
      issues++;
    }
    if (snapshot.registrationId == null || snapshot.registrationId!.isEmpty) {
      issues++;
    }
    if (!snapshot.privateChannelExists) {
      issues++;
    }
    if (snapshot.privateChannelBlocked) {
      issues++;
    }
    if (snapshot.aliasState == 'pending_bind') {
      issues++;
    }
    return issues;
  }

  Future<void> _handleLogout(
    BuildContext context,
    AuthProvider authProvider,
  ) async {
    final confirm = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: const Text('退出登录？'),
        content: const Text('教务资料会留在这台手机上，下次登录还能用。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: CampusTheme.red,
            ),
            child: const Text('退出'),
          ),
        ],
      ),
    );

    if (confirm != true || !context.mounted) return;

    final eduProvider = context.read<EduProvider>();
    final courseProvider = context.read<CourseScheduleProvider>();

    await context.read<AcademicSessionController>().resetSession();
    eduProvider.clearMemoryForAccountTransition();
    courseProvider.clearAllUserState();
    await authProvider.logout();

    if (context.mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeProvider = context.watch<ThemeProvider>();
    final authProvider = context.watch<AuthProvider>();
    final isLoggedIn = authProvider.isLoggedIn && authProvider.user != null;

    final pendingIssues = _calculatePendingIssues();

    return SettingsPageScaffold(
      title: '设置',
      onRefresh: _loadSummaryStates,
      children: [
        // 1. 顶部账号摘要
        const SettingsAccountHeader(),

        // 常用设置
        SettingsSection(
          title: '常用',
          children: [
            SettingsTile(
              art: AppArt.appearance,
              title: '界面',
              value: switch (themeProvider.themeMode) {
                ThemeMode.system => '跟随系统',
                ThemeMode.light => '浅色',
                ThemeMode.dark => '深色',
              },
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const AppearanceSettingsScreen(),
                  ),
                );
              },
            ),
            SettingsTile(
              art: AppArt.notify,
              title: '通知与更新',
              value: _getNotificationSummary(pendingIssues),
              valueColor: pendingIssues > 0
                  ? AppThemeTokens.of(context).warning
                  : null,
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        const NotificationBackgroundSettingsScreen(),
                  ),
                ).then((_) => _loadSummaryStates());
              },
            ),
          ],
        ),

        // 账号与隐私
        SettingsSection(
          title: '账号与隐私',
          children: [
            SettingsTile(
              art: AppArt.security,
              title: '账号与安全',
              value: isLoggedIn
                  ? (authProvider.user!.emailBound ? '邮箱已绑定' : '未绑定邮箱')
                  : null,
              onTap: () {
                if (isLoggedIn) {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const AccountSecurityScreen(),
                    ),
                  );
                } else {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      settings: const RouteSettings(name: '/login'),
                      builder: (_) => const LoginScreen(),
                    ),
                  );
                }
              },
            ),
            SettingsTile(
              art: AppArt.privacy,
              title: '隐私与数据',
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const PrivacyCenterScreen(),
                  ),
                );
              },
            ),
            SettingsTile(
              art: AppArt.bot,
              title: '我的 AI 机器人',
              onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => isLoggedIn
                        ? const ManagedBotScreen()
                        : const LoginScreen(),
                  )),
            ),
            SettingsTile(
              art: AppArt.edu,
              title: '教务资料',
              onTap: isLoggedIn
                  ? () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const AcademicDataSettingsScreen(),
                        ),
                      );
                    }
                  : null,
              enabled: isLoggedIn,
            ),
          ],
        ),

        // 支持与其他
        SettingsSection(
          title: '其他',
          children: [
            SettingsTile(
              art: AppArt.diagnose,
              title: '诊断与反馈',
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const DiagnosticsSettingsScreen(),
                  ),
                ).then((_) => _loadSummaryStates());
              },
            ),
            SettingsTile(
              art: AppArt.about,
              title: '关于沈理校园',
              value: _version == null ? null : 'V$_version',
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                      builder: (_) => const AboutAppScreen()),
                );
              },
            ),
          ],
        ),

        // 退出登录按钮卡片
        if (isLoggedIn) ...[
          SettingsSection(
            children: [
              Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: () => _handleLogout(context, authProvider),
                  child: SizedBox(
                    height: 54,
                    child: Center(
                      child: Text(
                        '退出登录',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          color: AppThemeTokens.of(context).error,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
