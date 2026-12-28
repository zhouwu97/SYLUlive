part of 'theme_workshop_screen.dart';

extension _EditorControls on _ThemeWorkshopScreenState {
  Widget _choiceTile({
    required Key key,
    required bool selected,
    required VoidCallback onTap,
    required Widget Function(Color foreground) builder,
    double minHeight = 52,
  }) {
    final colors = Theme.of(context).colorScheme;
    final tokens = AppThemeTokens.of(context);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected
            ? tokens.primaryFill
            : colors.surfaceContainerHighest.withValues(alpha: .5),
        borderRadius: BorderRadius.circular(selected ? 20 : 12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: key,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight),
            child: Center(
              child:
                  builder(selected ? tokens.onPrimaryFill : tokens.textPrimary),
            ),
          ),
        ),
      ),
    );
  }

  /// 编辑区内的芯片、按钮和输入框统一去掉描边，改成浅色底胶囊。
  ThemeData _expressiveEditorTheme() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tonal = colors.surfaceContainerHighest.withValues(alpha: .55);
    final field = OutlineInputBorder(
      borderSide: BorderSide.none,
      borderRadius: BorderRadius.circular(14),
    );
    return theme.copyWith(
      chipTheme: theme.chipTheme.copyWith(
        side: BorderSide.none,
        shape: const StadiumBorder(),
        color: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? colors.secondaryContainer
              : tonal,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          side: BorderSide.none,
          backgroundColor: tonal,
          shape: const StadiumBorder(),
        ).merge(theme.outlinedButtonTheme.style),
      ),
      inputDecorationTheme: theme.inputDecorationTheme.copyWith(
        filled: true,
        fillColor: tonal,
        border: field,
        enabledBorder: field,
        focusedBorder: field.copyWith(
          borderSide: BorderSide(color: colors.primary, width: 1.5),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          side: BorderSide.none,
          backgroundColor: tonal,
          selectedBackgroundColor: colors.secondaryContainer,
        ).merge(theme.segmentedButtonTheme.style),
      ),
      switchTheme: theme.switchTheme.copyWith(
        thumbIcon: WidgetStateProperty.resolveWith(
          (states) => Icon(
            states.contains(WidgetState.selected)
                ? Icons.check_rounded
                : Icons.close_rounded,
            size: 16,
          ),
        ),
      ),
      sliderTheme: theme.sliderTheme.copyWith(
        trackHeight: 8,
        tickMarkShape: SliderTickMarkShape.noTickMark,
      ),
      expansionTileTheme: theme.expansionTileTheme.copyWith(
        shape: const Border(),
        collapsedShape: const Border(),
      ),
    );
  }

  Widget _iconTile(Widget child) {
    return Container(
      width: 38,
      height: 38,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppThemeTokens.of(context).surface.withValues(alpha: .92),
        borderRadius: BorderRadius.circular(12),
      ),
      child: child,
    );
  }

  /// 分组列表的一行：左侧图标块，中间标题与说明，右侧取值或操作。
  Widget _settingRow({
    Key? key,
    required Widget leading,
    required String title,
    String? subtitle,
    Color? subtitleColor,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    final tokens = AppThemeTokens.of(context);
    final typography = Theme.of(context).textTheme;
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
      child: Row(
        children: [
          _iconTile(leading),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: typography.titleSmall?.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: tokens.textPrimary,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    style: typography.bodySmall?.copyWith(
                      fontSize: 12.5,
                      color: subtitleColor ?? tokens.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing],
        ],
      ),
    );
    if (onTap == null) return KeyedSubtree(key: key, child: content);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(key: key, onTap: onTap, child: content),
    );
  }

  Widget _rowValue(String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          text,
          style: TextStyle(
            fontSize: 12.5,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
        Icon(Icons.chevron_right_rounded,
                    size: 20,
                    color: AppThemeTokens.of(context).chevron),
      ],
    );
  }

  /// 种子色色块：上下两半取该种子推导出的浅色调，中心点是主色。
  Widget _rowIcon(IconData data) =>
      Icon(data, size: 19, color: AppThemeTokens.of(context).textPrimary);

  Widget _rowSwitch(bool value, ValueChanged<bool> onChanged) =>
      SettingsSwitch(value: value, onChanged: onChanged);

  Widget _rowDivider() => Divider(
        height: 1,
        indent: 14,
        endIndent: 14,
        color: AppThemeTokens.of(context).divider.withValues(alpha: .6),
      );

  /// 共享编辑器（壁纸参数、卡片描边等）放进分组里时统一留白。
  Widget _embedded(Widget child) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: child,
      );

  /// 一段里的选项块：可带一行小标题，选中项主色填满。
  Widget _choiceGrid<T>({
    String? title,
    required List<T> values,
    required T selected,
    required String Function(T) label,
    required ValueChanged<T> onSelected,
    Key Function(T)? keyOf,
    int? columns,
  }) {
    final tokens = AppThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.all(6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: tokens.textSecondary,
                ),
              ),
            ),
          LayoutBuilder(
            builder: (context, constraints) {
              const gap = 3.0;
              final preferred = columns ?? values.length;
              final minWidth = MediaQuery.textScalerOf(context).scale(13) *
                      values
                          .map((v) => label(v).runes.length)
                          .reduce(math.max) +
                  18;
              final perRow = math.max(
                  1,
                  math.min(preferred,
                      (constraints.maxWidth / (minWidth + gap)).floor()));
              final width =
                  (constraints.maxWidth - (perRow - 1) * gap) / perRow;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final value in values)
                    SizedBox(
                      width: width,
                      child: _choiceTile(
                        key: keyOf?.call(value) ??
                            ValueKey('workshop-choice-${label(value)}'),
                        selected: value == selected,
                        minHeight: 40,
                        onTap: () => onSelected(value),
                        builder: (foreground) => Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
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
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  /// 滑杆行：图标、标题与当前值在上，滑杆铺满整行。
  Widget _sliderRow({
    required IconData icon,
    required String title,
    String? subtitle,
    required String value,
    required Widget slider,
  }) {
    final tokens = AppThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(
                width: 38,
                child: Icon(icon, size: 22, color: tokens.textPrimary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: tokens.textPrimary,
                      ),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: tokens.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
              Text(
                value,
                style: TextStyle(fontSize: 13.5, color: tokens.textSecondary),
              ),
            ],
          ),
          slider,
        ],
      ),
    );
  }

  Future<T?> _pickOption<T>({
    required T current,
    required List<(T, String, String?)> options,
    String keyPrefix = 'workshop-option',
  }) {
    return showAppModalBottomSheet<T>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (value, title, description) in options)
              ListTile(
                key: ValueKey('$keyPrefix-$value'),
                title: Text(title),
                subtitle: description == null ? null : Text(description),
                trailing:
                    value == current ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.of(sheet).pop(value),
              ),
          ],
        ),
      ),
    );
  }
}
