import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../providers/theme_provider.dart';
import '../../widgets/app_card.dart';
import '../../widgets/settings/settings_section.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_bottom_sheet.dart';
import 'theme_current_banner.dart';
import 'installed_themes_screen.dart';
import 'launcher_icon_service.dart';
import 'theme_appearance_exporter.dart';
import 'theme_appearance.dart';
import 'theme_beta_notice.dart';
import 'theme_import_screen.dart';
import 'theme_layout_decoration_screen.dart';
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

  Future<void> _showExportOptions(ThemeProvider provider) async {
    if (_busy) return;
    final box = context.findRenderObject() as RenderBox?;
    final origin =
        box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final colors = Theme.of(sheetContext).colorScheme;
        return AppCardSurface(
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: const Icon(Icons.share_outlined),
                    title: const Text('系统分享'),
                    subtitle: const Text('通过聊天或系统分享面板发送 .sltheme'),
                    onTap: () => Navigator.of(sheetContext).pop('share'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.save_alt_outlined),
                    title: const Text('保存到文件'),
                    subtitle: const Text('将当前混搭外观保存为本机 .sltheme 文件'),
                    onTap: () => Navigator.of(sheetContext).pop('save'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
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
            manifest,
            ThemeGroup.values.toSet(),
            '',
          );
          return ThemeWorkshopExportStage.capture(context, appearance, (path) {
            final bytes =
                contents[path.startsWith('/') ? path.substring(1) : path];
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
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('已导出 $fileName')),
            );
          }
        }
      }
    } catch (_) {
      if (mounted) setState(() => _error = '当前外观导出失败，请重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore(ThemeProvider theme) async {
    final choice = await showAppModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              key: const ValueKey('theme-original-default'),
              leading: const Icon(Icons.palette_outlined),
              title: const Text('默认主题（经典）'),
              subtitle: const Text('恢复原始青绿配色、纯色背景和默认布局'),
              onTap: () => Navigator.pop(ctx, 'classic'),
            ),
            ListTile(
              leading: const Icon(Icons.undo_rounded),
              title: const Text('恢复上一个外观'),
              enabled: theme.hasPreviousAppearance,
              onTap: () => Navigator.pop(ctx, 'previous'),
            ),
            ListTile(
              leading: const Icon(Icons.settings_backup_restore),
              title: const Text(ThemeBetaNotice.enabled ? '恢复默认外观' : '恢复手动外观'),
              enabled:
                  theme.persistedAppearance.data.isNotEmpty || theme.isInTrial,
              onTap: () => Navigator.pop(ctx, 'manual'),
            ),
            const SizedBox(height: 12),
          ]),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    await _change(switch (choice) {
      'classic' => (provider) => provider.applyOriginalDefaultAppearance(),
      'previous' => (provider) => provider.restorePreviousAppearance(),
      _ => _restoreDefaultAppearance,
    });
  }

  void _open(Widget page) {
    Navigator.of(context)
        .push(MaterialPageRoute<Object?>(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeProvider>();
    final t = AppThemeTokens.of(context);
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final tools = <(IconData, String, VoidCallback)>[
      (
        Icons.folder_outlined,
        '本机主题',
        () => _open(const InstalledThemesScreen())
      ),
      (
        Icons.article_outlined,
        '我的投稿',
        () => _open(const MyThemeSubmissionsScreen())
      ),
      (
        Icons.widgets_outlined,
        '桌面图标',
        () => _open(const LauncherIconSettingsScreen())
      ),
      (
        Icons.dashboard_outlined,
        '布局与装饰',
        () => _open(const ThemeLayoutDecorationScreen())
      ),
      (
        Icons.file_download_outlined,
        '导入主题',
        () => _open(const ThemeImportScreen())
      ),
      (Icons.ios_share_rounded, '导出当前外观', () => _showExportOptions(theme)),
    ];

    Widget destination(bool library) {
      final accent = library
          ? (t.isDark ? const Color(0xFFFFBC93) : const Color(0xFF98522E))
          : t.primary;
      return AppCardMaterial(
        color: t.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(17),
          side: BorderSide(color: t.divider),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _busy ? null : () => _open(ThemeStoreScreen(library: library)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
            child: Row(children: [
              Container(
                width: 39,
                height: 39,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(13),
                  color: accent.withValues(alpha: .11),
                ),
                child: Icon(
                    library
                        ? Icons.inventory_2_outlined
                        : Icons.shopping_bag_outlined,
                    size: 23,
                    color: accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                  child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(library ? '主题仓库' : '主题商城',
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 3),
                  Text(library ? '使用与更新' : '浏览与购买',
                      style: TextStyle(fontSize: 12, color: t.textSecondary)),
                ],
              )),
              Icon(Icons.chevron_right_rounded,
                  color: t.textSecondary, size: 17),
            ]),
          ),
        ),
      );
    }

    Widget tool(int i) {
      final (icon, label, action) = tools[i];
      return Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: _busy ? null : action,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(children: [
                Icon(icon, size: 20, color: t.primary),
                const SizedBox(width: 10),
                Expanded(
                    child: Text(label,
                        style: const TextStyle(
                            fontSize: 14.5, fontWeight: FontWeight.w500))),
              ]),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ThemeCurrentBanner(onEdit: _busy ? null : widget.onEditTheme),
        const SizedBox(height: 14),
        LayoutBuilder(builder: (context, size) {
          final stacked = size.maxWidth < 226 + 118 * scale;
          if (stacked) {
            return Column(children: [
              destination(false),
              const SizedBox(height: 8),
              destination(true)
            ]);
          }
          return Row(children: [
            Expanded(child: destination(false)),
            const SizedBox(width: 10),
            Expanded(child: destination(true)),
          ]);
        }),
        const SizedBox(height: 22),
        const Padding(
          padding: EdgeInsets.only(left: 3, bottom: 8),
          child: Text('主题管理',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        ),
        LayoutBuilder(builder: (context, size) {
          final columns = size.maxWidth >= 130 + 180 * scale ? 2 : 1;
          return SettingsSection(children: [
            for (int i = 0; i < tools.length; i += columns)
              Row(children: [
                Expanded(child: tool(i)),
                if (columns == 2) ...[
                  SizedBox(
                      height: 20,
                      child: VerticalDivider(width: 1, color: t.divider)),
                  Expanded(child: tool(i + 1)),
                ],
              ]),
          ]);
        }),
        SettingsSection(children: [
          ListTile(
            leading: Icon(Icons.history_rounded, color: t.primary, size: 21),
            minLeadingWidth: 20,
            title: const Text('恢复外观', style: TextStyle(fontSize: 15)),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (scale < 1.25 && MediaQuery.sizeOf(context).width >= 360)
                Text('默认、上一个或手动外观',
                    style: TextStyle(color: t.textSecondary, fontSize: 12)),
              Icon(Icons.chevron_right_rounded,
                  color: t.textSecondary, size: 18),
            ]),
            onTap: _busy ? null : () => _restore(theme),
          ),
        ]),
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
