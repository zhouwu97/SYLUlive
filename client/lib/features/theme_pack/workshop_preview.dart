part of 'theme_workshop_screen.dart';

/// 主题设置页的分组面板：无描边、无主题卡片样式，只靠半透明底和圆角分段。
/// 主题设置页的分组面板：半透明磨砂底，壁纸能透出来；不套全局卡片材质，
/// 各面板互不重叠，共用页面背景的一次模糊采样。
Widget _panel(
  BuildContext context, {
  Key? key,
  required BorderRadius radius,
  required Widget child,
  EdgeInsetsGeometry? padding,
}) {
  return ClipRRect(
    key: key,
    borderRadius: radius,
    child: OpacitySafeBackdropFilter(
      grouped: true,
      filter: ui.ImageFilter.blur(sigmaX: 2, sigmaY: 2),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppThemeTokens.of(context).card.withValues(alpha: .4),
        ),
        child:
            padding == null ? child : Padding(padding: padding, child: child),
      ),
    ),
  );
}

class _WorkshopPreviewCard extends StatelessWidget {
  const _WorkshopPreviewCard(
      {required this.appearance,
      required this.brightness,
      required this.schemeVariant,
      required this.ratio,
      required this.thumbnail,
      required this.onOpen});
  final ThemeAppearance appearance;
  final Brightness brightness;
  final String schemeVariant;
  final double ratio;
  final Widget thumbnail;
  final VoidCallback onOpen;
  String _previewName(BuildContext context) {
    final provider = context.read<ThemeProvider?>();
    if (provider == null) return '当前外观';
    final trial = provider.trial;
    if (trial != null) return trial.manifest.name;
    final appearance = provider.persistedAppearance;
    return appearance.singleThemeName ??
        (appearance.activeGroupSources.isEmpty ? '默认外观' : '混搭外观');
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final preview = appearance.buildTheme(brightness).colorScheme;
    context.watch<ThemeProvider?>();
    final typography = Theme.of(context).textTheme;
    return _panel(
      context,
      radius: BorderRadius.circular(24),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 16, 14),
            child: Row(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: preview.onSurface,
                    borderRadius: BorderRadius.circular(26),
                  ),
                  child: Semantics(
                    button: true,
                    label: '打开全屏主题预览',
                    child: InkWell(
                      key: const ValueKey('workshop-preview-thumbnail'),
                      borderRadius: BorderRadius.circular(26),
                      onTap: onOpen,
                      child: Padding(
                        padding: const EdgeInsets.all(2.5),
                        child: SizedBox(
                          width: 76,
                          height: 76 * ratio,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(23.5),
                            child: ExcludeSemantics(
                              child: IgnorePointer(child: thumbnail),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '预览 · ${_previewName(context)}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: typography.titleSmall?.copyWith(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          height: 1.3,
                          color: tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${brightness == Brightness.light ? '浅色' : '深色'}'
                        ' · $schemeVariant',
                        style: typography.bodySmall?.copyWith(
                          fontSize: 12.5,
                          color: tokens.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          for (final color in [
                            preview.primary,
                            preview.secondaryContainer,
                            preview.tertiaryContainer,
                            preview.surfaceContainerHighest,
                          ])
                            Padding(
                              padding: const EdgeInsetsDirectional.only(end: 6),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: color,
                                  shape: BoxShape.circle,
                                ),
                                child: const SizedBox(width: 18, height: 18),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '调整下方设置，预览会实时更新 · 点按可全屏查看',
                        style: typography.bodySmall?.copyWith(
                          fontSize: 11.5,
                          color: tokens.textSecondary,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 选中态主色填充、未选中浅色底的小圆角块，分类网格和分段条共用。
}

extension _LivePreview on _ThemeWorkshopScreenState {
  Widget _sample(
    ThemeAppearance appearance, {
    ValueChanged<WorkshopFocusTarget>? onFocusTarget,
  }) =>
      ThemeWorkshopSampleStage(
        appearance: appearance,
        brightness: _editor._brightness,
        assetResolver: _resolveLocalImage,
        page: _samplePage,
        sampleState: _sampleState,
        showDialogOverlay: _showDialogOverlay,
        onFocusTarget: onFocusTarget,
      );

  /// 预览手机的高宽比跟随当前屏幕，避免缩略图比真机矮胖。
  double get _phoneRatio {
    final size = MediaQuery.sizeOf(context);
    final short = math.min(size.width, size.height);
    final long = math.max(size.width, size.height);
    return short <= 0 ? 2.0 : (long / short).clamp(1.6, 2.4);
  }

  Widget _scaledSample(ThemeAppearance appearance) => FittedBox(
        fit: BoxFit.contain,
        child: SizedBox(
          width: 360,
          height: 360 * _phoneRatio,
          child: _sample(appearance),
        ),
      );

  Future<void> _showFullscreenPreview(ThemeAppearance appearance) =>
      Navigator.of(context)
          .push<void>(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => StatefulBuilder(
            builder: (routeContext, updatePreview) => Scaffold(
              appBar: FadingAppBar(child: AppBar(title: const Text('全屏预览'))),
              body: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final page in WorkshopSamplePage.values)
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  label: Text(page.label),
                                  selected: _samplePage == page,
                                  onSelected: (_) =>
                                      updatePreview(() => _samplePage = page),
                                ),
                              ),
                          ],
                        ),
                      ),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final state in WorkshopSampleState.values)
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  label: Text(state.label),
                                  selected: _sampleState == state,
                                  onSelected: (_) =>
                                      updatePreview(() => _sampleState = state),
                                ),
                              ),
                            FilterChip(
                              label: const Text('弹窗层'),
                              selected: _showDialogOverlay,
                              onSelected: (selected) => updatePreview(
                                  () => _showDialogOverlay = selected),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (_, constraints) =>
                              constraints.maxHeight < 230
                                  ? _scaledSample(appearance)
                                  : _sample(
                                      appearance,
                                      onFocusTarget: (target) {
                                        Navigator.of(routeContext).pop();
                                        _handlePreviewFocus(target);
                                      },
                                    ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      )
          .then((_) {
        if (mounted) _redraw(() {});
      });
}
