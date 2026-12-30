part of 'theme_workshop_screen.dart';

extension _BackgroundEditor on _ThemeWorkshopScreenState {
  Future<void> _pickWallpaper({required bool landscape}) async {
    final draft = _editor._state;
    final v = _editor._currentVariant;
    final slot = _wallpaperSlot;
    final brightness = _editor._brightness;
    try {
      final raw = await _pickRawFile(
        'wallpaper_${slot}_${landscape ? 'landscape' : 'portrait'}',
        allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp'],
      );
      if (raw == null || !mounted) return;
      await ThemePackCodec.validateLocalImageFile(
        raw,
        ThemeAssetKind.wallpaper,
      );
      final copied = await _editor._draftStore.copyAssetIntoDraft(
        draft.draftId,
        raw,
        'wallpaper_${ThemeWorkshopStateData.newUuid()}${path.extension(raw)}',
      );
      if (!mounted || !identical(draft, _editor._state)) return;
      _editor._mutate(() {
        final current = Map<String, dynamic>.from(
          v.wallpapers[slot] ??
              {
                'portrait': copied,
                'fit': 'cover',
                'focalX': 0.5,
                'focalY': 0.5,
                'blur': 0.0,
                'scrim': brightness == Brightness.dark ? 0.35 : 0.0,
              },
        );
        current[landscape ? 'landscape' : 'portrait'] = copied;
        v.wallpapers[slot] = current;
      });
    } on ThemePackError catch (e) {
      if (mounted) _redraw(() => _editor._bannerMessage = e.message);
    }
  }

  List<Widget> _buildWallpaperSegments() {
    final v = _editor._currentVariant;
    final slotData = v.wallpapers[_wallpaperSlot];
    const slots = {
      'global': '全局',
      'home': '首页',
      'schedule': '课表',
      'me': '我的',
      'secondary': '二级页',
    };
    return [
      _choiceGrid<String>(
        title: '壁纸位置',
        values: slots.keys.toList(),
        selected: _wallpaperSlot,
        label: (slot) => slots[slot]!,
        keyOf: (slot) => ValueKey('workshop-wallpaper-slot-$slot'),
        onSelected: (slot) => _redraw(() {
          _wallpaperSlot = slot;
          _samplePage = switch (slot) {
            'schedule' => WorkshopSamplePage.schedule,
            'me' => WorkshopSamplePage.me,
            'secondary' => WorkshopSamplePage.settings,
            'global' => WorkshopSamplePage.market,
            _ => WorkshopSamplePage.home,
          };
          _sampleState = WorkshopSampleState.normal;
        }),
      ),
      _settingRow(
        key: const ValueKey('workshop-wallpaper-portrait'),
        leading: _rowIcon(Icons.image_outlined),
        title: '竖屏图',
        subtitle: slotData == null
            ? '未设置，选择后用于${slots[_wallpaperSlot]}页面'
            : '已设置，可调整焦点、模糊与遮罩',
        trailing: _rowValue(slotData == null ? '选择' : '更换'),
        onTap: () => _pickWallpaper(landscape: false),
      ),
      if (slotData != null) ...[
        _settingRow(
          leading: _rowIcon(Icons.stay_current_landscape),
          title: '横屏图',
          subtitle: slotData['landscape'] == null ? '可选，平板和横屏时使用' : '已设置',
          trailing: _rowValue(slotData['landscape'] == null ? '添加' : '更换'),
          onTap: () => _pickWallpaper(landscape: true),
        ),
        _settingRow(
          leading: _rowIcon(Icons.delete_outline_rounded),
          title: '清空此位置',
          subtitle: '恢复使用全局壁纸或默认背景',
          onTap: () =>
              _editor._mutate(() => v.wallpapers[_wallpaperSlot] = null),
        ),
      ],
      if (_editor._brightness == Brightness.dark)
        _settingRow(
          key: const ValueKey('workshop-copy-light-wallpapers'),
          leading: _rowIcon(Icons.copy_outlined),
          title: '复制浅色壁纸设置',
          subtitle: '深色模式沿用浅色的全部壁纸位置',
          onTap: () => _editor._mutate(() {
            _editor._state.dark.wallpapers =
                _editor._state.light.copy().wallpapers;
          }),
        ),
      if (slotData != null)
        _embedded(
          ThemeImageAdjustmentsEditor(
            settings: slotData,
            onChanged: (updated) =>
                _editor._mutate(() => v.wallpapers[_wallpaperSlot] = updated),
          ),
        ),
    ];
  }

