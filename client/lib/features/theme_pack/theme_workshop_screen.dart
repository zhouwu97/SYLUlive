import 'package:shenliyuan/utils/app_feedback.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as path;
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../providers/theme_provider.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme_tokens.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_popup_menu.dart';
import '../../widgets/global_background_wrapper.dart';
import '../../widgets/opacity_safe_backdrop_filter.dart';
import 'launcher_icon_service.dart';
import 'theme_appearance.dart';
import 'theme_appearance_exporter.dart';
import 'theme_contrast.dart';
import 'theme_font_registry.dart';
import 'theme_layout_decoration_screen.dart';
import 'theme_manifest.dart';
import 'theme_motion.dart';
import 'theme_motion_capture.dart';
import 'theme_atlas_importer.dart';
import 'theme_pack_codec.dart';
import 'theme_pack_store.dart';
import 'theme_presentation.dart';
import 'theme_resolver.dart';
import 'theme_section.dart';
import 'theme_submission_screen.dart';
import 'theme_workshop_samples.dart';
import '../../widgets/fading_app_bar.dart';
import '../../widgets/settings/settings_switch.dart';
import 'package:shenliyuan/theme/app_icons.dart';

part 'workshop_draft.dart';
part 'workshop_export.dart';
part 'workshop_controller.dart';
part 'workshop_preview.dart';
part 'workshop_actions.dart';
part 'workshop_controls.dart';
part 'workshop_colors.dart';
part 'workshop_course_colors.dart';
part 'workshop_background.dart';
part 'workshop_effects.dart';
part 'workshop_assets.dart';
part 'theme_creation_guide.dart';

/// 主题工坊主页面（P2）：实时共享组件预览、十项能力编辑、对比度修正、草稿自动保存与规范包导出。
class ThemeWorkshopScreen extends StatefulWidget {
  const ThemeWorkshopScreen({
    super.key,
    this.initialState,
    this.draftStore,
    this.pickFilePath,
    this.saveExportFile,
    this.shareExportFile,
    this.appVersion,
    this.deviceSettingsBuilder,
  });

  final ThemeWorkshopStateData? initialState;
  final ThemeWorkshopDraftStore? draftStore;
  final Future<String?> Function(String purpose)? pickFilePath;
  final Future<String?> Function(String fileName, Uint8List bytes)?
      saveExportFile;
  final Future<void> Function(String fileName, Uint8List bytes, Rect? origin)?
      shareExportFile;
  final String? appVersion;
  final WidgetBuilder? deviceSettingsBuilder;

  @override
  State<ThemeWorkshopScreen> createState() => _ThemeWorkshopScreenState();
}

class _ThemeWorkshopScreenState extends State<ThemeWorkshopScreen> {
  static const _allowedTags = [
    '浅色',
    '深色',
    '明暗自适应',
    '简约',
    '清新',
    '可爱',
    '动漫',
    '风景',
    '校园',
    '节日',
    '纯色',
    '高对比',
    '复古',
    '科技',
  ];

  static const _seedPresets = [
    ('#147C72', '沈理青'),
    ('#2F7FD8', '海盐蓝'),
    ('#C9617E', '樱粉'),
    ('#3E6B4F', '松叶绿'),
    ('#5B7C8A', '墨夜蓝灰'),
    ('#7C5295', '暮紫'),
    ('#B86B28', '暖琥珀'),
  ];

  WorkshopSamplePage _samplePage = WorkshopSamplePage.home;
  WorkshopSampleState _sampleState = WorkshopSampleState.normal;
  WorkshopTab _activeTab = WorkshopTab.colors;
  bool _showDialogOverlay = false;
  bool _previewPaused = false;
  bool _previewCollapsed = false;
  ThemePlayback _previewPlayback = ThemePlayback.full;
  int? _atlasFrame;
  String _stateSlot = 'loading';
  String _ornamentSlot = 'fab';
  bool _importingEffect = false;
  bool _advancedTokensExpanded = false;
  String? _highlightedToken;
  String _wallpaperSlot = 'global';
  String _headerSlot = 'home';
  final _editorAnchor = GlobalKey();

  bool _leaving = false;

  late TextEditingController _seedHexController;
  final _seedHexFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    final provider = context.read<ThemeProvider?>();

