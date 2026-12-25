import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../features/theme_pack/launcher_icon_service.dart';
import '../models/home_widget_config.dart';
import '../services/home_widget_service.dart';
import '../theme/app_palette.dart';
import '../theme/app_text_scaler.dart';
import '../theme/app_theme_tokens.dart';
import '../utils/app_feedback.dart';
import '../widgets/app_dialog.dart';
import '../widgets/campus/campus_theme.dart';
import '../widgets/settings/settings_page_scaffold.dart';
import '../widgets/settings/settings_section.dart';
import '../widgets/settings/settings_switch.dart';
import '../widgets/settings/settings_tile.dart';

class HomeWidgetSettingsScreen extends StatefulWidget {
  const HomeWidgetSettingsScreen({super.key});

  @override
  State<HomeWidgetSettingsScreen> createState() =>
      _HomeWidgetSettingsScreenState();
}

class _HomeWidgetSettingsScreenState extends State<HomeWidgetSettingsScreen>
    with WidgetsBindingObserver {
  final Map<HomeWidgetKind, HomeWidgetAppearance> _appearances = {};
  final Map<HomeWidgetKind, HomeWidgetPreviewData> _previews = {};
  HomeWidgetInstalledCounts _counts = const HomeWidgetInstalledCounts();
  final Map<HomeWidgetKind, int> _appearanceUpdateVersions = {};
  // 比页面略窄，右侧露出下一种尺寸的边，看得出可以滑。
  final _pages = PageController(viewportFraction: .935);
  HomeWidgetKind _kind = HomeWidgetKind.course;
  HomeWidgetSize _size = HomeWidgetSize.size2x2;
  bool _loading = true;

  /// 去系统设置开权限前要添加的小组件，回来后接着加。
  (HomeWidgetKind, HomeWidgetSize)? _pinAfterPermission;
  bool _syncingAll = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pages.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final pending = _pinAfterPermission;
      _pinAfterPermission = null;
      if (pending != null) _requestPin(pending.$1, pending.$2, askAgain: false);
      HomeWidgetService.getInstalledWidgetCounts().then((counts) {
        if (mounted) setState(() => _counts = counts);
      });
    }
  }

  @override
  void didChangePlatformBrightness() {
    super.didChangePlatformBrightness();
    final followsSystem = _appearances.values.any(
      (a) =>
          a.theme == HomeWidgetTheme.system ||
          a.theme == HomeWidgetTheme.appTheme,
    );
    if (followsSystem) {
      HomeWidgetService.syncAll().catchError((Object error) {
        if (mounted) {
          AppFeedback.error(_syncFailureMessage(error), context: context);
        }
      });
    }
  }

  Future<void> _load() async {
    final results = await Future.wait([
      HomeWidgetService.getAppearance(HomeWidgetKind.course),
      HomeWidgetService.getAppearance(HomeWidgetKind.exam),
      HomeWidgetService.getPreviewData(HomeWidgetKind.course),
      HomeWidgetService.getPreviewData(HomeWidgetKind.exam),
      HomeWidgetService.getInstalledWidgetCounts(),
    ]);
    if (!mounted) return;
    setState(() {
      _appearances[HomeWidgetKind.course] = results[0] as HomeWidgetAppearance;
      _appearances[HomeWidgetKind.exam] = results[1] as HomeWidgetAppearance;
      _previews[HomeWidgetKind.course] = results[2] as HomeWidgetPreviewData;
      _previews[HomeWidgetKind.exam] = results[3] as HomeWidgetPreviewData;
      _counts = results[4] as HomeWidgetInstalledCounts;
      _loading = false;
    });
  }

  Future<void> _updateAppearance(HomeWidgetAppearance next) async {
    final previous = _appearances[next.kind];
    final version = (_appearanceUpdateVersions[next.kind] ?? 0) + 1;
    _appearanceUpdateVersions[next.kind] = version;
    setState(() => _appearances[next.kind] = next);
    try {
      await HomeWidgetService.updateAppearance(next);
    } catch (error) {
      // 较早请求的失败不能回滚用户随后已经选择的新主题。
      if (!mounted || _appearanceUpdateVersions[next.kind] != version) return;
      // 原生刷新失败时偏好已保存，按实际存储回显，避免后续改字号又写回旧配色。
      final saved = await HomeWidgetService.getAppearance(next.kind);
      if (!mounted || _appearanceUpdateVersions[next.kind] != version) return;
      setState(() => _appearances[next.kind] = saved);
      final message = previous != null && previous.fontSize != next.fontSize
          ? '字号更新未完成，请重试'
          : '小组件设置更新未完成，请重试';
      AppFeedback.error(_syncFailureMessage(error, fallback: message),
          context: context);
    }
  }

  Future<void> _editTitle(HomeWidgetKind kind) async {
    final appearance = _appearances[kind]!;
    final controller = TextEditingController(
        text: appearance.title == kind.defaultTitle ? '' : appearance.title);
    final dialogTheme = CampusTheme.withBrandAccent(Theme.of(context));
    final title = await showAppDialog<String>(
      context: context,
      builder: (dialogContext) => Theme(
        data: dialogTheme,
        child: AppAlertDialog(
          title: const Text('右上角标题'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 12,
            decoration: const InputDecoration(
              hintText: '留空则不显示',
            ),
            onSubmitted: (value) => Navigator.of(dialogContext).pop(value),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(controller.text),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (title == null) return;
    await _updateAppearance(
      appearance.copyWith(
          title: title.trim().isEmpty ? kind.defaultTitle : title),
    );
  }

  Future<void> _requestPin(
    HomeWidgetKind kind,
    HomeWidgetSize size, {
    bool askAgain = true,
  }) async {
    final result = await HomeWidgetService.requestPinWidget(kind, size);
    if (!mounted) return;
    if (result.status == HomeWidgetPinStatus.permissionRequired && askAgain) {
      final open = await showAppDialog<bool>(
        context: context,
        builder: (dialogContext) => AppAlertDialog(
          title: const Text('需要“桌面快捷方式”权限'),
          content: const Text(
              '小米系统默认不让 App 往桌面添加小组件。\n\n在接下来的页面点最下面的“其他权限”，把“桌面快捷方式”改成始终允许，返回后会接着添加。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('去开启'),
            ),
          ],
        ),
      );
      if (open == true) {
        _pinAfterPermission = (kind, size);
        await LauncherIconService.openShortcutPermissionSettings();
      }
      return;
    }
    final message = switch (result.status) {
      HomeWidgetPinStatus.requested => '已向桌面发送添加请求。没看到的话，请长按桌面，从“小组件”里添加。',
      HomeWidgetPinStatus.unsupported =>
        result.message ?? '当前桌面不支持应用内添加，请长按桌面进入“小组件”添加。',
      HomeWidgetPinStatus.permissionRequired =>
        '“桌面快捷方式”还没允许，也可以长按桌面，从“小组件”里添加。',
      HomeWidgetPinStatus.rejected => '桌面未接受添加请求，请长按桌面手动添加。',
      HomeWidgetPinStatus.failed =>
        result.message == null ? '添加请求失败，请稍后重试。' : '添加请求失败：${result.message}',
    };
    AppFeedback.info(message, context: context);
  }

  Future<void> _syncAll() async {
    if (_syncingAll) return;
    setState(() => _syncingAll = true);
    try {
      await HomeWidgetService.syncAll();
      await _load();
      if (mounted) AppFeedback.success('全部桌面小组件已同步', context: context);
    } catch (error) {
      if (mounted) {
        AppFeedback.error(_syncFailureMessage(error), context: context);
      }
    } finally {
      if (mounted) setState(() => _syncingAll = false);
    }
  }

  String _syncFailureMessage(Object error,
          {String fallback = '小组件同步失败，请检查状态后重试'}) =>
      error is PlatformException && error.code == 'WIDGET_APP_GROUP_UNAVAILABLE'
          ? error.message ?? fallback
          : fallback;

  @override
  Widget build(BuildContext context) {
    return SettingsPageScaffold(
      title: '桌面小组件',
      titleWidget: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final kind in HomeWidgetKind.values)
            _UnderlineOption(
              label: kind == HomeWidgetKind.course ? '课表' : '考试',
              fontSize: 17,
              minHeight: 48,
              padding: 18,
              selected: _kind == kind,
              onTap: () => setState(() => _kind = kind),
            ),
        ],
      ),
      children: _loading
          ? const [
              Padding(
                padding: EdgeInsets.only(top: 120),
                child: Center(child: CircularProgressIndicator()),
              ),
            ]
          : [
              _buildPreview(),
              const SizedBox(height: 20),
              _buildSwatches(),
              const SizedBox(height: 14),
              _buildOptions(),
              FilledButton(
                style: FilledButton.styleFrom(
                  fixedSize: const Size.fromHeight(52),
                  maximumSize: const Size.fromHeight(52),
                  shape: RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.circular(AppShape.of(context).lg),
                  ),
                ),
                onPressed: () => _requestPin(_kind, _size),
                child: const Text('添加到桌面',
                    style:
                        TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              ),
              const SizedBox(height: 12),
              _buildSync(),
            ],
    );
  }

  void _showSize(HomeWidgetSize size) => _pages.animateToPage(
        size.index,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );

  Widget _buildPreview() {
    final tokens = AppThemeTokens.of(context);
    final appearance = _appearances[_kind]!;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final count = _counts.countFor(_kind, _size);
    return Column(
      children: [
        // 透出壁纸时垫一块纯色当作壁纸，半透明才看得出来。
        AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          height: 222,
          decoration: BoxDecoration(
            color: (dark ? const Color(0xFF3F5A6C) : const Color(0xFF8FB0C6))
                .withValues(alpha: appearance.frostedGlass ? 1 : 0),
            borderRadius: BorderRadius.circular(28),
          ),
          child: PageView(
            controller: _pages,
            clipBehavior: appearance.frostedGlass ? Clip.hardEdge : Clip.none,
            onPageChanged: (page) =>
                setState(() => _size = HomeWidgetSize.values[page]),
            children: [
              for (final size in HomeWidgetSize.values)
                Center(
                  child: SizedBox(
                    height: 188,
                    child: _HomeWidgetPreview(
                      kind: _kind,
                      size: size,
                      appearance: appearance,
                      data: _previews[_kind]!,
                    ),
                  ),
                ),
            ],
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final size in HomeWidgetSize.values)
              Semantics(
                button: true,
                selected: _size == size,
                label: size.label,
                child: GestureDetector(
                  key: ValueKey(size),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _showSize(size),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 13),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: _size == size ? 16 : 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: _size == size
                            ? tokens.textPrimary
                            : tokens.textTertiary.withValues(alpha: .5),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        Text(
          count > 0 ? '${_size.label} · 桌面上已有 $count 个' : _size.label,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: tokens.textSecondary,
          ),
        ),
      ],
    );
  }

  Widget _buildSwatches() {
    final tokens = AppThemeTokens.of(context);
    final current = _appearances[_kind]!;
    Color solid(HomeWidgetTheme theme) => HomeWidgetThemePalette.resolve(theme,
            systemBrightness: Brightness.light)
        .background;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (final theme in HomeWidgetTheme.values)
          Semantics(
            button: true,
            selected: current.theme == theme,
            label: theme.label,
            excludeSemantics: true,
            child: GestureDetector(
              key: ValueKey(theme),
              behavior: HitTestBehavior.opaque,
              onTap: () => _updateAppearance(
                  _appearances[_kind]!.copyWith(theme: theme)),
              child: SizedBox(
                width: 52,
                child: Column(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          width: 2,
                          color: current.theme == theme
                              ? tokens.textPrimary
                              : Colors.transparent,
                        ),
                      ),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: tokens.divider),
                          color: switch (theme) {
                            HomeWidgetTheme.system => null,
                            HomeWidgetTheme.appTheme => tokens.primary,
                            // 实际底色接近白色，色点加深才分得清。
                            HomeWidgetTheme.campusBlue =>
                              const Color(0xFFBFD9FA),
                            _ => solid(theme),
                          },
                          gradient: theme == HomeWidgetTheme.system
                              ? LinearGradient(
                                  stops: const [.5, .5],
                                  colors: [
                                    solid(HomeWidgetTheme.light),
                                    solid(HomeWidgetTheme.dark),
                                  ],
                                )
                              : null,
                        ),
                      ),
                    ),
                    SizedBox(
                      height: 24,
                      child: OverflowBox(
                        maxWidth: 140,
                        child: Text(
                          current.theme == theme ? theme.label : '',
                          maxLines: 1,
                          style: TextStyle(
                              fontSize: 13, color: tokens.textSecondary),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildOptions() {
    final appearance = _appearances[_kind]!;
    return SettingsSection(
      children: [
        SettingsTile(
          title: '字号',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final fontSize in HomeWidgetFontSize.values)
                _UnderlineOption(
                  key: ValueKey(fontSize),
                  label: fontSize.label,
                  fontSize: 13.0 + fontSize.index * 2,
                  minHeight: 44,
                  padding: 9,
                  selected: appearance.fontSize == fontSize,
                  onTap: () => _updateAppearance(
                      _appearances[_kind]!.copyWith(fontSize: fontSize)),
                ),
            ],
          ),
        ),
        MergeSemantics(
          child: SettingsTile(
            title: '透出壁纸',
            trailing: SettingsSwitch(
              value: appearance.frostedGlass,
              onChanged: (value) => _updateAppearance(
                  _appearances[_kind]!.copyWith(frostedGlass: value)),
            ),
          ),
        ),
        SettingsTile(
          title: '右上角标题',
          value:
              appearance.title == _kind.defaultTitle ? '不显示' : appearance.title,
          onTap: () => _editTitle(_kind),
        ),
      ],
    );
  }

  Widget _buildSync() {
    final status = HomeWidgetService.syncStatus;
    final hint = status.stage != HomeWidgetSyncStage.failed
        ? '桌面内容没更新？'
        : status.errorCode == 'WIDGET_APP_GROUP_UNAVAILABLE'
            ? status.errorMessage ?? '小组件共享存储不可用'
            : '上次没有同步成功';
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          hint,
          textAlign: TextAlign.center,
          style: TextStyle(
              fontSize: 13, color: AppThemeTokens.of(context).textSecondary),
        ),
        TextButton(
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            minimumSize: const Size(48, 44),
          ),
          onPressed: _syncingAll ? null : _syncAll,
          child: Text(_syncingAll ? '正在同步…' : '立即同步',
              style:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }
}