  List<Widget> _buildMaterialSegments() {
    final v = _editor._currentVariant;
    const shapes = {'compact': '紧凑', 'standard': '标准', 'rounded': '圆润'};
    return [
      _choiceGrid<String>(
        title: '全局圆角',
        values: shapes.keys.toList(),
        selected: _editor._state.shape,
        label: (shape) => shapes[shape]!,
        onSelected: (shape) =>
            _editor._mutate(() => _editor._state.shape = shape),
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sliderRow(
            icon: Icons.opacity_rounded,
            title: '卡片不透明度',
            subtitle: '调节卡片底面的不透明程度',
            value:
                '${(v.componentOpacity.clamp(kMinCardOpacity, 1.0) * 100).round()}%',
            slider: Slider(
              value: v.componentOpacity.clamp(kMinCardOpacity, 1.0),
              min: kMinCardOpacity,
              max: 1.0,
              divisions: 12,
              onChanged: (val) => _editor._mutate(
                () => v.componentOpacity = (val * 100).round() / 100,
              ),
            ),
          ),
          _rowDivider(),
          _settingRow(
            leading: _rowIcon(Icons.blur_on_rounded),
            title: '卡片毛玻璃',
            subtitle: '模糊卡片背后的壁纸',
            trailing: _rowSwitch(v.frostedEnabled, (on) => _setFrosted(on)),
            onTap: () => _setFrosted(!v.frostedEnabled),
          ),
          if (v.frostedEnabled) ...[
            _rowDivider(),
            _sliderRow(
              icon: Icons.blur_linear_rounded,
              title: '毛玻璃强度',
              value: '${(v.frostedStrength * 100).round()}%',
              slider: Slider(
                value: v.frostedStrength.clamp(0.0, 1.0),
                min: 0.0,
                max: 1.0,
                divisions: 20,
                onChanged: (val) => _editor._mutate(
                  () => v.frostedStrength = (val * 100).round() / 100,
                ),
              ),
            ),
          ],
        ],
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _settingRow(
            leading: _rowIcon(Icons.border_style_rounded),
            title: '描边与阴影',
            subtitle: '内容卡片的描边宽度和阴影强弱',
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: ThemeCardStyleEditor(
              cardStyle: v.cardStyle,
              onChanged: (next) => _editor._mutate(() => v.cardStyle = next),
            ),
          ),
        ],
      ),
      _settingRow(
        leading: _rowIcon(Icons.restart_alt_rounded),
        title: '恢复默认材质',
        subtitle: '重置当前明暗的不透明度、毛玻璃与描边阴影',
        onTap: () => _editor._mutate(() {
          v.componentOpacity = 1.0;
          v.frostedEnabled = false;
          v.frostedStrength = 0.0;
          v.cardStyle = null;
        }),
      ),
    ];
  }

  void _setFrosted(bool on) {
    final v = _editor._currentVariant;
    _editor._mutate(() {
      v.frostedEnabled = on;
      if (on && v.frostedStrength == 0) v.frostedStrength = 0.5;
    });
  }

  static const _headerSlots = {'home': '首页', 'campus': '校园', 'me': '我的'};

  Widget _headerSlotGrid(String title) => _choiceGrid<String>(
        title: title,
        values: _headerSlots.keys.toList(),
        selected: _headerSlot,
        label: (slot) => _headerSlots[slot]!,
        keyOf: (slot) => ValueKey('workshop-header-slot-$slot'),
        onSelected: (slot) => _redraw(() {
          _headerSlot = slot;
          _samplePage = WorkshopSamplePage.values.byName(slot);
          _sampleState = WorkshopSampleState.normal;
        }),
      );

  List<Widget> _buildLayoutSegments() {
    return [
      _headerSlotGrid('页头位置'),
      _embedded(
        ThemeHeaderLayoutEditor(
          slotLabel: _headerSlots[_headerSlot]!,
          rawLayout: _editor._state.layout[_headerSlot],
          decorated: hasHeaderDecoration(
              _editor._currentVariant.decorations[_headerSlot]),
          onChanged: (next) => _editor._mutate(() {
            if (next == null) {
              _editor._state.layout.remove(_headerSlot);
            } else {
              _editor._state.layout[_headerSlot] = next;
            }
          }),
        ),
      ),
      if (_editor._state.layout.isNotEmpty)
        _settingRow(
          leading: _rowIcon(Icons.restart_alt_rounded),
          title: '重置全部页头布局',
          subtitle: '首页、校园和我的页头恢复默认模板',
          onTap: () => _editor._mutate(() => _editor._state.layout.clear()),
        ),
    ];
  }

  Future<String?> _pickDecorationAsset(ThemeAssetKind kind) async {
    try {
      final raw = await _pickRawFile(
        'deco_${_headerSlot}_${kind.name}',
        allowedExtensions: kind == ThemeAssetKind.sticker
            ? const ['png', 'webp']
            : const ['png', 'jpg', 'jpeg', 'webp'],
      );
      if (raw == null || !mounted) return null;
      await ThemePackCodec.validateLocalImageFile(raw, kind);
      return await _editor._draftStore.copyAssetIntoDraft(
        _editor._state.draftId,
        raw,
        'deco_${_editor._brightness.name}_${_headerSlot}_${DateTime.now().microsecondsSinceEpoch}${path.extension(raw)}',
      );
    } on ThemePackError catch (e) {
      if (mounted) _redraw(() => _editor._bannerMessage = e.message);
      return null;
    }
  }

  List<Widget> _buildDecorationSegments() {
    final v = _editor._currentVariant;
    return [
      _headerSlotGrid('装饰位置'),
      _embedded(
        ThemeHeaderDecorationEditor(
          key: ValueKey((_headerSlot, _editor._brightness, _editor._state)),
          slot: _headerSlot,
          slotLabel: _headerSlots[_headerSlot]!,
          layoutSpec:
              ThemeHeaderLayoutSpec.fromMap(_editor._state.layout[_headerSlot]),
          decoration: v.decorations[_headerSlot],
          assetResolver: _resolveLocalImage,
          onPickHeaderBackground: () =>
              _pickDecorationAsset(ThemeAssetKind.header),
          onPickSticker: () => _pickDecorationAsset(ThemeAssetKind.sticker),
          onChanged: (next) =>
              _editor._mutate(() => v.decorations[_headerSlot] = next),
        ),
      ),
    ];
  }
}
