import '../../widgets/app_action_sheet.dart';
import 'package:shenliyuan/utils/app_feedback.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../providers/theme_provider.dart';
import '../../widgets/settings/settings_section.dart';
import '../../widgets/settings/settings_tile.dart';
import 'installed_themes_screen.dart';
import 'launcher_icon_service.dart';
import 'theme_appearance_exporter.dart';
import 'theme_appearance.dart';
import 'theme_beta_notice.dart';
import 'theme_import_screen.dart';
import 'theme_manifest.dart';
import 'theme_store_screen.dart';
import 'theme_submission_screen.dart';
import 'theme_workshop_samples.dart';

class ThemeSection extends StatefulWidget {
  const ThemeSection({
    super.key,
    this.onEditTheme,
    this.saveExportFile,
    this.shareExportFile,
    this.onAppearanceChanged,
  });

  final VoidCallback? onEditTheme;
  final VoidCallback? onAppearanceChanged;
  final Future<String?> Function(String fileName, Uint8List bytes)?
      saveExportFile;
  final Future<void> Function(String fileName, Uint8List bytes, Rect? origin)?
      shareExportFile;

  @override
  State<ThemeSection> createState() => _ThemeSectionState();
}

class _ThemeSectionState extends State<ThemeSection> {
  bool _busy = false;
  String? _error;

