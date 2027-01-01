part of 'figure_view.dart';

// 仅向流程的直接子项传递编号，嵌套列表和分叉仍按自己的布局绘制。
class _StepScope extends InheritedWidget {
  const _StepScope(this.path, this.number, {required super.child, super.key});
  final String path;
  final int? number;

  @override
  bool updateShouldNotify(_StepScope old) =>
      old.path != path || old.number != number;
}

Widget _steps(BuildContext context, FigureNode n, List<Widget> children) {
  final tokens = AppThemeTokens.of(context);
  final gap =
      n.number('gap', n.str('marker') == 'number' ? 3 : 6).clamp(0.0, 60.0);
  final parts = <Widget>[];
  var index = 0;
  String group(int i) => n.children.elementAtOrNull(i)?.str('group') ?? '';
  final grouped = n.children.any((c) => c.str('group').isNotEmpty);
  final gutter =
      grouped ? MediaQuery.textScalerOf(context).scale(13) + 20 : 0.0;
  Widget down() => _icon('arrow-down', tokens.textSecondary, 15);
  for (var i = 0; i < children.length;) {
    final key = group(i);
    final tone =
        _semanticTone(n.children.elementAtOrNull(i)?.props['tone']) ?? 'gray';
    if (i > 0) {
      parts.add(
        Padding(
          padding: EdgeInsets.only(left: gutter),
          child: down(),
        ),
      );
    }
    final items = <Widget>[];
    do {
      if (items.isNotEmpty) items.add(down());
      final item = n.children.elementAtOrNull(i);
      final child = children[i];
      if (item != null && item.type == 'list-item') {
        index++;
        final number =
            item.str('marker', n.str('marker')) == 'number' ? index : null;
        items.add(_StepScope(item.path, number, key: child.key, child: child));
      } else {
        items.add(child);
      }
      i++;
    } while (key.isNotEmpty && i < children.length && group(i) == key);
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: gap,
      children: items,
    );
    if (key.isEmpty) {
      parts.add(
        grouped
            ? Padding(
                padding: EdgeInsets.only(left: gutter),
                child: body,
              )
            : body,
      );
      continue;
    }
    final edge =
        BorderSide(color: figureSeriesColor(tone, dark: tokens.isDark));
    parts.add(
      Stack(
        children: [
          Positioned(
            top: 0,
            bottom: 0,
            left: gutter - 13,
            width: 6,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(left: edge, top: edge, bottom: edge),
              ),
            ),
          ),
          Row(
            children: [
              SizedBox(
                width: gutter - 15,
                child: Text(
                  key.runes.map(String.fromCharCode).join('\n'),
                  semanticsLabel: key,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.2,
                    color: figureTextColor(tone, dark: tokens.isDark),
                  ),
                ),
              ),
              const SizedBox(width: 15),
              Expanded(child: body),
            ],
          ),
        ],
      ),
    );
  }
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: gap,
    children: parts,
  );
}

Widget _list(BuildContext context, FigureNode n, List<Widget> children) {
  if (n.str('connector') == 'arrow') return _steps(context, n, children);
  if (n.str('connector') == 'divider' ||
      !n.props.containsKey('connector') &&
          !n.props.containsKey('marker') &&
          n.children.any((c) => c.props.containsKey('icon'))) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: n.number('gap', 13).clamp(0.0, 60.0),
      children: [
        for (final (i, child) in children.indexed) ...[
          if (i > 0)
            Divider(
              height: 1,
              thickness: .75,
              color: AppThemeTokens.of(context).divider,
            ),
          child,
        ],
      ],
    );
  }
  final gap = n.number('gap', 14).clamp(0.0, 60.0);
  final connect = n.str('connector') == 'solid';
  final tokens = AppThemeTokens.of(context);
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final (i, child) in children.indexed)
        Stack(
          key: child.key,
          children: [
            if (connect && i < children.length - 1)
              Positioned(
                top: 20,
                bottom: 0,
                left: 11,
                child: Container(width: 1, color: tokens.divider),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 23,
                  height: 23,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: tokens.surfaceMuted,
                  ),
                  child: (n.children
                                  .elementAtOrNull(i)
                                  ?.str('marker', n.str('marker')) ??
                              n.str('marker')) ==
                          'number'
                      ? Text(
                          '${i + 1}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        )
                      : const Icon(AppIcons.dot, size: 6),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      bottom: i == children.length - 1 ? 0 : gap,
                    ),
                    child: child,
                  ),
                ),
              ],
            ),
          ],
        ),
    ],
  );
}

Widget _listItem(BuildContext context, FigureNode n, List<Widget> children) {
  final tokens = AppThemeTokens.of(context);
  final scope = context.dependOnInheritedWidgetOfExactType<_StepScope>();
  final step = scope?.path == n.path;
  final title = n.str('title'), label = n.str('label'), icon = n.str('icon');
  final tone = _semanticTone(n.props['tone']);
  final ink = figureTextColor(tone ?? 'gray', dark: tokens.isDark);
  final overline = icon.isNotEmpty || step;
  final body = _flow(
      n,
      [
        if (overline && label.isNotEmpty)
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: figureTextColor('gray', dark: tokens.isDark),
            ),
          ),
        if (title.isNotEmpty || n.str('tag').isNotEmpty)
          _tagged(
            context,
            Text(
              title,
              style: const TextStyle(
                fontSize: 15,
                height: 1.38,
                fontWeight: FontWeight.w700,
              ),
            ),
            n.str('tag'),
            tone: tone,
          ),
        ...children,
      ],
      n.number('gap', 4).clamp(0, 60));
  Widget withLead(Widget lead) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          lead,
          Expanded(child: body),
        ],
      );
  if (icon.isNotEmpty) {
    return withLead(
      Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: _category(tone ?? 'blue', tokens.isDark, border: false),
        child: _icon(
            icon, figureTextColor(tone ?? 'blue', dark: tokens.isDark), 22),
      ),
    );
  }
  if (!step && label.isNotEmpty) {
    return LayoutBuilder(
      builder: (context, bounds) => withLead(
        SizedBox(
          width: math.min(tone == null ? 58 : 86, bounds.maxWidth * .32),
          child: Text(
            label,
            style: TextStyle(
              fontSize: tone == null ? 14 : 16,
              fontWeight: tone == null ? FontWeight.w400 : FontWeight.w700,
              height: 1.5,
              color: tone != null
                  ? ink
                  : n.props['current'] == true
                      ? figureTextColor('blue', dark: tokens.isDark)
                      : tokens.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
  if (!step && tone == null) return body;
  final number = step ? scope?.number : null;
  return Container(
    decoration: tone == null
        ? BoxDecoration(
            border: Border.all(color: AppThemeTokens.of(context).divider),
            borderRadius: BorderRadius.circular(12),
          )
        : _category(tone, tokens.isDark),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    child: DefaultTextStyle.merge(
      textAlign:
          title.isEmpty && number == null ? TextAlign.center : TextAlign.start,
      child: number == null
          ? body
          : withLead(
              Text(
                number.toString().padLeft(2, '0'),
                style: TextStyle(
                  fontSize: 13,
                  height: 1.6,
                  color: ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
    ),
  );
}
