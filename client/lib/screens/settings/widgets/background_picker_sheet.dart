import 'package:shenliyuan/widgets/app_card.dart';
import 'package:shenliyuan/widgets/app_dialog.dart';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../../theme/app_theme_tokens.dart';
import '../../../config/api_constants.dart';
import '../../../config/wallpaper_catalog.dart';
import '../../../providers/auth_provider.dart';
import '../../../providers/theme_provider.dart';
import '../../../services/wallpaper_prefetch_service.dart';
import '../../../widgets/campus/campus_theme.dart';
import '../../../widgets/settings/campus_segmented_control.dart';

/// 精美极简风格壁纸选择底部面板
class BackgroundPickerSheet extends StatefulWidget {
  final bool initialIsLandscape;

  const BackgroundPickerSheet({
    super.key,
    this.initialIsLandscape = false,
  });

  static Future<void> show(BuildContext context, {bool isLandscape = false}) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => BackgroundPickerSheet(initialIsLandscape: isLandscape),
    );
  }

  @override
  State<BackgroundPickerSheet> createState() => _BackgroundPickerSheetState();
}

class _BackgroundPickerSheetState extends State<BackgroundPickerSheet> {
  late bool _isLandscape;
  String? _pending;

  @override
  void initState() {
    super.initState();
    _isLandscape = widget.initialIsLandscape;
  }

  String? _remoteWallpaperUrl(String assetName) {
    if (downloadableWallpapers.contains(assetName)) {
      return '${ApiConstants.appAssets}/$assetName';
    }
    if (!assetName.startsWith('tablet_landscape_') &&
        !assetName.startsWith('phone_wallpaper_')) {
      return null;
    }
    return '${WallpaperPrefetchService.baseUrl}/$assetName';
  }

  String _backgroundPreviewAsset(String assetName) {
    if (_remoteWallpaperUrl(assetName) == null) {
      return ThemeProvider.resolveBundledAssetPath(assetName);
    }
    return wallpaperThumbnail(assetName);
  }

  Future<void> _setBackground(
    ThemeProvider themeProvider,
    bool isLandscape,
    String imagePath, {
    bool fillScreen = false,
  }) async {
    if (isLandscape) {
      await themeProvider.setLandscapeBackgroundImage(
        imagePath,
        fillScreen: fillScreen,
      );
    } else {
      await themeProvider.setBackgroundImage(imagePath, fillScreen: fillScreen);
    }
  }

  /// 纯创建保存新壁纸，由 ThemeProvider 统筹旧文件异步销毁
  Future<String> _saveBackgroundFile(
    String sourcePath, {
    required bool isLandscape,
  }) async {
    final appDir = await getApplicationDocumentsDirectory();
    final customDir = Directory(path.join(appDir.path, 'wallpapers', 'custom'));
    if (!await customDir.exists()) {
      await customDir.create(recursive: true);
    }
    final ext = path.extension(sourcePath).isEmpty
        ? '.jpg'
        : path.extension(sourcePath);
    final fileName =
        '${isLandscape ? 'landscape_background' : 'background'}_${DateTime.now().millisecondsSinceEpoch}$ext';
    final savedPath = path.join(customDir.path, fileName);

    final bytes = await File(sourcePath).readAsBytes();
    await File(savedPath).writeAsBytes(bytes, flush: true);

    return savedPath;
  }