/// 文字选项，选中时加粗并在下方画一条短线。
class _UnderlineOption extends StatelessWidget {
  const _UnderlineOption({
    super.key,
    required this.label,
    required this.fontSize,
    required this.minHeight,
    required this.padding,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final double fontSize;
  final double minHeight;
  final double padding;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: padding),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(height: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: fontSize,
                    height: 1.3,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                    color: selected ? tokens.textPrimary : tokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 3),
                Container(
                  width: 16,
                  height: 3,
                  decoration: BoxDecoration(
                    color: selected ? tokens.textPrimary : null,
                    borderRadius: BorderRadius.circular(1.5),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeWidgetPreview extends StatelessWidget {
  const _HomeWidgetPreview({
    required this.kind,
    required this.size,
    required this.appearance,
    required this.data,
  });

  final HomeWidgetKind kind;
  final HomeWidgetSize size;
  final HomeWidgetAppearance appearance;
  final HomeWidgetPreviewData data;

  @override
  Widget build(BuildContext context) {
    final palette = HomeWidgetThemePalette.resolve(
      appearance.theme,
      systemBrightness: Theme.of(context).brightness,
      frostedGlass: appearance.frostedGlass,
    );
    final type = HomeWidgetTypography.resolve(appearance.fontSize);
    final wide = size == HomeWidgetSize.size4x2;
    final items =
        data.items.where((item) => item.badge != '已结束').toList(growable: false);
    final textScaler = MediaQuery.textScalerOf(context);

    return MediaQuery(
      // 桌面组件使用系统 sp，预览不应再叠加 App 内字号倍率。
      data: MediaQuery.of(context).copyWith(
        textScaler:
            textScaler is AppTextScaler ? textScaler.systemScaler : textScaler,
      ),
      child: FittedBox(
        child: Container(
          width: wide ? 352 : 168,
          height: 168,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: palette.background,
            borderRadius: BorderRadius.circular(22),
            boxShadow: appearance.frostedGlass
                ? null
                : const [
                    BoxShadow(
                      color: Color(0x1A1B2A3D),
                      blurRadius: 24,
                      offset: Offset(0, 8),
                    ),
                  ],
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 128, child: _hero(items, palette, type, wide)),
              if (wide && (items.isNotEmpty || _resting || data.over)) ...[
                Container(
                  width: .5,
                  margin: const EdgeInsets.symmetric(horizontal: 14),
                  color: palette.border,
                ),
                Expanded(flex: 163, child: _aside(items, palette, type)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  bool get _course => kind == HomeWidgetKind.course;

  /// 今天没课，但后面还有课或考试。
  bool get _resting => _course && data.items.isEmpty && data.next.isNotEmpty;

  bool get _extraLarge => appearance.fontSize == HomeWidgetFontSize.extraLarge;

  /// 左侧最近一项。放不下时整体缩小，与原生小组件一致。
  Widget _hero(List<HomeWidgetPreviewItem> items,
      HomeWidgetThemePalette palette, HomeWidgetTypography type, bool wide) {
    if (_course && data.over && data.next.isEmpty) {
      return _today(palette, type, wide);
    }
    final item = items.firstOrNull;
    final label = _text(
      item == null
          ? (_course && data.subtitle.isNotEmpty ? data.subtitle : '考试')
          : (_course ? '下一节' : '最近考试'),
      type.label,
      palette.secondaryText,
      weight: FontWeight.w500,
    );
    final header = Row(
      children: [
        _bar(item == null ? palette.mutedText : _color(item, palette), 12),
        const SizedBox(width: 6),
        if (appearance.title == kind.defaultTitle)
          Expanded(child: label)
        else ...[
          Flexible(flex: 3, child: label),
          const SizedBox(width: 8),
          Expanded(
            child: _text(appearance.title, type.label, palette.mutedText,
                align: TextAlign.end),
          ),
        ],
      ],
    );
    if (_resting) return _rest(header, palette, type, wide);
    if (item == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          const Spacer(),
          _text(_course ? '还没有课表' : '近期没考试', type.name, palette.primaryText,
              weight: FontWeight.w700),
          const Spacer(),
        ],
      );
    }

    final longName = item.title.length > 6;
    final days = item.badge.endsWith('天后')
        ? item.badge.substring(0, item.badge.length - 2)
        : null;
    final next = items.elementAtOrNull(1);
    // 超大字号下日期和时间一行放不下，时间与教室合成一行。
    final split =
        !_course && _extraLarge ? item.primaryDetail.lastIndexOf(' ') : -1;
    final showFooter = _course && (wide || !_extraLarge);
    return LayoutBuilder(
      builder: (context, constraints) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: constraints.maxWidth,
            maxWidth: constraints.maxWidth,
            minHeight: constraints.maxHeight,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  header,
                  if (!_course && item.badge.isNotEmpty)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        _text(
                            days ?? item.badge,
                            days == null ? type.count * .75 : type.count,
                            palette.accent,
                            weight: FontWeight.w700),
                        const SizedBox(width: 6),
                        _text(days == null ? '' : '天后', type.body,
                            palette.secondaryText,
                            weight: FontWeight.w500),
                      ],
                    )
                  else
                    const SizedBox(height: 8),
                  _text(
                    item.title,
                    longName
                        ? type.longName
                        : (_course ? type.name : type.examName),
                    palette.primaryText,
                    weight: FontWeight.w700,
                    maxLines: wide && _course ? 2 : 1,
                  ),
                  const SizedBox(height: 4),
                  if (_course)
                    _text(item.secondaryDetail, type.line1, palette.primaryText,
                        weight: FontWeight.w500),
                  _text(
                      split < 0
                          ? item.primaryDetail.replaceFirst('-', ' - ')
                          : item.primaryDetail.substring(0, split),
                      type.body,
                      palette.secondaryText),
                  if (!_course)
                    _text(
                        split < 0
                            ? item.secondaryDetail
                            : '${item.primaryDetail.substring(split + 1)} '
                                '${item.secondaryDetail}',
                        type.body,
                        palette.secondaryText),
                ],
              ),
              if (showFooter && wide)
                _text(data.subtitle, type.label, palette.mutedText)
              else if (showFooter)
                Container(
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.only(top: 8),
                  decoration: BoxDecoration(
                    border: Border(
                        top: BorderSide(color: palette.border, width: .5)),
                  ),
                  child: next == null
                      ? _text(data.subtitle, type.rowDetail, palette.mutedText)
                      : Row(
                          children: [
                            _bar(_color(next, palette), 6, width: 6),
                            const SizedBox(width: 6),
                            Expanded(
                              child: _text(next.title, type.rowDetail,
                                  palette.secondaryText),
                            ),
                            const SizedBox(width: 6),
                            _text(next.primaryDetail.split('-').first,
                                type.rowDetail, palette.secondaryText),
                          ],
                        ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 今天没课：先说没课，2×2 再在底部列出下一次的课或考试。
  Widget _rest(Widget header, HomeWidgetThemePalette palette,
      HomeWidgetTypography type, bool wide) {
    final next = data.next.first;
    final hint = !data.over
        ? (data.nextLabel.contains('月')
            ? '${data.nextLabel}上课'
            : '下次上课 ${data.nextLabel}')
        : wide || next.badge.isEmpty
            ? '接下来是考试'
            : '${next.badge.replaceFirst('天后', ' 天后')}考试';
    return _fill(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          const SizedBox(height: 8),
          _text(data.over ? '课上完了' : '今天没课', (type.name * 1.1).clamp(0, 23),
              palette.primaryText,
              weight: FontWeight.w700),
          const SizedBox(height: 3),
          _text(hint, type.body, palette.secondaryText),
        ],
      ),
      wide
          ? null
          : Container(
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.only(top: 9),
              decoration: BoxDecoration(
                border:
                    Border(top: BorderSide(color: palette.border, width: .5)),
              ),
              child: Row(
                children: [
                  _bar(_color(next, palette), 30),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _text(next.title, type.body, palette.primaryText,
                            weight: FontWeight.w700),
                        _text(
                            data.over
                                ? next.primaryDetail
                                : '${next.primaryDetail.split('-').first} '
                                    '${next.secondaryDetail}',
                            type.label,
                            palette.secondaryText),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  /// 后面没有课也没有考试：放大显示几号。
  Widget _today(
      HomeWidgetThemePalette palette, HomeWidgetTypography type, bool wide) {
    final now = DateTime.now();
    final date = data.subtitle.split(' · ');
    return _fill(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _text('${now.month} 月 · ${date.first}', type.label,
              palette.secondaryText,
              weight: FontWeight.w500),
          _text('${now.day}', type.count * 1.43, palette.primaryText,
              weight: FontWeight.w700),
          if (!wide) ...[
            _text('后面没课了', type.rowName, palette.primaryText,
                weight: FontWeight.w700),
            _text('好好休息', type.body, palette.secondaryText),
          ],
        ],
      ),
      wide ? _text(date.last, type.label, palette.mutedText) : null,
    );
  }

  /// 上下两段分别贴顶和贴底，放不下时整体缩小。
  Widget _fill(Widget top, Widget? bottom) => LayoutBuilder(
        builder: (context, constraints) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: constraints.maxWidth,
              maxWidth: constraints.maxWidth,
              minHeight: constraints.maxHeight,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [top, if (bottom != null) bottom],
            ),
          ),
        ),
      );

  /// 4×2 右侧的后面两项。
  Widget _aside(List<HomeWidgetPreviewItem> items,
      HomeWidgetThemePalette palette, HomeWidgetTypography type) {
    if (_course && data.over && data.next.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _text('后面没课了', type.name, palette.primaryText,
              weight: FontWeight.w700),
          const SizedBox(height: 4),
          _text('好好休息', type.body, palette.secondaryText),
        ],
      );
    }
    final rest = _resting ? data.next : items.skip(1).toList();
    return LayoutBuilder(
      builder: (context, constraints) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: constraints.maxWidth,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _text(
                _resting
                    ? (data.over
                        ? '最近考试'
                        : '${data.nextLabel} · ${rest.length} 节课')
                    : _course
                        ? (rest.isEmpty ? '后面没有课了' : '今天还有 ${rest.length} 节')
                        : (rest.isEmpty ? '之后没有考试' : '之后'),
                type.label,
                palette.secondaryText,
                weight: FontWeight.w500,
              ),
              for (final item in rest.take(2))
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: _row(item, palette, type, single: rest.length == 1),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(HomeWidgetPreviewItem item, HomeWidgetThemePalette palette,
      HomeWidgetTypography type,
      {required bool single}) {
    final course = _course && !data.over;
    // 只有一项时右侧很空，名字和地点可以占两行。
    final maxLines = single ? 2 : 1;
    final time = item.primaryDetail.split('-');
    return IntrinsicHeight(
      child: Row(
        children: [
          _bar(_color(item, palette), double.infinity),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _text(
                          item.title, type.rowName, palette.primaryText,
                          weight: FontWeight.w700, maxLines: maxLines),
                    ),
                    const SizedBox(width: 6),
                    _text(
                      course ? time.first : item.badge,
                      type.rowName * .93,
                      course ? palette.primaryText : palette.accent,
                      weight: FontWeight.w500,
                    ),
                  ],
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _text(
                        course
                            ? item.secondaryDetail
                            : [
                                item.primaryDetail,
                                if (single || !_extraLarge) item.secondaryDetail
                              ]
                                .where((value) => value.isNotEmpty)
                                .join(single ? '\n' : ' · '),
                        type.rowDetail,
                        palette.secondaryText,
                        maxLines: maxLines,
                      ),
                    ),
                    if (course) ...[
                      const SizedBox(width: 6),
                      _text(time.last, type.rowDetail, palette.mutedText),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Color _color(HomeWidgetPreviewItem item, HomeWidgetThemePalette palette) {
    final rgb = int.tryParse(item.color.replaceFirst('#', ''), radix: 16);
    return _course && !data.over && rgb != null
        ? Color(0xFF000000 | rgb)
        : palette.accent;
  }

  Widget _bar(Color color, double height, {double width = 4}) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(width / 2),
        ),
      );

  Widget _text(String value, double size, Color color,
          {FontWeight? weight, TextAlign? align, int maxLines = 1}) =>
      Text(
        value,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        textAlign: align,
        style: TextStyle(
            color: color, fontSize: size, height: 1.25, fontWeight: weight),
      );
}