  Future<void> _change(Future<void> Function(ThemeProvider) action,
      {bool appearanceChanged = true}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action(context.read<ThemeProvider>());
      if (mounted && appearanceChanged) widget.onAppearanceChanged?.call();
    } catch (_) {
      if (mounted) setState(() => _error = '外观未能恢复，请重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 内置默认主题的构建回到首次启动载入的主题，而不是清空成无主题外观。
  Future<void> _restoreDefaultAppearance(ThemeProvider provider) async {
    if (!ThemeBetaNotice.enabled) return provider.restoreManualAppearance();
    final pack = await ThemeBetaNotice.loadPack(DefaultAssetBundle.of(context));
    final installed = await provider.installTheme(pack, reuseExisting: true);
    await provider.restoreManualAppearance(defaultTheme: installed);
  }

  Future<String> _currentAppVersion() async {
    try {
      return (await PackageInfo.fromPlatform())
          .version
          .split('+')
          .first
          .split('-')
          .first;
    } catch (_) {
      return '1.0.0';
    }
  }

  /// 不常用的主题操作收在这里，主题分组只留常用入口。
  Future<void> _showMore(
    ThemeProvider provider, {
    required bool canRestorePrevious,
    required bool canRestoreDefault,
  }) async {
    final action = await showAppActionSheet<String>(
      context: context,
      title: '导入、导出与恢复',
      actions: [
        const AppSheetAction('import', '导入主题', icon: Icons.file_open_rounded),
        const AppSheetAction('export', '导出当前外观',
            icon: Icons.ios_share_rounded),
        const AppSheetAction('submissions', '我的投稿',
            icon: Icons.assignment_ind_rounded),
        if (canRestorePrevious)
          const AppSheetAction('previous', '恢复上一个外观',
              icon: Icons.undo_rounded),
        const AppSheetAction('original', '恢复经典外观',
            icon: Icons.history_rounded),
        if (canRestoreDefault)
          const AppSheetAction('default',
              ThemeBetaNotice.enabled ? '恢复默认外观' : '恢复手动外观',
              icon: Icons.settings_backup_restore_rounded),
      ],
    );
    if (!mounted) return;
    switch (action) {
      case 'import':
        _open(const ThemeImportScreen());
      case 'export':
        await _showExportOptions(provider);
      case 'submissions':
        _open(const MyThemeSubmissionsScreen());
      case 'previous':
        await _change((theme) => theme.restorePreviousAppearance());
      case 'original':
        await _change((theme) => theme.applyOriginalDefaultAppearance());
      case 'default':
        await _change(_restoreDefaultAppearance);
    }
  }

  Future<void> _showExportOptions(ThemeProvider provider) async {
    if (_busy) return;
    final box = context.findRenderObject() as RenderBox?;
    final origin =
        box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    final action = await showAppActionSheet<String>(
      context: context,
      title: '导出当前外观',
      actions: const [
        AppSheetAction('share', '分享给别人', icon: Icons.share_rounded),
        AppSheetAction('save', '保存到文件', icon: Icons.save_alt_rounded),
      ],
    );
    if (!mounted || action == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final version = await _currentAppVersion();
      final bytes = await provider.exportCurrentAppearance(
        appVersion: version,
        capturePreview: (manifest, contents) {
          if (!mounted) throw StateError('主题设置已关闭');
          final appearance = const ThemeAppearance.empty().apply(
            manifest, ThemeGroup.values.toSet(), '',
          );
          return ThemeWorkshopExportStage.capture(context, appearance, (path) {
            final bytes = contents[path.startsWith('/') ? path.substring(1) : path];
            return bytes == null ? null : MemoryImage(bytes);
          });
        },
      );
      if (!mounted) return;
      final fileName =
          '${ThemeAppearanceExporter.sanitizeFileName(provider.suggestedExportName)}.sltheme';
      if (action == 'share') {
        if (widget.shareExportFile != null) {
          await widget.shareExportFile!(fileName, bytes, origin);
        } else {
          await Share.shareXFiles(
            [
              XFile.fromData(
                bytes,
                name: fileName,
                mimeType: 'application/vnd.sylulive.theme+zip',
              ),
            ],
            fileNameOverrides: [fileName],
            sharePositionOrigin: origin,
          );
        }
      } else {
        final savedPath = widget.saveExportFile != null
            ? await widget.saveExportFile!(fileName, bytes)
            : await FilePicker.platform.saveFile(
                dialogTitle: '保存当前外观主题包',
                fileName: fileName,
                bytes: bytes,
              );
        if (savedPath != null && savedPath.isNotEmpty) {
          final target = File(savedPath);
          if (!await target.exists() || await target.length() == 0) {
            await target.parent.create(recursive: true);
            await target.writeAsBytes(bytes, flush: true);
          }
          if (mounted) {
            AppFeedback.success('已导出 $fileName', context: context);
          }
        }
      }
    } catch (_) {
      if (mounted) setState(() => _error = '当前外观导出失败，请重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _open(Widget page) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeProvider>();
    final canRestorePrevious = !_busy && theme.hasPreviousAppearance;
    final canRestoreDefault = !_busy &&
        (theme.persistedAppearance.data.isNotEmpty || theme.isInTrial);
    return SettingsSection(
      title: '主题',
      children: [
        SettingsTile(
          title: '当前外观',
          subtitle: theme.currentAppearanceSummary,
          enabled: !_busy,
        ),
        SettingsTile(
          title: '主题商城',
          subtitle: '用补签卡换新主题',
          enabled: !_busy,
          onTap: () => _open(const ThemeStoreScreen()),
        ),
        SettingsTile(
          title: '主题仓库',
          subtitle: '账号里已拥有的主题，换手机也在',
          enabled: !_busy,
          onTap: () => _open(const ThemeStoreScreen(library: true)),
        ),
        SettingsTile(
          title: '本机主题',
          subtitle: '下载或导入到这台手机的，离线可用',
          enabled: !_busy,
          onTap: () => _open(const InstalledThemesScreen()),
        ),
        if (widget.onEditTheme != null)
          SettingsTile(
            title: '编辑主题',
            enabled: !_busy,
            onTap: widget.onEditTheme,
          ),
        SettingsTile(
          title: '桌面图标',
          enabled: !_busy,
          onTap: () => _open(const LauncherIconSettingsScreen()),
        ),
        SettingsTile(
          title: '导入、导出与恢复',
          enabled: !_busy,
          onTap: () => _showMore(
            theme,
            canRestorePrevious: canRestorePrevious,
            canRestoreDefault: canRestoreDefault,
          ),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Semantics(liveRegion: true, child: Text(_error!)),
          ),
        if (theme.themeStorageWarning != null)
          ListTile(
            title: Text(theme.themeStorageWarning!),
            trailing: TextButton(
              onPressed: _busy
                  ? null
                  : () => _change((theme) => theme.retryThemeFileCleanup(),
                      appearanceChanged: false),
              child: const Text('重试'),
            ),
          ),
      ],
    );
  }
}
