part of 'theme_workshop_screen.dart';

extension _WorkshopEffects on _ThemeWorkshopScreenState {
  static const _ambients = {
    'none': '静止',
    'leaves': '落叶',
    'snow': '飘雪',
    'fireflies': '萤火',
    'glow': '光斑',
  };
  static const _pages = {
    'home': '首页',
    'market': '集市',
    'campus': '校园',
    'me': '我',
    'schedule': '课表',
    'secondary': '二级页',
  };
  static const _art = {
    'loading': '加载动画',
    'empty': '空态插画',
    'emptyFrames': '空态动画',
    'error': '失败插画',
    'errorFrames': '失败动画',
  };

  void _selectTab(WorkshopTab tab) {
    _redraw(() {
      _activeTab = tab;
      _sampleState = WorkshopSampleState.normal;
      _atlasFrame = null;
      _showDialogOverlay = false;
      _samplePage = switch (tab) {
        WorkshopTab.layout ||
        WorkshopTab.decoration =>
          WorkshopSamplePage.values.byName(_headerSlot),
        WorkshopTab.courses => WorkshopSamplePage.schedule,
        WorkshopTab.states => WorkshopSamplePage.market,
        WorkshopTab.serviceIcons => WorkshopSamplePage.campus,
        WorkshopTab.ornaments => _ornamentSlot.startsWith('campus')
            ? WorkshopSamplePage.campus
            : WorkshopSamplePage.home,
        _ => WorkshopSamplePage.home,
      };
      if (tab == WorkshopTab.states) _selectState(_stateSlot);
      if (tab == WorkshopTab.ambient) {
        final pages =
            _editor._currentVariant.wallpapers['ambient']?['pages'] as List?;
        if (pages != null) _selectAmbientPage(pages.first as String);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final anchor = _editorAnchor.currentContext;
      if (anchor != null && _activeTab == tab) {
        Scrollable.ensureVisible(anchor, alignment: .32);
      }
    });
  }

  void _selectAmbientPage(String page) {
    _samplePage = page == 'secondary'
        ? WorkshopSamplePage.settings
        : WorkshopSamplePage.values.byName(page);
  }

  List<Widget> _buildAmbientSegments() {
    final walls = _editor._currentVariant.wallpapers;
    final effect = walls['ambient'];
    final type = effect?['type'] as String? ?? 'none';
    final period = effect?['periodMs'] as int? ?? 5000;
    final count = effect?['count'] as int? ?? 12;
    final pages = List<String>.from(effect?['pages'] as List? ?? ['home']);
    void apply(String value) {
      _editor._mutate(() {
        if (value == 'none') {
          walls.remove('ambient');
          return;
        }
        walls['ambient'] = {
          'type': value,
          'count': count,
          'periodMs': period,
          'pages': pages,
        };
      });
    }

    return [
      _choiceGrid<String>(
        title: '动态背景',
        columns: 3,
        values: _ambients.keys.toList(),
        selected: type,
        label: (key) => _ambients[key]!,
        keyOf: (key) => ValueKey('ambient-$key'),
        onSelected: (key) {
          if (type != key) apply(key);
        },
      ),
      if (effect != null) ...[
        _embedded(
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('显示页面', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 4, children: [
            for (final item in _pages.entries)
              FilterChip(
                key: ValueKey('ambient-page-${item.key}'),
                label: Text(item.value),
                selected: pages.contains(item.key),
                onSelected: (selected) {
                  if (selected) {
                    pages.add(item.key);
                  } else {
                    pages.remove(item.key);
                  }
                  if (pages.isNotEmpty) _selectAmbientPage(pages.last);
                  apply(pages.isEmpty ? 'none' : type);
                },
              ),
          ]),
          const SizedBox(height: 6),
          Text('只在所选页面的底层绘制，正文和控件保持清晰。',
              style: Theme.of(context).textTheme.bodySmall),
        ])),
        _sliderRow(
          icon: Icons.scatter_plot_outlined,
          title: '数量',
          value: '$count 个',
          slider: Slider(
              value: count.toDouble(),
              min: 3,
              max: 24,
              divisions: 21,
              onChanged: (value) => _editor._mutate(() =>
                  walls['ambient'] = {...effect, 'count': value.round()})),
        ),
        _sliderRow(
          icon: Icons.timelapse_rounded,
          title: '周期',
          value: '${(period / 1000).toStringAsFixed(1)} 秒',
          slider: Slider(
              value: period.toDouble(),
              min: 2000,
              max: 8000,
              divisions: 60,
              onChanged: (value) => _editor._mutate(() =>
                  walls['ambient'] = {...effect, 'periodMs': value.round()})),
        ),
        _settingRow(
          leading: _rowIcon(Icons.restart_alt_rounded),
          title: '恢复默认参数',
          onTap: () => _editor._mutate(() =>
              walls['ambient'] = {...effect, 'count': 12, 'periodMs': 5000}),
        ),
      ] else
        _embedded(const Text('选择一种效果，搭配照片、纯色或渐变背景。课表和二级页默认静止。')),
      _copyEffect(true),
    ];
  }

  Widget _copyEffect(bool ambient) {
    final other = _editor._brightness == Brightness.light
        ? Brightness.dark
        : Brightness.light;
    return _settingRow(
      leading: _rowIcon(Icons.copy_rounded),
      title: '复制到${other == Brightness.light ? '浅色' : '深色'}',
      subtitle: ambient ? '仅复制动态背景和显示页面' : '仅复制当前状态的素材',
      onTap: () => _editor._mutate(() {
        final target = _editor._state.variant(other);
        final copy = _editor._currentVariant.copy();
        if (ambient) {
          target.wallpapers['ambient'] = copy.wallpapers['ambient'];
        } else {
          _setArt(target, _stateSlot,
              copy.decorations['illustrations']?[_stateSlot] as String?);
        }
      }),
    );
  }

  void _selectState(String slot) {
    _stateSlot = slot;
    _atlasFrame = null;
    _sampleState = slot == 'loading'
        ? WorkshopSampleState.loading
        : slot.startsWith('empty')
            ? WorkshopSampleState.empty
            : WorkshopSampleState.error;
  }

  void _setArt(WorkshopVariantDraft variant, String slot, String? file) {
    final art = {...?variant.decorations['illustrations']};
    if (file == null) {
      art.remove(slot);
    } else {
      art[slot] = file;
    }
    variant.decorations['illustrations'] = art.isEmpty ? null : art;
  }

  Future<void> _pickStateArt({bool convert = false}) async {
    final slot = _stateSlot;
    final draft = _editor._state;
    final variant = _editor._currentVariant;
    final atlas = ThemeManifest.atlasSlots.contains(slot);
    _redraw(() => _importingEffect = true);
    try {
      final raw = await _pickRawFile('art_$slot',
          allowedExtensions:
              convert ? const ['gif', 'webp'] : const ['png', 'webp']);
      if (raw == null || !mounted) return;
      final base = 'art_${ThemeWorkshopStateData.newUuid()}';
      final String saved;
      if (convert) {
        final png = await ThemeAtlasImporter.convert(File(raw));
        saved = await _editor._draftStore
            .writeAssetBytes(draft.draftId, '$base.png', png);
      } else {
        await ThemePackCodec.validateLocalImageFile(raw,
            atlas ? ThemeAssetKind.stateAtlas : ThemeAssetKind.illustration);
        saved = await _editor._draftStore.copyAssetIntoDraft(
            draft.draftId, raw, '$base${path.extension(raw)}');
      }
      if (!mounted ||
          draft != _editor._state ||
          variant != _editor._currentVariant ||
          slot != _stateSlot) {
        return;
      }
      _atlasFrame = null;
      _editor._mutate(() => _setArt(variant, slot, saved));
    } catch (error) {
      if (mounted) {
        _redraw(() => _editor._bannerMessage =
            error is ThemePackError ? error.message : '素材无法读取，请检查文件或可用空间后重试。');
      }
    } finally {
      if (mounted) _redraw(() => _importingEffect = false);
    }
  }

  List<Widget> _buildStateSegments() {
    final variant = _editor._currentVariant;
    final file = variant.decorations['illustrations']?[_stateSlot] as String?;
    final animated = ThemeManifest.atlasSlots.contains(_stateSlot);
    return [
      _choiceGrid<String>(
        values: _art.keys.toList(),
        selected: _stateSlot,
        label: (key) => _art[key]!,
        columns: 2,
        keyOf: (key) => ValueKey('workshop-art-$key'),
        onSelected: (key) => _redraw(() => _selectState(key)),
      ),
      if (file != null)
        _embedded(Column(children: [
          SizedBox(
              height: 112,
              child: animated
                  ? ThemeMotionScene(
                      playback: _previewPlayback,
                      paused: _previewPaused,
                      child: ThemeAtlas(
                          image: FileImage(File(file)),
                          frame: _atlasFrame,
                          fallback: const Center(child: Text('静态模式下可逐帧查看'))))
                  : Image.file(File(file),
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) =>
                          const Center(child: Text('请重新选择插画')))),
          if (animated)
            Row(children: [
              IconButton(
                tooltip: _atlasFrame == null ? '逐帧查看' : '循环播放',
                icon: Icon(_atlasFrame == null
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded),
                onPressed: () => _redraw(() {
                  _atlasFrame = _atlasFrame == null ? 0 : null;
                  _previewPaused = false;
                }),
              ),
              Expanded(
                  child: Slider(
                      value: (_atlasFrame ?? 0).toDouble(),
                      max: 23,
                      divisions: 23,
                      onChanged: (value) =>
                          _redraw(() => _atlasFrame = value.round()))),
              Text(_atlasFrame == null ? '24 帧' : '${_atlasFrame! + 1}/24'),
            ]),
        ])),
      _settingRow(
        key: const ValueKey('workshop-pick-art'),
        leading: _rowIcon(Icons.collections_outlined),
        title: '${file == null ? '选择' : '更换'}${animated ? '分镜图' : '插画'}',
        subtitle: animated
            ? '4 列 × 6 行，1024 × 744，静态 PNG 或 WebP，最多 1 MiB'
            : '透明 PNG 或 WebP，长边不超过 1024，最多 1 MiB',
        onTap: () => _pickStateArt(),
      ),
      if (animated)
        _settingRow(
          leading: _rowIcon(Icons.gif_box_outlined),
          title: '从动图生成分镜',
          subtitle: '在本机把 GIF 或动态 WebP 转为 24 帧，等比保留完整画面',
          onTap: () => _pickStateArt(convert: true),
        ),
      if (file != null) ...[
        _copyEffect(false),
        _settingRow(
          leading: _rowIcon(Icons.remove_circle_outline_rounded),
          title: '移除${_art[_stateSlot]}',
          onTap: () =>
              _editor._mutate(() => _setArt(variant, _stateSlot, null)),
        ),
      ],
    ];
  }
}
