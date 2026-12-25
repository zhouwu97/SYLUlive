import '../../widgets/app_dialog.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../platform/platform_capabilities.dart';
import '../../platform/update_download_bridge.dart';
import '../../providers/auth_provider.dart';
import '../../services/keep_alive_service.dart';
import '../../services/app_update_preferences.dart';
import '../../services/app_update_coordinator.dart';
import '../../services/push_settings_service.dart';
import '../../utils/app_feedback.dart';
import '../../widgets/campus/campus_theme.dart';
import '../../widgets/settings/settings_page_scaffold.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_switch.dart';
import '../../widgets/settings/settings_tile.dart';

enum RemotePushUiStatus {
  disabled,
  loading,
  ready,
  permissionDenied,
  registrationFailed,
  configuring,
  channelUnavailable,
  channelBlocked,
  diagnosticsUnavailable,
}

enum _KeepAliveGuideAction { later, openSettings }

/// 通知与后台设置二级页
class NotificationBackgroundSettingsScreen extends StatefulWidget {
  const NotificationBackgroundSettingsScreen({super.key});

  @override
  State<NotificationBackgroundSettingsScreen> createState() =>
      _NotificationBackgroundSettingsScreenState();
}

class _NotificationBackgroundSettingsScreenState
    extends State<NotificationBackgroundSettingsScreen> {
  KeepAliveStatus _keepAliveStatus = const KeepAliveStatus.unsupported();
  bool _keepAliveBusy = false;
  bool _hideRecentsBusy = false;

  RemotePushUiStatus _pushStatus = RemotePushUiStatus.loading;
  final AppUpdatePreferences _updatePreferences = AppUpdatePreferences();
  AppUpdatePreferencesSnapshot? _updatePreferencesSnapshot;
  bool _betaUpdatesBusy = false;
  String? _updatePreferencesError;

  @override
  void initState() {
    super.initState();
    _loadKeepAliveStatus();
    _loadPushState();
    _loadUpdatePreferences();
  }

  Future<void> _loadUpdatePreferences() async {
    try {
      final snapshot = await _updatePreferences.read();
      if (mounted) {
        setState(() {
          _updatePreferencesSnapshot = snapshot;
          _updatePreferencesError = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _updatePreferencesError = '读取更新设置失败，点击重试');
      }
    }
  }

  Future<void> _setBetaUpdates(bool value) async {
    if (_betaUpdatesBusy) return;
    final coordinator = context.read<AppUpdateCoordinator>();
    setState(() => _betaUpdatesBusy = true);
    try {
      await coordinator.setBetaUpdates(value);
      await _loadUpdatePreferences();
      if (mounted &&
          (coordinator.errorMessage != null ||
              coordinator.betaErrorMessage != null)) {
        AppFeedback.error('设置已保存，检查更新失败，请下拉重试', context: context);
      }
    } catch (_) {
      if (mounted) AppFeedback.error('保存失败，请重试', context: context);
    } finally {
      if (mounted) setState(() => _betaUpdatesBusy = false);
    }
  }

  Future<void> _setSilentDownload(bool value) async {
    await _updatePreferences.setSilentDownload(value);
    await _loadUpdatePreferences();
  }

  Future<void> _setWifiOnly(bool value) async {
    await _updatePreferences.setWifiOnly(value);
    await _loadUpdatePreferences();
  }

  Future<void> _setBackgroundDownload(bool value) async {
    await _updatePreferences.setBackgroundDownload(value);
    await _loadUpdatePreferences();
  }

  Future<void> _loadPushState() async {
    if (!PlatformCapabilities.current.supportsJPush) {
      if (mounted) {
        setState(() {
          _pushStatus = RemotePushUiStatus.disabled;
        });
      }
      return;
    }

    final snapshot = await PushSettingsService.getPushSnapshot();
    final resolved = resolveRemotePushStatus(snapshot);

    RemotePushUiStatus status;
    switch (resolved) {
      case ResolvedPushStatus.disabled:
        status = RemotePushUiStatus.disabled;
        break;
      case ResolvedPushStatus.permissionDenied:
        status = RemotePushUiStatus.permissionDenied;
        break;
      case ResolvedPushStatus.registrationFailed:
        status = RemotePushUiStatus.registrationFailed;
        break;
      case ResolvedPushStatus.configuring:
        status = RemotePushUiStatus.configuring;
        break;
      case ResolvedPushStatus.channelUnavailable:
        status = RemotePushUiStatus.channelUnavailable;
        break;
      case ResolvedPushStatus.channelBlocked:
        status = RemotePushUiStatus.channelBlocked;
        break;
      case ResolvedPushStatus.diagnosticsUnavailable:
        status = RemotePushUiStatus.diagnosticsUnavailable;
        break;
      case ResolvedPushStatus.ready:
        status = RemotePushUiStatus.ready;
        break;
    }

    if (!mounted) return;
    setState(() {
      _pushStatus = status;
    });
  }

  Future<void> _handlePushToggle(bool enabled) async {
    if (_pushStatus == RemotePushUiStatus.loading) return;

    final previousStatus = _pushStatus;
    setState(() {
      _pushStatus = RemotePushUiStatus.loading;
    });

    final auth = context.read<AuthProvider>();

    if (enabled) {
      final result = await PushSettingsService.enableAndRegister(auth);
      if (!mounted) return;
      AppFeedback.info(result.message, context: context);
      await _loadPushState();
      return;
    }

    final result = await PushSettingsService.disable(auth);
    if (!mounted) return;

    if (!result.success) {
      setState(() => _pushStatus = previousStatus);
      AppFeedback.error(
        result.errorMessage ?? '关闭推送失败',
        context: context,
      );
      return;
    }

    AppFeedback.success(
      '已关闭消息推送',
      context: context,
    );
    await _loadPushState();
  }

  Future<void> _loadKeepAliveStatus() async {
    final status = await KeepAliveService.instance.status();
    if (!mounted) return;
    setState(() => _keepAliveStatus = status);
  }

  Future<void> _setKeepAliveEnabled(bool enabled) async {
    if (_keepAliveBusy) return;

    // “稍后再说”表示暂不启用前台服务；不能先写入开启状态，再让用户
    // 以为只是关闭了说明弹窗。
    if (enabled && !_keepAliveStatus.enabled) {
      final action = await _showKeepAliveGuideDialog();
      if (!mounted || action != _KeepAliveGuideAction.openSettings) {
        await _loadKeepAliveStatus();
        return;
      }
    }

    setState(() => _keepAliveBusy = true);
    final status = await KeepAliveService.instance.setEnabled(enabled);
    if (!mounted) return;
    setState(() {
      _keepAliveStatus = status;
      _keepAliveBusy = false;
    });
    if (enabled) {
      await KeepAliveService.instance.openSettings();
    }
  }

  Future<void> _setHideRecentsEnabled(bool enabled) async {
    if (_hideRecentsBusy) return;
    setState(() => _hideRecentsBusy = true);
    final status =
        await KeepAliveService.instance.setHideRecentsEnabled(enabled);
    if (!mounted) return;
    setState(() {
      _keepAliveStatus = status;
      _hideRecentsBusy = false;
    });
  }

  /// 从说明入口打开系统设置时，不改变保活开关的当前状态。
  Future<void> _openKeepAliveGuide() async {
    final action = await _showKeepAliveGuideDialog();
    if (action == _KeepAliveGuideAction.openSettings) {
      await KeepAliveService.instance.openSettings();
    }
  }

  Future<_KeepAliveGuideAction> _showKeepAliveGuideDialog() async {
    final dialogTheme = CampusTheme.withBrandAccent(Theme.of(context));
    return await showAppDialog<_KeepAliveGuideAction>(
          context: context,
          builder: (ctx) => Theme(
            data: dialogTheme,
            child: AppAlertDialog(
              title: const Text('允许后台运行'),
              content: const SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('想让私信及时送达，请在系统设置里完成这三步：'),
                    SizedBox(height: 12),
                    Text('1. 电池：选“无限制”'),
                    SizedBox(height: 6),
                    Text('2. 自启动：打开'),
                    SizedBox(height: 6),
                    Text('3. 最近任务：给沈理校园加锁'),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx, rootNavigator: true)
                      .pop(_KeepAliveGuideAction.later),
                  child: const Text('稍后再说'),
                ),
                FilledButton(
                  onPressed: () {
                    Navigator.of(ctx, rootNavigator: true)
                        .pop(_KeepAliveGuideAction.openSettings);
                  },
                  child: const Text('去设置'),
                ),
              ],
            ),
          ),
        ) ??
        _KeepAliveGuideAction.later;
  }

  /// 正常时不解释，只在需要用户处理时说明原因。
  String? _pushProblem() => switch (_pushStatus) {
        RemotePushUiStatus.loading ||
        RemotePushUiStatus.ready ||
        RemotePushUiStatus.disabled =>
          null,
        RemotePushUiStatus.permissionDenied => '系统没有允许通知，点这里去打开',
        RemotePushUiStatus.registrationFailed => '暂时没连上推送服务，请稍后重试',
        RemotePushUiStatus.configuring => '正在开通，稍后会自动完成',
        RemotePushUiStatus.channelUnavailable => '私信通知还没准备好，重新打开 App 试试',
        RemotePushUiStatus.channelBlocked => '系统关闭了私信通知，点这里去打开',
        RemotePushUiStatus.diagnosticsUnavailable => '暂时读不到状态，下拉刷新试试',
      };

  VoidCallback? _pushFix() => switch (_pushStatus) {
        RemotePushUiStatus.permissionDenied =>
          PushSettingsService.openAppNotificationSettings,
        RemotePushUiStatus.channelBlocked => () =>
            PushSettingsService.openNotificationChannelSettings(
                'private_message'),
        _ => null,
      };

  @override
  Widget build(BuildContext context) {
    final supportsJPush = PlatformCapabilities.current.supportsJPush;
    final isPushActive = _pushStatus == RemotePushUiStatus.ready ||
        _pushStatus == RemotePushUiStatus.permissionDenied ||
        _pushStatus == RemotePushUiStatus.registrationFailed ||
        _pushStatus == RemotePushUiStatus.configuring ||
        _pushStatus == RemotePushUiStatus.channelUnavailable ||
        _pushStatus == RemotePushUiStatus.channelBlocked;
    final updates = _updatePreferencesSnapshot;

    return SettingsPageScaffold(
      title: '通知与更新',
      onRefresh: () async {
        await _loadKeepAliveStatus();
        await _loadPushState();
        await _loadUpdatePreferences();
        if (context.mounted &&
            PlatformCapabilities.current.supportsInAppPackageInstall) {
          await context.read<AppUpdateCoordinator>().check(force: true);
        }
      },
      children: [
        SettingsSection(
          footer: supportsJPush
              ? '私信、评论和系统通知。课程和考试提醒由手机本地发出，不受这个开关影响。'
              : '课程和考试提醒由手机本地发出，仍可正常使用。',
          children: [
            SettingsTile(
              title: '消息推送',
              subtitle: _pushProblem(),
              value: supportsJPush ? null : '此设备不支持',
              onTap: _pushFix(),
              trailing: supportsJPush
                  ? SettingsSwitch(
                      value: isPushActive,
                      onChanged: _pushStatus == RemotePushUiStatus.loading
                          ? null
                          : _handlePushToggle,
                    )
                  : null,
            ),
          ],
        ),
        if (_keepAliveStatus.supported)
          SettingsSection(
            title: '后台',
            children: [
              SettingsTile(
                title: '后台常驻',
                subtitle: _keepAliveStatus.enabled &&
                        !_keepAliveStatus.serviceRunning
                    ? '已开启，等待系统启动'
                    : '打开后私信更及时',
                trailing: SettingsSwitch(
                  value: _keepAliveStatus.enabled,
                  onChanged: _keepAliveBusy ? null : _setKeepAliveEnabled,
                ),
              ),
              SettingsTile(
                title: '从最近任务隐藏',
                trailing: SettingsSwitch(
                  value: _keepAliveStatus.hideRecentsEnabled,
                  onChanged: _hideRecentsBusy ? null : _setHideRecentsEnabled,
                ),
              ),
              SettingsTile(
                title: '允许后台运行',
                onTap: _openKeepAliveGuide,
              ),
            ],
          ),
        if (PlatformCapabilities.current.supportsInAppPackageInstall)
          SettingsSection(
            title: '更新',
            children: [
              if (_updatePreferencesError != null)
                SettingsTile(
                  title: _updatePreferencesError!,
                  onTap: _loadUpdatePreferences,
                ),
              SettingsTile(
                title: '自动下载更新',
                trailing: SettingsSwitch(
                  value: updates?.silentDownload ?? true,
                  onChanged: updates == null ? null : _setSilentDownload,
                ),
              ),
              SettingsTile(
                title: '仅 WLAN 下载',
                trailing: SettingsSwitch(
                  value: updates?.wifiOnly ?? true,
                  onChanged: updates == null ? null : _setWifiOnly,
                ),
              ),
              SettingsTile(
                title: '切到后台时继续下载',
                trailing: SettingsSwitch(
                  value: updates?.backgroundDownload ?? true,
                  onChanged: updates == null ? null : _setBackgroundDownload,
                ),
              ),
              SettingsTile(
                title: '接收测试版',
                subtitle: '更早用到新功能，可能不稳定',
                trailing: SettingsSwitch(
                  value: updates?.betaUpdates ?? false,
                  onChanged: updates == null || _betaUpdatesBusy
                      ? null
                      : _setBetaUpdates,
                ),
              ),
              SettingsTile(
                title: '更新包',
                value:
                    _updateStatusText(context.watch<AppUpdateCoordinator>()),
              ),
            ],
          ),
      ],
    );
  }

  String _updateStatusText(AppUpdateCoordinator coordinator) {
    final status = coordinator.downloadStatus;
    switch (status.state) {
      case AppUpdateDownloadState.ready:
        return '已下载';
      case AppUpdateDownloadState.downloading:
      case AppUpdateDownloadState.queued:
      case AppUpdateDownloadState.verifying:
        return status.totalBytes > 0
            ? '正在下载 ${(status.progress * 100).toStringAsFixed(0)}%'
            : '正在下载';
      case AppUpdateDownloadState.paused:
        return '已暂停';
      case AppUpdateDownloadState.failed:
        return '下载失败';
      case AppUpdateDownloadState.idle:
        return '没有下载任务';
    }
  }
}