    _editor =
        _WorkshopController(provider, widget.initialState, widget.draftStore)
          ..addListener(_refresh);
    _previewPaused = provider?.playback != ThemePlayback.full;
    _seedHexController = TextEditingController(
      text: _editor._state.variant(_editor._brightness).seedColor,
    );
    _ensureFontLoadedIfAny();
  }

  @override
  void dispose() {
    _editor.dispose();
    _seedHexController.dispose();
    _seedHexFocus.dispose();
    super.dispose();
  }

  late final _WorkshopController _editor;
  void _refresh() => setState(() {});
  void _redraw(VoidCallback update) => setState(update);
  void _reloadCurrentAppearance() {
    _editor.select('current', context.read<ThemeProvider>());
    _seedHexController.text = _editor._currentVariant.seedColor;
    _highlightedToken = null;
  }

  void _ensureFontLoadedIfAny() {
    final appearance = _editor._state.buildAppearance();
    final fg = appearance.group(ThemeGroup.font);
    if (fg == null) return;
    unawaited(
      ThemeFontRegistry.ensureLoaded(fg).then((loaded) {
        if (loaded != null && mounted) _redraw(() {});
      }),
    );
  }

  ImageProvider? _resolveLocalImage(String rawPath) {
    if (rawPath.isEmpty) return null;
    if (ThemeProvider.isBundledAssetBackground(rawPath)) {
      return AssetImage(ThemeProvider.resolveBundledAssetPath(rawPath));
    }
    return FileImage(File(rawPath));
  }

  void _handlePreviewFocus(WorkshopFocusTarget target) {
    _redraw(() {
      switch (target) {
        case WorkshopFocusTarget.colors:
          _activeTab = WorkshopTab.colors;
        case WorkshopFocusTarget.courses:
          _activeTab = WorkshopTab.courses;
        case WorkshopFocusTarget.wallpaper:
          _activeTab = WorkshopTab.wallpapers;
        case WorkshopFocusTarget.material:
          _activeTab = WorkshopTab.material;
        case WorkshopFocusTarget.layoutHome:
          _headerSlot = 'home';
          _activeTab = WorkshopTab.layout;
        case WorkshopFocusTarget.layoutCampus:
          _headerSlot = 'campus';
          _activeTab = WorkshopTab.layout;
        case WorkshopFocusTarget.layoutMe:
          _headerSlot = 'me';
          _activeTab = WorkshopTab.layout;
        case WorkshopFocusTarget.decoHome:
          _headerSlot = 'home';
          _activeTab = WorkshopTab.decoration;
        case WorkshopFocusTarget.decoCampus:
          _headerSlot = 'campus';
          _activeTab = WorkshopTab.decoration;
        case WorkshopFocusTarget.decoMe:
          _headerSlot = 'me';
          _activeTab = WorkshopTab.decoration;
        case WorkshopFocusTarget.icons:
          _activeTab = WorkshopTab.icons;
        case WorkshopFocusTarget.widgets:
          _activeTab = WorkshopTab.widgets;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final anchor = _editorAnchor.currentContext;
      if (anchor != null) Scrollable.ensureVisible(anchor);
    });
  }

  Future<void> _finishEditing() async {
    if (_leaving || _editor._exporting) return;
    _leaving = true;
    try {
      if (_editor._draftPending) await _editor._saveDraftNow();
      if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
      if (_editor._draftSaveFailed) {
        await _confirmDiscardOnSaveFailure();
      } else {
        Navigator.of(context).pop();
      }
    } finally {
      _leaving = false;
    }
  }

  Future<void> _confirmDiscardOnSaveFailure() async {
    final choice = await showAppDialog<String>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: const Text('草稿尚未保存'),
        content: const Text('自动保存草稿失败，现在离开会丢失未保存的修改。是否重试保存？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('cancel'),
            child: const Text('留在工坊'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop('discard'),
            child: const Text('放弃未保存修改'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('retry'),
            child: const Text('重试保存'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'retry') {
      await _editor._saveDraftNow();
      if (!_editor._draftSaveFailed && mounted) {
        Navigator.of(context).pop();
      }
    } else if (choice == 'discard') {
      Navigator.of(context).pop();
    }
  }

  void _selectBrightness(Brightness brightness) {
    _redraw(() {
      _editor._brightness = brightness;
      _seedHexController.text = _editor._currentVariant.seedColor;
    });
  }

  Widget _buildCategories(_WorkshopCategory category) {
    return _panel(
      context,
      radius: BorderRadius.circular(22),
      padding: const EdgeInsets.all(5),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const gap = 3.0;
          final scaled = MediaQuery.textScalerOf(context).scale(12);
          final fit = constraints.maxWidth / (scaled * 4 + 16);
          final columns = fit >= 8
              ? 8
              : fit >= 4
                  ? 4
                  : fit >= 3
                      ? 3
                      : 2;
          final width = (constraints.maxWidth - (columns - 1) * gap) / columns;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final item in _WorkshopCategory.values)
                SizedBox(
                  width: width,
                  child: _choiceTile(
                    key: ValueKey('workshop-category-${item.name}'),
                    selected: item == category,
                    onTap: () => _selectTab(item.tabs.first),
                    builder: (foreground) => Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 7),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(item.icon, size: 19, color: foreground),
                          const SizedBox(height: 3),
                          Text(
                            item.label,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: foreground,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  /// 分组列表里的一段：首段上圆角大、末段下圆角大，中间段只留小圆角。
  BorderRadius _groupRadius({required bool first, required bool last}) {
    const outer = Radius.circular(22);
    const inner = Radius.circular(6);
    return BorderRadius.vertical(
      top: first ? outer : inner,
      bottom: last ? outer : inner,
    );
  }

  Widget _buildSectionHeader(_WorkshopCategory category, BorderRadius radius) {
    final tokens = AppThemeTokens.of(context);
    final typography = Theme.of(context).textTheme;
    return _panel(
      context,
      radius: radius,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: tokens.surface.withValues(alpha: .92),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(category.icon, size: 19, color: tokens.textPrimary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  category.label,
                  style: typography.titleSmall?.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  category.description,
                  style: typography.bodySmall?.copyWith(
                    fontSize: 12.5,
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSegments<T>({
    required List<T> values,
    required T selected,
    required String Function(T) label,
    IconData? Function(T)? icon,
    required Key Function(T) keyOf,
    required ValueChanged<T> onSelected,
    required BorderRadius radius,
  }) {
    return _panel(
      context,
      radius: radius,
      padding: const EdgeInsets.all(6),
      child: Row(
        children: [
          for (final (index, value) in values.indexed) ...[
            if (index > 0) const SizedBox(width: 3),
            Expanded(
              child: _choiceTile(
                key: keyOf(value),
                selected: value == selected,
                minHeight: 38,
                onTap: () => onSelected(value),
                builder: (foreground) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon?.call(value) case final data?) ...[
                      Icon(data, size: 17, color: foreground),
                      const SizedBox(width: 5),
                    ],
                    Flexible(
                      child: Text(
                        label(value),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: foreground,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSectionGroup(
      ThemeAppearance appearance, _WorkshopCategory category) {
    final showBrightness = category != _WorkshopCategory.packages;
    final showTabs = category.tabs.length > 1;
    const middle = BorderRadius.all(Radius.circular(6));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSectionHeader(category, _groupRadius(first: true, last: false)),
        if (showBrightness) ...[
          const SizedBox(height: 3),
          _buildSegments<Brightness>(
            values: const [Brightness.light, Brightness.dark],
            selected: _editor._brightness,
            label: (mode) => mode == Brightness.light ? '浅色' : '深色',
            icon: (mode) => mode == Brightness.light
                ? AppIcons.sun
                : AppIcons.moon,
            keyOf: (mode) => ValueKey('workshop-brightness-${mode.name}'),
            onSelected: _selectBrightness,
            radius: middle,
          ),
        ],
        if (showTabs) ...[
          const SizedBox(height: 3),
          _buildSegments<WorkshopTab>(
            values: category.tabs,
            selected: _activeTab,
            label: (tab) => tab.label,
            keyOf: (tab) => ValueKey('workshop-tab-${tab.name}'),
            onSelected: _selectTab,
            radius: middle,
          ),
        ],
        SizedBox(key: _editorAnchor, height: 3),
        ..._buildEditorSegments(appearance),
      ],
    );
  }

  List<Widget> _buildActiveTabSegments(ThemeAppearance appearance) {
    switch (_activeTab) {
      case WorkshopTab.colors:
        return _buildColorSegments();
      case WorkshopTab.courses:
        return _buildCourseSegments();
      case WorkshopTab.wallpapers:
        return _buildWallpaperSegments();
      case WorkshopTab.ambient:
        return _buildAmbientSegments();
      case WorkshopTab.material:
        return _buildMaterialSegments();
      case WorkshopTab.layout:
        return _buildLayoutSegments();
      case WorkshopTab.decoration:
        return _buildDecorationSegments();
      case WorkshopTab.states:
        return _buildStateSegments();
      case WorkshopTab.icons:
        return _buildIconSegments();
      case WorkshopTab.serviceIcons:
        return _buildServiceIconSegments();
      case WorkshopTab.ornaments:
        return _buildOrnamentSegments();
      case WorkshopTab.font:
        return _buildFontSegments();
      case WorkshopTab.launcherIcon:
        return _buildLauncherIconSegments();
      case WorkshopTab.widgets:
        return [
          _embedded(ThemeWorkshopWidgetPreviewPanel(appearance: appearance)),
        ];
      case WorkshopTab.packages:
        return [
          _settingRow(
            key: const ValueKey('workshop-export-button'),
            leading: _rowIcon(AppIcons.share),
            title: '导出编辑中的主题',
            subtitle: '保存为可分享、可导入的主题包',
            trailing: _rowValue(_editor._exporting ? '导出中' : '导出'),
            onTap: _editor._exporting ? null : _openExportSheet,
          ),
          _embedded(
              ThemeSection(onAppearanceChanged: _reloadCurrentAppearance)),
        ];
    }
  }

  List<Widget> _buildEditorSegments(ThemeAppearance appearance) {
    final segments = _buildActiveTabSegments(appearance);
    final theme = _expressiveEditorTheme();
    return [
      for (final (index, segment) in segments.indexed) ...[
        if (index > 0) const SizedBox(height: 3),
        _panel(
          context,
          key: index == 0
              ? ValueKey('workshop-editor-${_activeTab.name}')
              : null,
          radius:
              _groupRadius(first: false, last: index == segments.length - 1),
          child: Theme(data: theme, child: segment),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final appearance = _editor._state.buildAppearance();
    final category = _WorkshopCategory.values
        .firstWhere((item) => item.tabs.contains(_activeTab));
    final canApply = context.watch<ThemeProvider?>() != null &&
        !_editor._exporting &&
        !_editor._savingDraft &&
        !_importingEffect &&
        !_editor._loadingStartPoints &&
        _editor._editedGroups(appearance).isNotEmpty;

    return PopScope(
      canPop: !_editor._draftPending &&
          !_editor._draftSaveFailed &&
          !_editor._exporting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_finishEditing());
      },
      child: GlobalBackgroundWrapper(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: FadingAppBar(
              child: AppBar(
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            scrolledUnderElevation: 0,
            toolbarHeight: 64,
            leadingWidth: 64,
            leading: Navigator.of(context).canPop()
                ? Padding(
                    padding: const EdgeInsetsDirectional.only(start: 16),
                    child: Center(
                      child: IconButton.filledTonal(
                        tooltip:
                            MaterialLocalizations.of(context).backButtonTooltip,
                        style: IconButton.styleFrom(
                          fixedSize: const Size.square(40),
                          backgroundColor: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest
                              .withValues(alpha: .7),
                        ),
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(AppIcons.back, size: 21),
                      ),
                    ),
                  )
                : null,
            centerTitle: false,
            titleSpacing: 10,
            title: Text(
              '主题设置',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontSize: 21,
                    fontWeight: FontWeight.w500,
                    color: AppThemeTokens.of(context).textPrimary,
                  ),
            ),
            actions: [
              FilledButton(
                key: const ValueKey('workshop-apply'),
                onPressed: canApply ? () => _runPackAction('apply') : null,
                child: const Text('应用'),
              ),
              AppPopupMenuButton<String>(
                enabled: !_editor._exporting && !_editor._loadingStartPoints,
                tooltip: '主题设置选项',
                onSelected: (action) {
                  if (action == 'start') {
                    _showStartPointMenu();
                  } else {
                    Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: action == 'settings'
                          ? widget.deviceSettingsBuilder!
                          : (_) => const ThemeCreationGuideScreen(),
                    ));
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'start', child: Text('切换起点')),
                  const PopupMenuItem(value: 'guide', child: Text('制作指南')),
                  if (widget.deviceSettingsBuilder != null)
                    const PopupMenuItem(
                        value: 'settings', child: Text('设备外观偏好')),
                ],
              ),
            ],
          )),
          body: SafeArea(
            top: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1080),
                child: Column(
                  children: [
                    if (_editor._exporting ||
                        _editor._loadingStartPoints ||
                        _importingEffect)
                      LinearProgressIndicator(
                        semanticsLabel:
                            _editor._exporting ? '正在处理主题' : '正在读取主题与草稿',
                      ),
                    if (_editor._draftSaveFailed ||
                        _editor._bannerMessage != null)
                      Material(
                        color: Theme.of(context).colorScheme.errorContainer,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: Semantics(
                                  liveRegion: true,
                                  child:
                                      Text(_editor._bannerMessage ?? '草稿未保存'),
                                ),
                              ),
                              if (_editor._draftSaveFailed)
                                TextButton(
                                  key: const ValueKey('workshop-draft-retry'),
                                  onPressed: _editor._savingDraft
                                      ? null
                                      : _editor._saveDraftNow,
                                  child: const Text('重试'),
                                ),
                            ],
                          ),
                        ),
                      ),
                    Expanded(
                      child: AbsorbPointer(
                        absorbing: _editor._exporting || _importingEffect,
                        child: _editorLayout(appearance, category),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
