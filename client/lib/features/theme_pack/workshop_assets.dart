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
    try {
      final raw = await _pickRawFile(
        'nav_${slot}_$iconState',
        allowedExtensions: const ['png', 'webp', 'jpg', 'jpeg'],
      );
      if (raw == null || !mounted) return;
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
    }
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
        subtitle: fontMap == null
            ? '选择 .ttf / .otf 字体文件'
            : '${fontMap['name'] ?? '自定义字体'}',
        trailing: _rowValue(fontMap == null ? '选择' : '更换'),
        onTap: () => _pickFontFile(bold: false),
      ),
      if (fontMap != null) ...[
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
          onTap: () => _editor._mutate(() => _editor._state.font = null),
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
