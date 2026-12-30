part of 'theme_workshop_screen.dart';

extension _AssetEditor on _ThemeWorkshopScreenState {
  Future<String?> _pickRawFile(
    String purpose, {
    List<String>? allowedExtensions,
  }) async {
    try {
      if (widget.pickFilePath != null) {
        return await widget.pickFilePath!(purpose);
      }
      final picked = await FilePicker.platform.pickFiles(
        type: allowedExtensions == null ? FileType.any : FileType.custom,
        allowedExtensions: allowedExtensions,
        withData: false,
      );
      return picked?.files.single.path;
    } on PlatformException {
      throw ThemePackError(
          'theme_field_invalid', purpose, '无法选取文件，请检查文件权限后重试。');
    }
  }

  Future<void> _pickNavIcon(String slot, String iconState) async {
    final draft = _editor._state;
    final variant = _editor._currentVariant;
    try {
      final raw = await _pickRawFile(
        'nav_${slot}_$iconState',
        allowedExtensions: const ['png', 'webp', 'jpg', 'jpeg'],
      );
      if (raw == null || !mounted) return;
      await ThemePackCodec.validateLocalImageFile(
          raw, ThemeAssetKind.wallpaper);
      final croppedPng = await Isolate.run(() async {
        final bytes = await File(raw).readAsBytes();
        final decoded = img.decodeImage(bytes);
        if (decoded == null) return null;
        final side = math.min(decoded.width, decoded.height);
        final square = img.copyCrop(
          decoded,
          x: (decoded.width - side) ~/ 2,
          y: (decoded.height - side) ~/ 2,
          width: side,
          height: side,
        );
        final resized = img.copyResize(square, width: 192, height: 192);
        return Uint8List.fromList(img.encodePng(resized));
      });
      if (croppedPng == null) {
        throw const ThemePackError('theme_image_invalid', 'bottomNav.icons');
      }
      final savedPath = await _editor._draftStore.writeAssetBytes(
        draft.draftId,
        'nav_${ThemeWorkshopStateData.newUuid()}.png',
        croppedPng,
      );
      if (!mounted || !identical(draft, _editor._state)) return;
      if (iconState == 'service') {
        if (variant != _editor._currentVariant) return;
        _editor._mutate(() {
          variant.decorations['serviceIcons'] = {
            ...?variant.decorations['serviceIcons'],
            slot: savedPath,
          };
        });
        return;
      }
      _editor._mutate(() {
        final existing = _editor._state.navIcons[slot];
        _editor._state.navIcons[slot] = {
          'normal': iconState == 'normal'
              ? savedPath
              : (existing?['normal'] ?? savedPath),
          'selected': iconState == 'selected'
              ? savedPath
              : (existing?['selected'] ?? savedPath),
        };
      });
    } on ThemePackError catch (e) {
      if (mounted) _redraw(() => _editor._bannerMessage = e.message);
    } on FileSystemException {
      if (mounted) _redraw(() => _editor._bannerMessage = '图标保存失败，请检查存储空间后重试。');
    }
  }

