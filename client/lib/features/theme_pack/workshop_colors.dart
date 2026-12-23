part of 'theme_workshop_screen.dart';

extension _ColorEditor on _ThemeWorkshopScreenState {
  static const _schemeVariants = [
    ('tonalSpot', '柔和协调，系统默认'),
    ('neutral', '低饱和，接近灰调'),
    ('vibrant', '高饱和，色彩更鲜明'),
    ('expressive', '跳色更大胆'),
    ('fidelity', '尽量贴近种子色'),
    ('content', '按内容取色'),
  ];

  static final _swatchSchemes = <String, ColorScheme>{};

  Widget _seedSwatch({
    required Key key,
    required String? hex,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final page = Theme.of(context);
    final colors = page.colorScheme;
    final tokens = AppThemeTokens.of(context);
    final scheme = hex == null
        ? null
        : _swatchSchemes.putIfAbsent(
            '$hex-${page.brightness.name}',
            () => ColorScheme.fromSeed(
              seedColor: ThemeContrast.parseColor(hex),
              brightness: page.brightness,
            ),
          );
    final Widget circle;
    if (scheme == null) {
      circle = Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          color: tokens.surface.withValues(alpha: .92),
          shape: BoxShape.circle,
        ),
        child: Icon(Icons.add_rounded, size: 22, color: tokens.textPrimary),
      );
    } else {
      circle = SizedBox(
        width: 46,
        height: 46,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: ClipOval(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: ColoredBox(color: scheme.primaryFixed)),
                    Expanded(child: ColoredBox(color: scheme.tertiaryFixedDim)),
                  ],
                ),
              ),
            ),
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: scheme.primary,
                shape: BoxShape.circle,
              ),
              child: selected
                  ? Icon(Icons.check_rounded, size: 15, color: scheme.onPrimary)
                  : null,
            ),
          ],
        ),
      );
    }
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: scheme?.surfaceContainerHigh ??
            colors.surfaceContainerHighest.withValues(alpha: .55),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(selected ? 26 : 18),
          side: selected
              ? BorderSide(color: colors.primary, width: 2)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: key,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 9),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                circle,
                const SizedBox(height: 6),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: tokens.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _applySeedHex(String raw) {
    final parsed = ThemeResolver.tryParseHex(raw);
    if (parsed == null) return;
    final hex = ThemeResolver.formatHex(parsed);
    _seedHexController.text = hex;
    _editor._changePalette(() => _editor._currentVariant.seedColor = hex);
  }

  Future<void> _pickSchemeVariant() async {
    final current = _editor._currentVariant.schemeVariant;
    final picked = await showAppModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (name, description) in _schemeVariants)
              ListTile(
                key: ValueKey('workshop-scheme-$name'),
                title: Text(name),
                subtitle: Text(description),
                trailing:
                    name == current ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.of(sheet).pop(name),
              ),
          ],
        ),
      ),
    );
    if (picked != null && mounted && picked != current) {
      _editor
          ._changePalette(() => _editor._currentVariant.schemeVariant = picked);
    }
  }

  List<Widget> _buildColorSegments() {
    final v = _editor._currentVariant;
    final tokens = v.effectiveTokens(_editor._brightness);
    final colors = Theme.of(context).colorScheme;
    final appTokens = AppThemeTokens.of(context);
    final seed = v.seedColor.toUpperCase();
    final isPreset = _ThemeWorkshopScreenState._seedPresets
        .any((p) => p.$1.toUpperCase() == seed);
    final tonal = colors.surfaceContainerHighest.withValues(alpha: .55);

    return [
      Padding(
        padding: const EdgeInsets.all(10),
        child: LayoutBuilder(
          builder: (context, constraints) {
            const gap = 8.0;
            final width = (constraints.maxWidth - 3 * gap) / 4;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final preset in _ThemeWorkshopScreenState._seedPresets)
                  SizedBox(
                    width: width,
                    child: _seedSwatch(
                      key: ValueKey('workshop-seed-${preset.$2}'),
                      hex: preset.$1,
                      label: preset.$2,
                      selected: preset.$1.toUpperCase() == seed,
                      onTap: () => _applySeedHex(preset.$1),
                    ),
                  ),
                SizedBox(
                  width: width,
                  child: _seedSwatch(
                    key: const ValueKey('workshop-seed-custom'),
                    hex: isPreset ? null : v.seedColor,
                    label: '自定义',
                    selected: !isPreset,
                    onTap: _seedHexFocus.requestFocus,
                  ),
                ),
              ],
            );
          },
        ),
      ),
      _settingRow(
        leading:
            Icon(Icons.tag_rounded, size: 19, color: appTokens.textPrimary),
        title: '种子色',
        subtitle: '输入 #RRGGBB',
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 112,
              child: TextField(
                key: const ValueKey('workshop-seed-hex-input'),
                controller: _seedHexController,
                focusNode: _seedHexFocus,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: tonal,
                  hintText: '#RRGGBB',
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  border: OutlineInputBorder(
                    borderSide: BorderSide.none,
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onSubmitted: _applySeedHex,
              ),
            ),
            IconButton(
              tooltip: '应用种子色',
              icon: const Icon(Icons.check_rounded),
              onPressed: () => _applySeedHex(_seedHexController.text),
            ),
          ],
        ),
      ),
      _settingRow(
        key: const ValueKey('workshop-scheme-variant'),
        leading:
            Icon(Icons.style_outlined, size: 19, color: appTokens.textPrimary),
        title: '色彩风格',
        trailing: _rowValue(v.schemeVariant),
        onTap: _pickSchemeVariant,
      ),
      for (final (label, key) in const [
        ('版块标签底色', 'feedSectionSurface'),
        ('标签文字颜色', 'tagText'),
      ])
        _settingRow(
          leading: Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: ThemeContrast.parseColor(tokens[key]!),
              shape: BoxShape.circle,
            ),
          ),
          title: label,
          trailing: _rowValue(tokens[key]!),
          onTap: () => _editTokenHex(key, tokens[key]!),
        ),
      if (v.overrides.isNotEmpty)
        _settingRow(
          leading: Icon(Icons.restart_alt_rounded,
              size: 19, color: appTokens.textPrimary),
          title: '清空覆盖项',
          subtitle: '恢复按种子色自动推导',
          onTap: () => _editor._mutate(() => v.overrides.clear()),
        ),
      Theme(
        data: _expressiveEditorTheme(),
        child: ExpansionTile(
          initiallyExpanded: _advancedTokensExpanded,
          onExpansionChanged: (e) => _redraw(() => _advancedTokensExpanded = e),
          tilePadding: const EdgeInsets.fromLTRB(14, 4, 12, 4),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 8, 10),
          leading: _iconTile(
            Icon(Icons.tune_rounded, size: 19, color: appTokens.textPrimary),
          ),
          title: Text(
            '高级 Token 覆盖',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w500,
              color: appTokens.textPrimary,
            ),
          ),
          subtitle: Text(
            '已覆盖 ${v.overrides.length} 项',
            style: TextStyle(fontSize: 12.5, color: appTokens.textSecondary),
          ),
          children: [
            for (final entry in tokens.entries)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                selected: _highlightedToken == entry.key,
                leading: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: ThemeContrast.parseColor(entry.value),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.grey.shade400),
                  ),
                ),
                title: Text(entry.key, style: const TextStyle(fontSize: 13)),
                subtitle: Text(
                  v.overrides.containsKey(entry.key)
                      ? '${entry.value}（手动覆盖）'
                      : '${entry.value}（自动推导）',
                  style: const TextStyle(fontSize: 11.5),
                ),
                trailing: Wrap(
                  spacing: 4,
                  children: [
                    if (v.overrides.containsKey(entry.key))
                      IconButton(
                        tooltip: '重置此 Token',
                        icon: const Icon(Icons.restart_alt, size: 18),
                        onPressed: () => _editor
                            ._mutate(() => v.overrides.remove(entry.key)),
                      ),
                    IconButton(
                      tooltip: '编辑 HEX',
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: () => _editTokenHex(entry.key, entry.value),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    ];
  }

  Future<void> _editTokenHex(String tokenKey, String currentHex) async {
    final allowAlpha = ThemeResolver.translucentTokens.contains(tokenKey);
    final ctrl = TextEditingController(text: currentHex);
    final nextHex = await showAppDialog<String>(
      context: context,
      builder: (ctx) => AppAlertDialog(
        title: Text('编辑 $tokenKey'),
        content: TextField(
          controller: ctrl,
          decoration: InputDecoration(
            labelText: allowAlpha ? '#RRGGBB 或 #AARRGGBB' : '#RRGGBB',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final parsed =
                  ThemeResolver.tryParseHex(ctrl.text, allowAlpha: allowAlpha);
              if (parsed != null) {
                Navigator.of(ctx).pop(
                  ThemeResolver.formatHex(parsed, allowAlpha: allowAlpha),
                );
              }
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (nextHex != null && mounted) {
      _editor
          ._mutate(() => _editor._currentVariant.overrides[tokenKey] = nextHex);
    }
  }
}