  Future<void> _useBundledBackground(
    ThemeProvider themeProvider,
    String assetName,
    bool isLandscape,
  ) async {
    if (_pending != null) return;
    setState(() => _pending = assetName);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _applyPreset(themeProvider, assetName, isLandscape);
      if (mounted && ModalRoute.of(context)!.isCurrent) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        messenger.showSnackBar(const SnackBar(content: Text('壁纸保存失败，请重试')));
      }
    } finally {
      if (mounted) setState(() => _pending = null);
    }
  }

  Future<void> _applyPreset(
    ThemeProvider themeProvider,
    String assetName,
    bool isLandscape,
  ) async {
    final remoteUrl = _remoteWallpaperUrl(assetName);
    if (remoteUrl == null) {
      await _setBackground(
        themeProvider,
        isLandscape,
        assetName,
        fillScreen: false,
      );
      return;
    }

    if (kIsWeb) {
      await _setBackground(
        themeProvider,
        isLandscape,
        remoteUrl,
        fillScreen: true,
      );
      return;
    }

    if (!mounted) return;
    if (!downloadableWallpapers.contains(assetName) &&
        !context.read<AuthProvider>().isLoggedIn) {
      await _setBackground(
        themeProvider,
        isLandscape,
        wallpaperThumbnail(assetName),
        fillScreen: true,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('当前使用预览图，登录后重新选择可下载高清壁纸'),
          ),
        );
      }
      return;
    }

    final dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 10)));
    String source;
    try {
      source = await WallpaperPrefetchService.localPathFor(assetName);
      await WallpaperPrefetchService.downloadAndVerifyImage(
        dio,
        remoteUrl,
        source,
      );
    } catch (_) {
      source = wallpaperThumbnail(assetName);
    } finally {
      dio.close();
    }
    if (!mounted || !ModalRoute.of(context)!.isCurrent) return;
    await _setBackground(themeProvider, isLandscape, source, fillScreen: true);
    if (mounted && source == wallpaperThumbnail(assetName)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已使用离线预览图，重新选择可重试高清下载')),
      );
    }
  }

  Future<void> _pickGalleryBackground(
    ThemeProvider themeProvider,
    bool isLandscape,
  ) async {
    final picker = ImagePicker();
    final image = await picker.pickImage(source: ImageSource.gallery);
    if (image == null) return;

    try {
      if (!mounted) return;
      final screenSize = MediaQuery.sizeOf(context);
      final isWideScreen = screenSize.width > screenSize.height;
      final targetRatioX = isLandscape
          ? (isWideScreen ? screenSize.width : 16.0)
          : (isWideScreen ? 9.0 : screenSize.width);
      final targetRatioY = isLandscape
          ? (isWideScreen ? screenSize.height : 9.0)
          : (isWideScreen ? 16.0 : screenSize.height);

      final cropped = await ImageCropper().cropImage(
        sourcePath: image.path,
        aspectRatio:
            CropAspectRatio(ratioX: targetRatioX, ratioY: targetRatioY),
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: '裁剪背景图片',
            toolbarColor: const Color(
                0xFF147C72), // theme: fixed Android 原生裁剪工具栏，P1.5 真机时迁移
            toolbarWidgetColor:
                Colors.white, // theme: fixed Android 原生裁剪工具栏，P1.5 真机时迁移
            initAspectRatio: CropAspectRatioPreset.original,
            lockAspectRatio: true,
          ),
          IOSUiSettings(
            title: '裁剪背景图片',
            aspectRatioLockEnabled: true,
          ),
        ],
      );

      if (cropped == null) return;

      final savedPath = await _saveBackgroundFile(
        cropped.path,
        isLandscape: isLandscape,
      );

      await _setBackground(
        themeProvider,
        isLandscape,
        savedPath,
        fillScreen: true,
      );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      debugPrint('Pick gallery background failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('设置背景失败'),
              backgroundColor: Colors.red), // theme: fixed 裁剪失败、删除背景危险操作语义色
        );
      }
    }
  }

  Future<void> _confirmClearCurrentDirection(
      ThemeProvider themeProvider) async {
    final title = _isLandscape ? '删除横屏背景' : '删除竖屏背景';
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: Text(title),
        content: Text('确定要删除已保存的${_isLandscape ? '横屏' : '竖屏'}背景图片吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
                foregroundColor:
                    CampusTheme.red), // theme: fixed 裁剪失败、删除背景危险操作语义色
            child: const Text('删除'),
          ),
        ],
      ),
    );

    if (ok == true) {
      if (_isLandscape) {
        await themeProvider.setLandscapeBackgroundImage(null);
      } else {
        await themeProvider.setBackgroundImage(null);
      }
      if (!themeProvider.hasAnyBackground) {
        await themeProvider.setCleanBackgroundMode();
      }
    }
  }

  Future<void> _confirmClearAll(ThemeProvider themeProvider) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: const Text('删除全部背景'),
        content: const Text('确定要删除已保存的竖屏和横屏背景图片吗？删除后将自动切换为简洁模式。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
                foregroundColor:
                    CampusTheme.red), // theme: fixed 裁剪失败、删除背景危险操作语义色
            child: const Text('删除全部'),
          ),
        ],
      ),
    );

    if (ok == true) {
      await themeProvider.clearBackground();
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final themeProvider = context.watch<ThemeProvider>();
    final presets = _isLandscape
        ? landscapePresetWallpaperAssets
        : phonePresetWallpaperAssets;

    final currentBg = _isLandscape
        ? themeProvider.landscapeBackgroundImage
        : themeProvider.backgroundImage;

    final mediaWidth = MediaQuery.of(context).size.width;
    final crossAxisCount = _isLandscape
        ? (mediaWidth >= 900 ? 4 : 3)
        : (mediaWidth >= 600 ? 4 : 3);
    final childAspectRatio = _isLandscape ? 16 / 9 : 9 / 16;

    final hasCurrentBg = _isLandscape
        ? themeProvider.hasLandscapeBackground
        : themeProvider.hasBackground;

    return AppCardSurface(
      followCardOpacity: false,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.82,
      ),
      decoration: BoxDecoration(
        color: AppThemeTokens.of(context).background,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 14,
        bottom: MediaQuery.of(context).padding.bottom + 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: isDark
                    ? AppThemeTokens.of(context)
                        .textSecondary
                        .withValues(alpha: 0x3D / 255)
                    : AppThemeTokens.of(context)
                        .textSecondary
                        .withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(
                '背景图片',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: AppThemeTokens.of(context).textPrimary,
                ),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 12),
          CampusSegmentedControl<bool>(
            items: const [
              CampusSegmentItem(
                value: false,
                label: '竖屏背景',
              ),
              CampusSegmentItem(
                value: true,
                label: '横屏背景',
              ),
            ],
            selectedValue: _isLandscape,
            onSelectionChanged: (selected) {
              if (_pending != null) return;
              setState(() {
                _isLandscape = selected;
              });
            },
          ),
          const SizedBox(height: 16),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: crossAxisCount,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      childAspectRatio: childAspectRatio,
                    ),
                    itemCount: presets.length,
                    itemBuilder: (context, index) {
                      final assetName = presets[index];
                      final previewAsset = _backgroundPreviewAsset(assetName);
                      final currentName = path.basename(currentBg ?? '');
                      final isSelected = currentBg == assetName ||
                          currentBg == previewAsset ||
                          (currentBg != null &&
                              currentBg == _remoteWallpaperUrl(assetName)) ||
                          currentName == assetName ||
                          currentName == 'remote_$assetName';

                      return GestureDetector(
                        onTap: () => _useBundledBackground(
                            themeProvider, assetName, _isLandscape),
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isSelected
                                  ? AppThemeTokens.of(context).primary
                                  : (AppThemeTokens.of(context).cardBorder),
                              width: isSelected ? 2 : 1,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.04),
                                blurRadius: 6,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Image.asset(
                                  previewAsset,
                                  fit: BoxFit.cover,
                                  alignment: Alignment.center,
                                  errorBuilder: (_, __, ___) => Container(
                                    color: isDark
                                        ? CampusTheme
                                            .darkCard // theme: fixed 图片错误占位色；契约第 3 节保留图片占位颜色
                                        : Colors.grey[
                                            200], // theme: fixed 图片错误占位色；契约第 3 节保留图片占位颜色
                                    child:
                                        const Icon(Icons.image_not_supported),
                                  ),
                                ),
                                if (_pending == assetName)
                                  const Center(
                                      child: CircularProgressIndicator())
                                else if (isSelected)
                                  Positioned(
                                    top: 6,
                                    right: 6,
                                    child: Container(
                                      padding: const EdgeInsets.all(4),
                                      decoration: BoxDecoration(
                                        color:
                                            AppThemeTokens.of(context).primary,
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        Icons.check_rounded,
                                        size: 14,
                                        color: AppThemeTokens.of(context)
                                            .onPrimary,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 18),
                  // 美化版“从相册选择图片”主按钮
                  Material(
                    color: AppThemeTokens.of(context).primaryContainer,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: _pending != null
                          ? null
                          : () => _pickGalleryBackground(
                                themeProvider,
                                _isLandscape,
                              ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        alignment: Alignment.center,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.add_photo_alternate_rounded,
                              size: 20,
                              color: AppThemeTokens.of(context).primary,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '从相册选择图片',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                color: AppThemeTokens.of(context).primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (hasCurrentBg) ...[
                    const SizedBox(height: 12),
                    Container(
                      decoration: BoxDecoration(
                        color: CampusTheme.red.withValues(
                            alpha: 0.06), // theme: fixed 裁剪失败、删除背景危险操作语义色
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: _pending != null
                              ? null
                              : () =>
                                  _confirmClearCurrentDirection(themeProvider),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 18,
                                  color: CampusTheme
                                      .red, // theme: fixed 裁剪失败、删除背景危险操作语义色
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '删除当前${_isLandscape ? "横屏" : "竖屏"}背景',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: CampusTheme
                                        .red, // theme: fixed 裁剪失败、删除背景危险操作语义色
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (themeProvider.hasAnyBackground) ...[
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: CampusTheme.red.withValues(
                            alpha: 0.06), // theme: fixed 裁剪失败、删除背景危险操作语义色
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: _pending != null
                              ? null
                              : () => _confirmClearAll(themeProvider),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(vertical: 10),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.cleaning_services_rounded,
                                  size: 18,
                                  color: CampusTheme
                                      .red, // theme: fixed 裁剪失败、删除背景危险操作语义色
                                ),
                                SizedBox(width: 6),
                                Text(
                                  '删除全部背景并恢复简洁模式',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: CampusTheme
                                        .red, // theme: fixed 裁剪失败、删除背景危险操作语义色
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