  List<Widget> _buildServiceIconSegments() {
    final v = _editor._currentVariant;
    final icons = v.decorations['serviceIcons'];
    const slots = {
      'menu': '首页菜单',
      'search': '搜索',
      'messages': '通知',
      'edu': '教务中心',
      'canteen': '食堂',
      'ranking': '校园榜单',
      'team': '组队',
      'cats': '校园猫',
      'map': '校园地图',
      'calendar': '校历',
      'laundry': '宿舍设备',
      'contest': '竞赛',
      'toolbox': '工具箱',
      'exam': '考试',
      'erke': '二课分',
      'fitness': '体测',
      'papers': '试卷库',
      'lottery': '抽奖',
      'cloudGame': '云原神',
      'emoji': '表情',
    };
    return [
      _embedded(const Text('自定义图标只替换图片。未配置的入口沿用应用插画，实际显示内容由设备和权限决定。')),
      for (final entry in slots.entries)
        _settingRow(
          key: ValueKey('service-icon-${entry.key}'),
          title: entry.value,
          leading: icons?[entry.key] == null
              ? _rowIcon(Icons.image_outlined)
              : Image.file(File(icons![entry.key] as String),
                  width: 30,
                  height: 30,
                  errorBuilder: (_, __, ___) =>
                      _rowIcon(Icons.broken_image_outlined)),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icons?[entry.key] != null)
              IconButton(
                tooltip: '恢复${entry.value}图标',
                icon: const Icon(Icons.close_rounded),
                onPressed: () => _editor._mutate(() {
                  final next = {...icons!}..remove(entry.key);
                  v.decorations['serviceIcons'] = next.isEmpty ? null : next;
                }),
              ),
            _rowValue(icons?[entry.key] == null ? '选择' : '更换'),
          ]),
          onTap: () {
            _samplePage =
                const ['menu', 'search', 'messages'].contains(entry.key)
                    ? WorkshopSamplePage.home
                    : const [
                        'exam',
                        'erke',
                        'fitness',
                        'papers',
                        'lottery',
                        'cloudGame',
                        'emoji'
                      ].contains(entry.key)
                        ? WorkshopSamplePage.toolbox
                        : WorkshopSamplePage.campus;
            _pickNavIcon(entry.key, 'service');
          },
        ),
    ];
  }

  List<Widget> _buildOrnamentSegments() {
    const slots = {
      'fab': '发布按钮',
      'postCard': '帖子',
      'campusHeader': '校园页头',
      'campusNotice': '校园通知',
      'campusServices': '服务宫格'
    };
    final v = _editor._currentVariant;
    final slot = _ornamentSlot;
    final ornaments = v.decorations['ornaments'];
    final current = ornaments?[slot] as Map?;
    final width = (current?['width'] as num? ?? 36).toDouble();
    void update(Map<String, dynamic> patch) {
      _editor._mutate(() {
        v.decorations['ornaments'] = {
          ...?ornaments,
          slot: {...?current?.cast<String, dynamic>(), ...patch},
        };
      });
    }

    return [
      _choiceGrid<String>(
        title: '装饰位置',
        columns: 2,
        values: slots.keys.toList(),
        selected: slot,
        label: (value) => slots[value]!,
        keyOf: (key) => ValueKey('ornament-slot-$key'),
        onSelected: (value) => _redraw(() {
          _ornamentSlot = value;
          _samplePage = value.startsWith('campus')
              ? WorkshopSamplePage.campus
              : WorkshopSamplePage.home;
        }),
      ),
      _settingRow(
        title: current == null ? '添加角饰' : '更换角饰',
        subtitle: '使用透明素材，避开按钮和文字',
        leading: _rowIcon(Icons.add_photo_alternate_outlined),
        trailing: _rowValue('选择'),
        onTap: () async {
          final path = await _pickDecorationAsset(ThemeAssetKind.sticker);
          if (!mounted ||
              path == null ||
              _ornamentSlot != slot ||
              _editor._currentVariant != v) {
            return;
          }
          update({
            'image': path,
            'width': width,
            if (current == null) ...{
              'corner': 'topRight',
              'dx': 0.0,
              'dy': -18.0
            }
          });
        },
      ),
      if (current != null) ...[
        if (slot == 'fab')
          _choiceGrid<String?>(
            title: '点击反馈',
            values: const [null, 'bounce', 'glow'],
            selected: current['feedback'] as String?,
            label: (key) => key == 'bounce'
                ? '轻弹'
                : key == 'glow'
                    ? '亮起'
                    : '默认',
            keyOf: (value) => ValueKey('fab-feedback-$value'),
            onSelected: (value) => update({'feedback': value}),
          ),
        _choiceGrid<String>(
          title: '锚点',
          values: const ['topLeft', 'topRight', 'bottomLeft', 'bottomRight'],
          selected: current['corner'] as String? ?? 'topRight',
          label: (value) => const {
            'topLeft': '左上',
            'topRight': '右上',
            'bottomLeft': '左下',
            'bottomRight': '右下'
          }[value]!,
          onSelected: (value) => update({'corner': value}),
        ),
        for (final (key, label, min, max) in const [
          ('width', '宽度', 24.0, 160.0),
          ('dx', '横向偏移', -64.0, 240.0),
          ('dy', '纵向偏移', -96.0, 96.0),
        ])
          _sliderRow(
            icon: Icons.open_with_rounded,
            title: label,
            value: '${(current[key] as num? ?? 0).round()} dp',
            slider: Slider(
                value: (current[key] as num? ?? 0).toDouble(),
                min: min,
                max: max,
                onChanged: (n) => update({key: n.roundToDouble()})),
          ),
        _settingRow(
          leading: _rowIcon(Icons.remove_circle_outline_rounded),
          title: '移除此处角饰',
          onTap: () => _editor._mutate(() {
            final next = {...ornaments!}..remove(slot);
            v.decorations['ornaments'] = next.isEmpty ? null : next;
          }),
        ),
      ],
    ];
  }

  List<Widget> _buildIconSegments() {
    const styles = {
      null: '沿用设置',
      'normal': '标准底栏',
      'floating': '悬浮底栏',
      'liquid_glass': '液态玻璃',
    };
    const tints = {'template': '单色剪影', 'original': '保留原色'};
    final scheme = Theme.of(context).colorScheme;
    final compact = FilledButton.styleFrom(
      backgroundColor: scheme.secondaryContainer,
      foregroundColor: scheme.onSecondaryContainer,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      minimumSize: const Size(0, 34),
      textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
    );
    return [
      _choiceGrid<String?>(
        title: '图标选中反馈',
        values: const [null, 'bounce', 'glow'],
        selected: _editor._state.navFeedback,
        label: (value) => switch (value) {
          'bounce' => '轻弹',
          'glow' => '亮起',
          _ => '默认',
        },
        keyOf: (value) => ValueKey('nav-feedback-$value'),
        onSelected: (value) =>
            _editor._mutate(() => _editor._state.navFeedback = value),
      ),
      _choiceGrid<String?>(
        title: '本机底栏样式（不随主题导出）',
        values: styles.keys.toList(),
        selected: _editor._state.bottomNavStyle,
        label: (style) => styles[style]!,
        columns: 2,
        onSelected: (style) =>
            _editor._mutate(() => _editor._state.bottomNavStyle = style),
      ),
      _choiceGrid<String>(
        title: '图标着色',
        values: tints.keys.toList(),
        selected: _editor._state.iconTint,
        label: (tint) => tints[tint]!,
        onSelected: (tint) =>
            _editor._mutate(() => _editor._state.iconTint = tint),
      ),
      _settingRow(
        leading: _rowIcon(Icons.apps_rounded),
        title: '导航图标',
        subtitle: '选图后自动居中裁成 192×192 正方形',
      ),
      for (final (slot, name, icon) in const [
        ('home', '首页', Icons.home_outlined),
        ('market', '集市', Icons.storefront_outlined),
        ('schedule', '课表', Icons.calendar_month_outlined),
        ('campus', '校园', Icons.school_outlined),
        ('me', '我', Icons.person_outline_rounded),
      ])
        _settingRow(
          leading: _rowIcon(icon),
          title: name,
          subtitle: _editor._state.navIcons[slot] == null ? '默认图标' : '已自定义',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FilledButton.tonal(
                style: compact.merge(AppThemeTokens.of(context).tonalButton),
                onPressed: () => _pickNavIcon(slot, 'normal'),
                child: const Text('常态'),
              ),
              const SizedBox(width: 6),
              FilledButton.tonal(
                style: compact.merge(AppThemeTokens.of(context).tonalButton),
                onPressed: () => _pickNavIcon(slot, 'selected'),
                child: const Text('选中'),
              ),
              if (_editor._state.navIcons[slot] != null)
                IconButton(
                  tooltip: '恢复默认图标',
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () => _editor
                      ._mutate(() => _editor._state.navIcons[slot] = null),
                ),
            ],
          ),
        ),
    ];
  }

  Future<void> _pickFontFile({required bool bold}) async {
    final draft = _editor._state;
    try {
      final raw = await _pickRawFile(
        bold ? 'font_bold' : 'font_regular',
        allowedExtensions: const ['ttf', 'otf'],
      );
      if (raw == null || !mounted) return;
      final bytes = await File(raw).readAsBytes();
      if (bytes.isEmpty || bytes.length > 24 * 1024 * 1024) {
        throw const ThemePackError('theme_font_invalid', 'font');
      }
      final copied = await _editor._draftStore.copyAssetIntoDraft(
        draft.draftId,
        raw,
        'font_${ThemeWorkshopStateData.newUuid()}${path.extension(raw)}',
      );
      if (!mounted || !identical(draft, _editor._state)) return;
      final candidateFont = <String, dynamic>{
        if (_editor._state.font?['title'] != null)
          'title': _editor._state.font!['title'],
        'name': _editor._state.font?['name'] ??
            path.basenameWithoutExtension(raw).takeRunes(30),
        'regular': bold ? (_editor._state.font?['regular'] ?? copied) : copied,
        if (bold)
          'bold': copied
        else if (_editor._state.font?['bold'] != null)
          'bold': _editor._state.font!['bold'],
        'license': _editor._state.font?['license'] ?? 'OFL-1.1',
      };
      final loaded = await ThemeFontRegistry.ensureLoaded(candidateFont);
      if (loaded == null) {
        throw const ThemePackError('theme_font_invalid', 'font');
      }
      if (!mounted || !identical(draft, _editor._state)) return;
      _editor._mutate(() => _editor._state.font = candidateFont);
    } on ThemePackError catch (e) {
      if (mounted) _redraw(() => _editor._bannerMessage = e.message);
    }
  }

  static const _fontLicenses = [
    ('OFL-1.1', 'SIL OFL-1.1', '开源字体常用许可'),
    ('Apache-2.0', 'Apache-2.0', null),
    ('CC0-1.0', 'CC0-1.0', '放弃全部权利'),
    ('author-owned', '作者本人拥有版权', 'author-owned'),
  ];

  List<Widget> _buildFontSegments() {
    final fontMap = _editor._state.font;
    final resolvedFamily = ThemeFontRegistry.resolvedFamilyFor(
      _editor._state.buildAppearance().group(ThemeGroup.font),
    );
    final appTokens = AppThemeTokens.of(context);
    final license = fontMap?['license'] as String? ?? 'OFL-1.1';
    final licenseLabel = _fontLicenses
        .firstWhere((item) => item.$1 == license,
            orElse: () => _fontLicenses.first)
        .$2;
    return [
      _settingRow(
        leading: _rowIcon(Icons.font_download_outlined),
        title: '常规体',
        subtitle: fontMap?['regular'] == null
            ? '选择 .ttf / .otf 字体文件'
            : '${fontMap!['name'] ?? '自定义字体'}',
        trailing: _rowValue(fontMap?['regular'] == null ? '选择' : '更换'),
        onTap: () => _pickFontFile(bold: false),
      ),
      if (fontMap?['title'] != null)
        _settingRow(
          leading: _rowIcon(Icons.title_rounded),
          title: '标题字体',
          subtitle: fontMap!['title']['name'] as String,
          trailing: _rowValue('移除'),
          onTap: () => _editor._mutate(() {
            _editor._state.font = fontMap['regular'] == null
                ? null
                : ({...fontMap}..remove('title'));
          }),
        ),
      if (fontMap != null && fontMap['regular'] != null) ...[
        _settingRow(
          leading: _rowIcon(Icons.format_bold_rounded),
          title: '粗体',
          subtitle: fontMap['bold'] == null ? '可选，未设置时由常规体加粗' : '已设置',
          trailing: _rowValue(fontMap['bold'] == null ? '添加' : '更换'),
          onTap: () => _pickFontFile(bold: true),
        ),
        _settingRow(
          leading: _rowIcon(Icons.verified_outlined),
          title: '字体许可',
          trailing: _rowValue(licenseLabel),
          onTap: () async {
            final picked = await _pickOption<String>(
              current: license,
              options: _fontLicenses,
              keyPrefix: 'workshop-font-license',
            );
            if (picked != null && mounted && _editor._state.font != null) {
              _editor._mutate(() => _editor._state.font = {
                    ..._editor._state.font!,
                    'license': picked
                  });
            }
          },
        ),
        _settingRow(
          leading: _rowIcon(Icons.delete_outline_rounded),
          title: '移除自定义字体',
          subtitle: '恢复系统默认字体',
          onTap: () => _editor._mutate(() => _editor._state.font =
              fontMap['title'] == null ? null : {'title': fontMap['title']}),
        ),
      ],
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '标题样例：沈阳理工大学校园生活',
              style: TextStyle(
                fontFamily: resolvedFamily,
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: appTokens.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '正文样例：春风拂过浑河南岸，今天上午八点在主教 302 教室上高等数学。',
              style: TextStyle(
                fontFamily: resolvedFamily,
                fontSize: 14,
                color: appTokens.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '数字与英文：2026-10-18 · Room B204 · GPA 3.92',
              style: TextStyle(
                fontFamily: resolvedFamily,
                fontSize: 13.5,
                color: appTokens.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '等宽对照（保持不变）：0x147C72 · SHA-256',
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                color: appTokens.textSecondary,
              ),
            ),
          ],
        ),
      ),
    ];
  }

  Future<void> _pickCustomLauncher() async {
    try {
      final raw = await _pickRawFile(
        'launcher_custom',
        allowedExtensions: const ['png', 'webp'],
      );
      if (raw == null || !mounted) return;
      await ThemePackCodec.validateLocalImageFile(
        raw,
        ThemeAssetKind.launcher,
      );
      final copied = await _editor._draftStore.copyAssetIntoDraft(
        _editor._state.draftId,
        raw,
        'launcher_custom${path.extension(raw)}',
      );
      if (!mounted) return;
      _editor._mutate(() => _editor._state.customLauncherIconPath = copied);
    } on ThemePackError catch (e) {
      if (mounted) _redraw(() => _editor._bannerMessage = e.message);
    }
  }

  List<Widget> _buildLauncherIconSegments() {
    final custom = _editor._state.customLauncherIconPath;
    final appTokens = AppThemeTokens.of(context);
    final names = {
      null: '不指定',
      for (final spec in LauncherIconService.builtinIcons) spec.id: spec.name,
    };

    Widget preview(Widget clip, String label) => Column(
          children: [
            clip,
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(fontSize: 11.5, color: appTokens.textSecondary),
            ),
          ],
        );

    return [
      _settingRow(
        leading: _rowIcon(Icons.info_outline_rounded),
        title: '随主题包分享的图标',
        subtitle: '本机桌面图标可在「主题包」分类中单独设置',
      ),
      _choiceGrid<String?>(
        title: '内置备选桌面图标',
        values: names.keys.toList(),
        selected: _editor._state.builtinLauncherIcon,
        label: (id) => names[id]!,
        columns: 2,
        onSelected: (id) =>
            _editor._mutate(() => _editor._state.builtinLauncherIcon = id),
      ),
      _settingRow(
        leading: _rowIcon(Icons.add_photo_alternate_outlined),
        title: '自定义图标',
        subtitle: '432–1024px 正方形不透明 PNG/WebP',
        trailing: _rowValue(custom == null ? '选择' : '更换'),
        onTap: _pickCustomLauncher,
      ),
      if (custom != null) ...[
        Padding(
          padding: const EdgeInsets.all(14),
          child: Wrap(
            spacing: 20,
            runSpacing: 12,
            children: [
              preview(
                ClipOval(
                  child: Image.file(File(custom),
                      width: 64, height: 64, fit: BoxFit.cover),
                ),
                '圆形遮罩',
              ),
              preview(
                ClipRRect(
                  borderRadius: BorderRadius.circular(15),
                  child: Image.file(File(custom),
                      width: 64, height: 64, fit: BoxFit.cover),
                ),
                '圆角方形遮罩',
              ),
            ],
          ),
        ),
        _settingRow(
          leading: _rowIcon(Icons.delete_outline_rounded),
          title: '移除自定义图标',
          onTap: () => _editor
              ._mutate(() => _editor._state.customLauncherIconPath = null),
        ),
      ],
    ];
  }
}
