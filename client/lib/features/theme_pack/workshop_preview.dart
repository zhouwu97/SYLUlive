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

extension _LivePreview on _ThemeWorkshopScreenState {
  Widget _editorLayout(
          ThemeAppearance appearance, _WorkshopCategory category) =>
      LayoutBuilder(builder: (context, size) {
        final wide = size.maxWidth >= 760;
        final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
        final compact =
            !wide && (_previewCollapsed || keyboard || size.maxHeight < 370);
        final h =
            wide ? size.maxHeight - 68 : math.min(204.0, size.maxHeight * .29);
        final header = Row(children: [
          Expanded(
            child: TextButton.icon(
              style: TextButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(horizontal: 4)),
              onPressed: () => _showFullscreenPreview(appearance),
              icon: const Icon(Icons.fullscreen_rounded),
              label: Semantics(
                  liveRegion: _editor._justApplied,
                  child: Text(
                      _editor._justApplied ? '主题已应用' : '${_samplePage.label}预览',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis)),
            ),
          ),
          IconButton(
            tooltip: '撤销上一次编辑',
            onPressed: _editor._undo == null
                ? null
                : () {
                    _editor.undo();
                    _seedHexController.text = _editor._currentVariant.seedColor;
                    _ensureFontLoadedIfAny();
                  },
            icon: const Icon(Icons.undo_rounded, size: 20),
          ),
          if (_editor._state.effects.isNotEmpty)
            _playButton(() => _redraw(() {
                  _atlasFrame = null;
                  _previewPaused = !_previewPaused;
                })),
          if (!wide)
            IconButton(
              tooltip: compact ? '展开预览' : '收起预览',
              onPressed: () => _redraw(() => _previewCollapsed = !compact),
              icon: Icon(compact ? Icons.expand_more : Icons.expand_less),
            ),
        ]);
        final preview = Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (!compact && h > 0)
              SizedBox(
                height: h,
                width: double.infinity,
                child: Semantics(
                  button: true,
                  label: '打开全屏主题预览',
                  child: GestureDetector(
                    key: const ValueKey('workshop-preview-thumbnail'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _showFullscreenPreview(appearance),
                    child: IgnorePointer(
                        child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: wide
                          ? _scaledSample(appearance)
                          : FittedBox(
                              fit: BoxFit.cover,
                              alignment: Alignment.topCenter,
                              child: SizedBox(
                                  width: 360,
                                  height:
                                      _sampleState == WorkshopSampleState.normal
                                          ? 360 * _phoneRatio
                                          : 420,
                                  child: _sample(appearance)),
                            ),
                    )),
                  ),
                ),
              ),
            if (size.maxHeight >= 100) header,
          ]),
        );
        final editor = Expanded(
          child: Listener(
            onPointerDown: (_) => _editor.beginGesture(),
            onPointerUp: (_) => _editor.endGesture(),
            onPointerCancel: (_) => _editor.endGesture(),
            child: SingleChildScrollView(
              key: const ValueKey('workshop-scroll'),
              padding: const EdgeInsets.fromLTRB(14, 2, 14, 28),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildCategories(category),
                    const SizedBox(height: 10),
                    _buildSectionGroup(appearance, category),
                  ]),
            ),
          ),
        );
        if (wide) {
          return Row(children: [
            SizedBox(width: size.maxWidth * .42, child: preview),
            editor,
          ]);
        }
        return Column(children: [preview, editor]);
      });

  Widget _playButton(VoidCallback toggle) => IconButton(
        tooltip: MediaQuery.disableAnimationsOf(context)
            ? '系统已减少动态效果'
            : _previewPaused
                ? '播放预览'
                : '暂停预览',
        onPressed: MediaQuery.disableAnimationsOf(context) ? null : toggle,
        icon: Icon(
            _previewPaused ? Icons.play_arrow_rounded : Icons.pause_rounded),
      );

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
        playback: _previewPlayback,
        paused: _previewPaused,
        frameMs: _activeTab == WorkshopTab.states && _atlasFrame != null
            ? (_atlasFrame! * 1000 / 12).ceil()
            : null,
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
              appBar: FadingAppBar(
                  child: AppBar(
                title: const Text('全屏预览'),
                actions: [
                  if (_editor._state.effects.isNotEmpty)
                    _playButton(() => updatePreview(() {
                          _atlasFrame = null;
                          _previewPaused = !_previewPaused;
                        })),
                  if (_editor._state.effects.isNotEmpty)
                    AppPopupMenuButton<ThemePlayback>(
                      tooltip: '预览动效档位',
                      onSelected: (level) =>
                          updatePreview(() => _previewPlayback = level),
                      itemBuilder: (_) => [
                        for (final level in ThemePlayback.values)
                          PopupMenuItem(
                              value: level,
                              child: Text(
                                  '${level == _previewPlayback ? '✓ ' : ''}${level.label}')),
                      ],
                    ),
                ],
              )),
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
